#if canImport(AlarmKit)
import Foundation
import HardsetCore
import Observation

/// Persists desired absolute deadlines before changing UI or AlarmKit. One reconciler owns
/// all OS requests; a late schedule cannot overwrite a newer user action.
///
/// Every command and every reconciliation is queued and runs one at a time, in the order it was
/// asked for. A journal write is awaited off the main actor, and the visible state changes only
/// after that write has committed. A command therefore never reads a state that a write or an OS
/// request is still changing.
@MainActor
@Observable
public final class RestTimerController {
  /// What stands between the lifter and a working rest alert, in terms the interface can act on.
  ///
  /// Free of AlarmKit types, so the app can map it onto the feature layer's own enum without the
  /// feature layer importing this module.
  public enum Issue: Equatable, Sendable {
    /// Alarm permission is off. The rest still counts down in the app and ends at its deadline,
    /// but nothing alerts. Retrying cannot help; only Settings can.
    case alarmsDenied
    /// The saved rest could not be read at launch. Timer commands wait until a retry reads it or
    /// the lifter resets the rest timer.
    case recoveryFailed
    /// A journal write or an alarm request failed. Retrying can succeed.
    case failed
  }

  public private(set) var state: RestTimerState = .idle
  public private(set) var metadata: RestMetadata?
  public private(set) var lastError: (any Error)?
  /// Whether the running rest has no alarm to mark its end, so the screen must mark it. Latched:
  /// the transition that ends a rest clears `lastError`, and the feedback for that end is drawn from
  /// the idle state it produces, so the answer must outlive the rest.
  public private(set) var restEndsSilently = false
  private let operations: RestAlarmOperations
  private var checkpoint = RestCheckpoint()
  private var save: ((RestCheckpoint) async throws -> Void)?
  /// Commands and reconciliations in the order they were asked for. One runs at a time.
  private var queue: [@MainActor () async -> Void] = []
  private var worker: Task<Void, Never>?
  /// A reconciliation waiting in the queue already reads the newest state, so a second request
  /// for one is dropped.
  private var reconcileQueued = false
  private var observation: Task<Void, Never>?
  /// One wake at the running deadline. See `armDeadlineWake()`.
  private var deadlineWake: Task<Void, Never>?
  private var configured = false
  private var restore: (() throws -> RestCheckpoint)?
  private var pendingTransition: (RestTimerState, RestMetadata?)?

  public init(operations: RestAlarmOperations = .live) { self.operations = operations }

  /// `nil` while the rest timer works as intended.
  public var issue: Issue? {
    guard let lastError else { return nil }
    if !configured, restore != nil { return .recoveryFailed }
    if case .authorizationDenied? = lastError as? RestControllerError { return .alarmsDenied }
    return .failed
  }

  /// Called once after the app opens its live writer. A failed journal read blocks
  /// timer commands until retry, while the saved workouts remain accessible.
  public func configure(checkpoint: RestCheckpoint, save: @escaping (RestCheckpoint) async throws -> Void) {
    guard !configured else { return }
    configured = true
    restore = nil
    // A recovery failure is resolved by the read that reached here.
    lastError = nil
    self.save = save
    self.checkpoint = checkpoint
    state = checkpoint.state
    metadata = checkpoint.metadata
    let updates = operations.updates()
    observation = Task { [weak self] in
      for await _ in updates {
        guard let self else { return }
        self.reconcile()
      }
    }
    armDeadlineWake()
    reconcile()
  }

  public func start(duration: Duration, metadata: RestMetadata, now: Date = .now) {
    guard duration.seconds.isFinite, duration > .zero else { return }
    let endsAt = now.addingTimeInterval(duration.seconds)
    let total = metadata.withTotalRest(duration)
    enqueue { await self.transition(to: .running(endsAt: endsAt), metadata: total) }
  }

  public func adjust(by delta: Duration, now: Date = .now) {
    enqueue {
      guard let before = self.state.remaining(at: now) else { return }
      let next = self.state.adjusted(by: delta, at: now)
      let after = next.remaining(at: now) ?? .zero
      // Taking a rest down to nothing ends it. Keeping a deadline of "now" left a rest with no
      // alarm behind it, drawn as "Resting 0:00" until the lifter found Skip.
      guard after > .zero else { await self.transition(to: .idle, metadata: nil); return }
      let total = self.metadata?.totalRest.map { $0 + (after - before) }
      await self.transition(to: next, metadata: self.metadata?.withTotalRest(total))
    }
  }

  public func pause(now: Date = .now) {
    enqueue {
      guard self.state.isRunning else { return }
      let next = self.state.paused(at: now)
      // A rest that has already run out has nothing left to pause.
      guard let left = next.remaining(at: now), left > .zero else {
        await self.transition(to: .idle, metadata: nil)
        return
      }
      await self.transition(to: next, metadata: self.metadata)
    }
  }

  public func resume(now: Date = .now) {
    enqueue {
      guard case .paused(let remaining) = self.state else { return }
      // Resuming nothing would set a deadline that has already passed.
      guard remaining > .zero else { await self.transition(to: .idle, metadata: nil); return }
      await self.transition(to: self.state.resumed(at: now), metadata: self.metadata)
    }
  }

  public func cancel() { enqueue { await self.transition(to: .idle, metadata: nil) } }

  /// Re-checks the rest against the clock and the OS. The app calls it on returning to the
  /// foreground, so a rest that ended, or was stopped on the Lock Screen, clears straight away.
  public func refresh() { reconcile() }

  public func configureRecoveryFailure(_ error: any Error,
    restore: @escaping () throws -> RestCheckpoint, save: @escaping (RestCheckpoint) async throws -> Void) {
    guard !configured else { return }
    self.restore = restore
    self.save = save
    lastError = error
  }

  public func retry() {
    if let restore {
      do {
        let recovered = try restore()
        guard let save else { return }
        configure(checkpoint: recovered, save: save)
      } catch { lastError = error }
    } else if let pending = pendingTransition {
      let (target, targetMetadata) = pending
      enqueue { await self.transition(to: target, metadata: targetMetadata) }
    } else { reconcile() }
  }

  /// The way out of a saved rest that cannot be read at all, chosen by the lifter. A retry that
  /// re-reads the same unreadable row fails the same way for ever.
  ///
  /// Only the current rest is lost: the journal is replaced with no rest, and every alarm this
  /// app still holds is recorded for cancellation, because the unreadable row was the only record
  /// of which alarm was current. Every alarm this app schedules is a rest alarm. Workouts are not
  /// touched. If the alarms cannot be listed, none are recorded, and a stale one can still ring
  /// once; Stop ends it.
  public func resetAfterRecoveryFailure() {
    guard !configured, restore != nil, let save else { return }
    let fresh = RestCheckpoint(retiredAlarmIDs: (try? operations.alarmIDs()) ?? [])
    enqueue {
      do {
        try await save(fresh)
        self.configure(checkpoint: fresh, save: save)
      } catch { self.lastError = error }
    }
  }

  /// Returns once every queued command and reconciliation has run.
  public func waitForReconciliation() async {
    while let task = worker { await task.value }
  }

  private func enqueue(_ work: @escaping @MainActor () async -> Void) {
    queue.append(work)
    guard worker == nil else { return }
    worker = Task { @MainActor [weak self] in
      while let next = self?.queue.first {
        self?.queue.removeFirst()
        await next()
      }
      self?.worker = nil
    }
  }

  /// Writes the desired state, and changes what the lifter sees only once it is durable.
  private func transition(to state: RestTimerState, metadata: RestMetadata?) async {
    var retired = checkpoint.retiredAlarms
    // Whether the OS was ever asked for the alarm being retired: the journal records the attempt
    // before the request (`scheduledAlarmID`), so an alarm that may exist reads as scheduled. One
    // that was never asked for, which is every rest's alarm while alarms are denied, has nothing to
    // cancel, and is forgotten at the next reconciliation instead of piling up for ever.
    if let old = checkpoint.alarmID {
      retired.append(.init(id: old, wasScheduled: checkpoint.scheduledAlarmID == old))
    }
    let updated = RestCheckpoint(state: state, metadata: metadata,
      alarmID: state.isRunning ? UUID() : nil, retiredAlarms: Self.merged(retired))
    do {
      guard configured, let save else { throw RestControllerError.journalUnavailable }
      try await save(updated)
      pendingTransition = nil
      checkpoint = updated
      self.state = state
      self.metadata = metadata
      lastError = Self.carriedError(lastError, into: state)
      armDeadlineWake()
      reconcile()
    } catch {
      if configured { pendingTransition = (state, metadata) }
      lastError = error
    }
  }

  /// One entry per alarm ID, in the order first retired. An ID that was ever scheduled stays
  /// scheduled: the flag only ever says "might exist", never takes that back.
  private static func merged(_ alarms: [RestCheckpoint.RetiredAlarm]) -> [RestCheckpoint.RetiredAlarm] {
    var order: [UUID] = []
    var scheduled: [UUID: Bool] = [:]
    for alarm in alarms {
      if scheduled[alarm.id] == nil { order.append(alarm.id) }
      scheduled[alarm.id] = (scheduled[alarm.id] ?? false) || alarm.wasScheduled
    }
    return order.map { RestCheckpoint.RetiredAlarm(id: $0, wasScheduled: scheduled[$0] ?? true) }
  }

  /// Alarms that are off stay reported while a rest is on screen, so the caveat does not flicker
  /// off between two rest states. Any other error is cleared by a successful write, as before.
  private static func carriedError(_ error: (any Error)?, into state: RestTimerState) -> (any Error)? {
    guard state != .idle, case .authorizationDenied? = error as? RestControllerError else { return nil }
    return error
  }

  /// One wake at the running deadline, not a ticking loop. A live alarm's own updates drive
  /// reconciliation, but when there is none (alarms are off, or scheduling failed) nothing else
  /// would notice that the rest is over, and the bar would sit at "Resting 0:00".
  private func armDeadlineWake() {
    deadlineWake?.cancel()
    deadlineWake = nil
    guard case .running(let end) = state else { return }
    deadlineWake = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
      guard !Task.isCancelled else { return }
      self?.reconcile()
    }
  }

  private func reconcile() {
    guard configured, !reconcileQueued else { return }
    reconcileQueued = true
    enqueue {
      self.reconcileQueued = false
      await self.runReconciliation()
    }
  }

  private func runReconciliation() async {
    defer { refreshRestEndsSilently() }
    let desired = checkpoint
    do {
      // Permission comes before any alarm query, so a query that fails before the lifter has
      // answered the prompt cannot be what keeps the prompt from ever appearing. Only a rest
      // that still needs an alarm asks.
      var authorized = operations.isAuthorized()
      if !authorized, case .running(let end) = desired.state, end > .now {
        authorized = try await operations.requestAuthorization()
      }
      var retained: [RestCheckpoint.RetiredAlarm] = []
      for alarm in desired.retiredAlarms {
        // The OS may hide a denied app's alarms or refuse to describe them. `RestAlarmLedger` says
        // what each answer means, including for an alarm the journal says was never scheduled; a
        // failed cancel is an error only while permission is granted.
        let found: Bool? = try? operations.contains(alarm.id)
        switch RestAlarmLedger.disposition(
          authorized: authorized, found: found, wasScheduled: alarm.wasScheduled)
        {
        case .drop: break
        case .keep: retained.append(alarm)
        case .cancel:
          do { try operations.cancel(alarm.id) } catch {
            if authorized { throw error }
            retained.append(alarm)
          }
        }
      }
      try await persist(RestCheckpoint(state: desired.state, metadata: desired.metadata,
        alarmID: desired.alarmID, scheduledAlarmID: desired.scheduledAlarmID, retiredAlarms: retained))
      if case .running(let end) = desired.state {
        if authorized, let id = desired.alarmID {
          let exists = try operations.contains(id)
          // Past the deadline, an alarm that is still there is ringing and its Stop ends the rest.
          // One that is gone leaves nothing to end the rest, so the rest is over.
          if !exists, end <= .now {
            await transition(to: .idle, metadata: nil)
            return
          }
          // Before the deadline a missing alarm is scheduled again under its journalled ID. It was
          // never scheduled, or the OS lost it (after a restart, for example), and the rest is still
          // owed to the lifter. Cancelling it here would end a rest that has time left.
          if end > .now, let metadata = desired.metadata {
            if !exists {
              // The attempt is journalled before the OS is asked. A crash between the two would
              // otherwise leave an alarm the OS holds that the journal says was never requested,
              // which is the one alarm the bounded cleanup of unscheduled IDs must never forget.
              try await persist(RestCheckpoint(state: desired.state, metadata: desired.metadata,
                alarmID: id, scheduledAlarmID: id, retiredAlarms: retained))
              try await operations.schedule(id, .seconds(max(0, end.timeIntervalSinceNow)), metadata)
            }
            try await persist(RestCheckpoint(state: desired.state, metadata: desired.metadata,
              alarmID: id, scheduledAlarmID: id, retiredAlarmIDs: []))
          }
        } else if end <= .now {
          // No alarm can end this rest, so the app ends it at its deadline.
          await transition(to: .idle, metadata: nil)
          return
        } else if !authorized {
          // The durable deadline stays: the countdown still runs in the app, it just cannot
          // alert. The deadline wake ends it, and an authorization update schedules it.
          throw RestControllerError.authorizationDenied
        }
      }
      if pendingTransition == nil {
        // Denied alarms are reported for as long as a rest is on screen, paused or running.
        lastError = (!authorized && checkpoint.state != .idle) ? RestControllerError.authorizationDenied : nil
      }
    } catch {
      lastError = error
    }
  }

  private func persist(_ value: RestCheckpoint) async throws {
    try await save?(value)
    checkpoint = value
  }

  /// See `restEndsSilently`. Latched while a rest runs; it is not cleared when the rest ends.
  private func refreshRestEndsSilently() {
    if checkpoint.state.isRunning { restEndsSilently = issue != nil }
  }
}

/// Injectable OS boundary for deterministic scheduling, cancellation and relaunch tests.
@MainActor
public struct RestAlarmOperations {
  public let updates: () -> AsyncStream<Void>
  public let contains: (UUID) throws -> Bool
  public let cancel: (UUID) throws -> Void
  public let isAuthorized: () -> Bool
  public let requestAuthorization: () async throws -> Bool
  public let schedule: (UUID, Duration, RestMetadata) async throws -> Void
  /// Every alarm this app holds. Used only to reset after an unreadable journal.
  public let alarmIDs: () throws -> [UUID]

  public init(contains: @escaping (UUID) throws -> Bool, cancel: @escaping (UUID) throws -> Void,
    isAuthorized: @escaping () -> Bool, requestAuthorization: @escaping () async throws -> Bool,
    schedule: @escaping (UUID, Duration, RestMetadata) async throws -> Void,
    updates: @escaping () -> AsyncStream<Void> = { AsyncStream { $0.finish() } },
    alarmIDs: @escaping () throws -> [UUID] = { [] }) {
    self.updates = updates
    self.contains = contains; self.cancel = cancel; self.isAuthorized = isAuthorized
    self.requestAuthorization = requestAuthorization; self.schedule = schedule
    self.alarmIDs = alarmIDs
  }

  public static var live: Self {
    Self(contains: { try RestAlarmService.contains(id: $0) }, cancel: { try RestAlarmService.cancel(id: $0) },
      isAuthorized: { RestAlarmService.isAuthorized }, requestAuthorization: { try await RestAlarmService.requestAuthorization() },
      schedule: { id, duration, metadata in
        try await RestAlarmService.schedule(.init(id: id, duration: duration, metadata: metadata))
      }, updates: { RestAlarmService.updates }, alarmIDs: { try RestAlarmService.alarmIDs() })
  }
}

private enum RestControllerError: Error { case journalUnavailable, authorizationDenied }
#endif
