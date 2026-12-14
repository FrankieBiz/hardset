import Foundation
import HardsetCore
import Observation
import SQLiteData

/// Drives one live workout: holds the exercise states, persists sets, and asks for rest.
///
/// The ordering here is the whole point, and it is the opposite of what is convenient:
/// **the row is marked logged only after the write succeeds.** A coordinator that optimistically
/// ticks the check mark and then discovers the write failed has told the user a lie about their
/// training, which is unrecoverable in a way a spinner is not. Rest is likewise requested only
/// after a successful write — a timer running for a set that was not saved is worse than no
/// timer.
///
/// The rest timer arrives as a closure rather than as `RestTimerController` directly. AlarmKit
/// exists only in the iPhoneOS SDK, so depending on it here would drag this type — and its
/// tests — onto a simulator. Injected, the coordinator's logic runs on the host in
/// milliseconds and a test can assert exactly what rest was requested.
@MainActor
@Observable
public final class SessionCoordinator {
  public let sessionID: SessionID
  /// Settable, because SwiftUI binds directly into a row's draft as the user types — that is
  /// what `@Observable` plus `@Bindable` is for, and a `private(set)` here would force a
  /// pass-through mutator for every keystroke.
  ///
  /// The protected behaviour is not write access, it is ordering: `logSet` is the only thing
  /// that may set `loggedSetID` or request rest, because it is the only place that knows the
  /// write succeeded. Marking a slot logged by hand is how you end up with a check mark on a
  /// set that was never saved.
  public var exercises: [ExerciseLogState]
  /// Surfaced rather than swallowed: a failed write must be visible in the UI, because the
  /// user's alternative is discovering it days later in their history.
  public private(set) var lastError: (any Error)?
  /// Which command produced `lastError`, set and cleared with it. The same store error can come
  /// from different commands (a closed workout refuses a log, an undo and a reorder alike), so
  /// this is what lets the UI say what did not happen in the lifter's terms.
  public private(set) var lastFailedCommand: SessionCommand?
  public private(set) var isFinished = false
  /// True once `discard()` has deleted this workout. Like `isFinished`, it tells the root the
  /// coordinator is done with, so it can be dropped.
  public private(set) var isDiscarded = false
  /// When the workout began, as stored. Restored on resume rather than re-read from the clock,
  /// so a recovered workout keeps its real start.
  public let startedAt: Date
  /// Records set by the most recently logged set, or empty. Cleared on the next log so a
  /// celebration cannot linger onto a set that did not earn it, and when the set that earned it
  /// is undone or removed.
  public private(set) var lastRecords: [PersonalRecord] = []
  /// The movement whose set produced `lastRecords`, so the record card can name it. Cleared with
  /// them. Kept here, beside the records, because the screen cannot tell from a successful log
  /// whether a set was written or the row was already saved.
  public private(set) var lastRecordsExerciseName: String?
  /// The series, a movement on a machine, the set that produced `lastRecords` was logged on, and the
  /// load step the record detector was given for it. They let the notice open the working behind its
  /// records from the saved history. Cleared with the records.
  public private(set) var lastRecordsKey: ProgressionKey?
  public private(set) var lastRecordsIncrementKg: Double?
  /// The saved sets across the workout.
  ///
  /// Stored, and updated only by the commands that save or delete sets, rather than derived from
  /// `exercises`. Every keypad digit writes into `exercises`, so a derived count made any view
  /// that showed it re-render on each keystroke.
  public private(set) var loggedSetCount = 0
  /// Whether the workout holds at least one saved set, warm-ups included. An empty workout is one
  /// with none: the screen offers Discard for it, because finishing it would save a session with
  /// no count and no receipt, which History would list as a workout that did nothing.
  public var hasLoggedSets: Bool { loggedSetCount > 0 }
  /// When the newest saved set was written, or `nil` when nothing is saved. Stored for the same
  /// reason as `loggedSetCount`. Useful as an honest finish time for a workout left open.
  public private(set) var lastLoggedAt: Date?

  /// The set whose save produced `lastRecords`, so undoing or removing it clears them. `nil` when
  /// there are none. A screen that lets the lifter dismiss the card remembers which set it
  /// dismissed, so the next set that earns one is shown.
  public private(set) var lastRecordsSetID: SetID?

  /// The exercise-state id the running rest follows, so the rest bar can offer that movement's next
  /// rest. `nil` when this coordinator has not started the rest that is running, as after a
  /// relaunch; see `restExerciseID(matching:)`.
  public private(set) var restExerciseID: UUID?
  /// The saved set whose log started the rest that is running, so taking that set back can end the
  /// rest it started. `nil` when the rest running was not started by a log: one chosen from the
  /// card, one restored after a relaunch, or none at all. Set only by `logSet`, and cleared with the
  /// rest it describes, by `startRest` and `endRest`, so a later or different rest is never ended on
  /// behalf of a set that did not start it.
  private var restStartedBySetID: SetID?
  /// What this coordinator last asked the timer to run. The screen shows it when the timer reports
  /// none of its own, as in previews and the tour's demo timer.
  public private(set) var restMetadata: RestMetadata?
  /// The rest the lifter last chose for each movement, kept so a render never reads the device
  /// preferences. The preferences stay the authority when there are any: this mirrors them for
  /// display, and is the only memory there is when a coordinator is built without them.
  public private(set) var rememberedRest: [ExerciseID: Duration] = [:]

  /// Maps an `ExerciseLogState.id` to its `sessionExercises` row id.
  ///
  /// Held here rather than on `ExerciseLogState` because a storage row id is a storage concern and
  /// `HardsetCore` must not learn about one. Without it, a machine change has nowhere to be
  /// written, and the plan in the database silently contradicts the sets that were logged.
  private var planRowIDs: [UUID: UUID] = [:]

  private let store: LoggerStore
  private let now: () -> Date
  private let restAfterSet: Duration?
  private let onStartRest: (Duration, RestMetadata) -> Void
  private let restPreferences: RestPreferences?
  private let showsRIR: () -> Bool
  private let onCancelRest: () -> Void

  /// - Parameters:
  ///   - restAfterSet: A fixed rest to request after a working set when the lifter has chosen none
  ///     for that movement. `nil`, as the app passes it, means nothing starts for a movement with no
  ///     remembered rest. There is no built-in default: a rest prescription is a training decision,
  ///     and inventing 90 seconds here would be the app asserting something it has no basis for.
  ///   - onStartRest: Where a rest request goes. Left empty in tests and in previews.
  ///   - restPreferences: Where each movement's last chosen rest is remembered. With it, a working
  ///     set starts the rest the lifter last chose for its movement: the app's own path. Without it,
  ///     only what is chosen during this workout is remembered.
  ///   - onCancelRest: Where the end of a rest goes: skipping it, and the workout closing.
  ///   - showsRIR: Whether the optional reps-in-reserve report is recorded with a set. Read at the
  ///     moment of the write, so turning the device preference off stops new reports without
  ///     touching what is already stored. Defaults to off, which writes nothing.
  /// The gym this session is at, when one is known.
  ///
  /// Retained rather than re-read per render: the machine picker needs it to offer the rest of the
  /// gym's equipment, and a view that queried for it on every body evaluation would hit the
  /// database inside the logging path.
  public private(set) var gymID: GymID?

  /// - Parameter startedAt: The stored start of the session. Defaults to `now()` for previews and
  ///   tests that build a coordinator by hand; `start` and `resume` always pass the stored value.
  public init(
    store: LoggerStore,
    sessionID: SessionID,
    exercises: [ExerciseLogState],
    gymID: GymID? = nil,
    startedAt: Date? = nil,
    now: @escaping () -> Date = { Date() },
    restAfterSet: Duration? = nil,
    onStartRest: @escaping (Duration, RestMetadata) -> Void = { _, _ in },
    restPreferences: RestPreferences? = nil,
    showsRIR: @escaping () -> Bool = { false },
    onCancelRest: @escaping () -> Void = {}
  ) {
    self.store = store
    self.sessionID = sessionID
    self.exercises = exercises
    self.gymID = gymID
    self.startedAt = startedAt ?? now()
    self.now = now
    self.restAfterSet = restAfterSet
    self.onStartRest = onStartRest
    self.restPreferences = restPreferences
    self.showsRIR = showsRIR
    self.onCancelRest = onCancelRest
    refreshSavedSummary()
    refreshRememberedRest()
  }

  /// Opens a session and builds its exercise states from one history read.
  ///
  /// The snapshot is taken here, once, and excludes the session being started so a resumed
  /// workout cannot suggest values from its own sets.
  public static func start(
    store: LoggerStore,
    gymID: GymID? = nil,
    title: String = "",
    plan: [PlannedExercise],
    templateID: TemplateID? = nil,
    weightUnit: WeightUnit = .kilograms,
    now: @escaping () -> Date = { Date() },
    restAfterSet: Duration? = nil,
    onStartRest: @escaping (Duration, RestMetadata) -> Void = { _, _ in },
    restPreferences: RestPreferences? = nil,
    showsRIR: @escaping () -> Bool = { false },
    onCancelRest: @escaping () -> Void = {}
  ) throws -> SessionCoordinator {
    let startedAt = now()
    // Prepare fallible reads before creating durable state. There is no new
    // session to exclude yet, and a read failure must not abandon an empty one.
    let snapshot = try store.priorPerformanceSnapshot(
      for: plan.map(\.progressionKey),
      asOf: startedAt
    )
    let modalities = try store.modalities(for: plan.map(\.exerciseID))

    var states: [ExerciseLogState] = []
    var rowIDs: [UUID: UUID] = [:]
    // Read from the machines table rather than trusting the caller. `start` used to take whatever
    // increment was passed in — and nothing in the app passed one — while `resume` read it from
    // storage, so the same set could be a record before a restart and not after.
    let increments = try store.machineIncrements(for: plan.compactMap(\.machineID))
    let saved = try store.startSession(
      gymID: gymID, title: title, at: startedAt, plan: plan, templateID: templateID)
    for (position, planned) in plan.enumerated() {
      let state = ExerciseLogState.build(
        exerciseID: planned.exerciseID,
        machineID: planned.machineID,
        exerciseName: planned.exerciseName,
        machineName: planned.machineName,
        machineIncrementKg: planned.machineID.flatMap { increments[$0] }
          ?? planned.machineIncrementKg,
        modality: modalities[planned.exerciseID],
        snapshot: snapshot,
        plannedSets: planned.plannedSets,
        repRange: planned.repRange,
        weightUnit: weightUnit,
        addsLoad: modalities[planned.exerciseID]?.estimatesOneRepMax ?? false
      )
      rowIDs[state.id] = saved.planRowIDs[position]
      states.append(state)
    }

    let coordinator = SessionCoordinator(
      store: store,
      sessionID: saved.sessionID,
      exercises: states,
      gymID: gymID,
      startedAt: startedAt,
      now: now,
      restAfterSet: restAfterSet,
      onStartRest: onStartRest,
      restPreferences: restPreferences,
      showsRIR: showsRIR,
      onCancelRest: onCancelRest
    )
    coordinator.planRowIDs = rowIDs
    return coordinator
  }

  /// Rebuilds a coordinator for a workout that was left open.
  ///
  /// This is the crash-recovery path: the app was killed mid-set, the phone died, or the session
  /// was left running overnight. Nothing is assumed about how long ago that was and nothing is
  /// closed automatically — an abandoned session is finished by an explicit choice, never by the
  /// app deciding "now" is the end. That is the bug the ancestor app shipped as 9,749-minute
  /// workouts.
  ///
  /// Returns `nil` when no session is open, which is the normal case.
  public static func resume(
    store: LoggerStore,
    weightUnit: WeightUnit = .kilograms,
    now: @escaping () -> Date = { Date() },
    restAfterSet: Duration? = nil,
    onStartRest: @escaping (Duration, RestMetadata) -> Void = { _, _ in },
    restPreferences: RestPreferences? = nil,
    showsRIR: @escaping () -> Bool = { false },
    onCancelRest: @escaping () -> Void = {}
  ) throws -> SessionCoordinator? {
    guard let recovery = try store.recoverySnapshot(asOf: now()) else { return nil }
    return restore(
      recovery, store: store, weightUnit: weightUnit, now: now, restAfterSet: restAfterSet,
      onStartRest: onStartRest, restPreferences: restPreferences,
      showsRIR: showsRIR, onCancelRest: onCancelRest)
  }

  /// Asynchronously reads the complete recovery snapshot, then builds actor-owned state.
  public static func loadResume(
    store: LoggerStore,
    weightUnit: WeightUnit = .kilograms,
    now: @escaping () -> Date = { Date() },
    restAfterSet: Duration? = nil,
    onStartRest: @escaping (Duration, RestMetadata) -> Void = { _, _ in },
    restPreferences: RestPreferences? = nil,
    showsRIR: @escaping () -> Bool = { false },
    onCancelRest: @escaping () -> Void = {}
  ) async throws -> SessionCoordinator? {
    guard let recovery = try await store.loadRecoverySnapshot(asOf: now()) else { return nil }
    try Task.checkCancellation()
    return restore(
      recovery, store: store, weightUnit: weightUnit, now: now, restAfterSet: restAfterSet,
      onStartRest: onStartRest, restPreferences: restPreferences,
      showsRIR: showsRIR, onCancelRest: onCancelRest)
  }

  private static func restore(
    _ recovery: SessionRecoverySnapshot, store: LoggerStore, weightUnit: WeightUnit,
    now: @escaping () -> Date, restAfterSet: Duration?,
    onStartRest: @escaping (Duration, RestMetadata) -> Void,
    restPreferences: RestPreferences?, showsRIR: @escaping () -> Bool,
    onCancelRest: @escaping () -> Void
  ) -> SessionCoordinator {
    let session = recovery.session
    let planned = recovery.planned
    let written = recovery.written
    let snapshot = recovery.prior

    // Previously grouped by EXERCISE, not by progression key. A lifter who moves machines mid-exercise
    // produces sets with mixed machine ids under one plan row, and keying on the machine returned
    // only the subset that happened to match — reporting written sets as unlogged and inviting the
    // user to log them again. The set's machine is still recorded on the set itself; it is simply
    // not what identifies which plan row the set belongs to.
    //
    // Grouping only by exercise would merge two blocks of the same movement.
    // Grouped by PLAN ROW where the set records one. That is what distinguishes two blocks of the
    // same movement, which neither of the earlier keys could: grouping by machine lost sets when a
    // lifter moved mid-exercise, and grouping by exercise made both blocks claim the same sets.
    //
    // Sets written before the column existed carry no plan row, so they fall back to exercise
    // matching — and only into the FIRST plan row for that exercise, so they are attributed once
    // rather than to every block.
    let byPlanRow = Dictionary(
      grouping: written.filter { $0.sessionExerciseID != nil }
    ) { $0.sessionExerciseID! }
    let orphansByExercise = Dictionary(
      grouping: written.filter { $0.sessionExerciseID == nil }
    ) { $0.exerciseID }
    var claimedOrphans = Set<ExerciseID>()

    var rowIDs: [UUID: UUID] = [:]
    let states = planned.map { entry -> ExerciseLogState in
      var own = byPlanRow[entry.id] ?? []
      if !claimedOrphans.contains(entry.exerciseID),
        let orphans = orphansByExercise[entry.exerciseID]
      {
        claimedOrphans.insert(entry.exerciseID)
        own += orphans
      }
      let logged = own
        .sorted {
          if $0.setOrdinal != $1.setOrdinal { return $0.setOrdinal < $1.setOrdinal }
          if $0.completedAt != $1.completedAt { return $0.completedAt < $1.completedAt }
          return $0.id.rawValue.uuidString < $1.id.rawValue.uuidString
        }
        .map {
          ExerciseLogState.LoggedSetSummary(
            setID: $0.id, weightKg: $0.weightKg, reps: $0.reps,
            rir: RIR(storedValue: $0.rpe), isWarmup: $0.isWarmup,
            machineID: $0.machineID, completedAt: $0.completedAt
          )
        }
      let state = ExerciseLogState.resume(
        exerciseID: entry.exerciseID,
        machineID: entry.machineID,
        exerciseName: entry.exerciseName,
        machineName: entry.machineName,
        // Restored, not defaulted. Dropping it makes record detection fall back to a step size the
        // equipment may be unable to hit.
        machineIncrementKg: entry.machineIncrementKg,
        // Also restored: a reopened barbell movement must not grow a machine chip it never had.
        modality: entry.modality,
        loggedSets: logged,
        snapshot: snapshot,
        plannedSets: entry.plannedSets,
        // The rep range lives on the session's own row, so a restart gets the same targets back
        // without the saved workout, which may have been edited or archived since.
        repRange: entry.repRange,
        weightUnit: weightUnit,
        addsLoad: entry.modality?.estimatesOneRepMax ?? false
      )
      rowIDs[state.id] = entry.id
      return state
    }

    let coordinator = SessionCoordinator(
      store: store,
      sessionID: session.id,
      exercises: states,
      // Read back from the session row, so a recovered workout offers the same gym's equipment.
      gymID: session.gymID,
      startedAt: session.timeline.startedAt,
      now: now,
      restAfterSet: restAfterSet,
      onStartRest: onStartRest,
      restPreferences: restPreferences,
      showsRIR: showsRIR,
      onCancelRest: onCancelRest
    )
    coordinator.planRowIDs = rowIDs
    return coordinator
  }

  /// How a logged set compares with the same set last time on its machine, for the set row's
  /// "+1 rep" mark. `nil` is the honest answer whenever there is nothing to compare; see
  /// `ExerciseLogState.comparison(forSlotID:)`.
  public func comparison(forSlotID slotID: UUID, inExercise exerciseStateID: UUID) -> SetComparison? {
    exercises.first { $0.id == exerciseStateID }?.comparison(forSlotID: slotID)
  }

  /// Adds a movement to the workout in progress.
  ///
  /// Reads history for just this movement rather than re-reading the session's, so mid-workout
  /// additions cost one small query instead of redoing session start.
  ///
  /// With no machine named and a gym known, the movement opens on the machine it was most
  /// recently logged on at this gym, with that machine's name and step, so "Last time" and the
  /// prefill are there without two extra taps. It is the lifter's own last choice rather than a
  /// guess, and the chip stays changeable. Without a gym, or with no such machine, nothing is
  /// preselected; a failed lookup adds the movement without one rather than not at all.
  @discardableResult
  public func addExercise(
    exerciseID: ExerciseID,
    exerciseName: String,
    machineID: MachineID? = nil,
    machineName: String? = nil,
    machineIncrementKg: Double? = nil,
    plannedSets: Int? = nil
  ) -> Bool {
    var machineID = machineID
    var machineName = machineName
    var machineIncrementKg = machineIncrementKg
    if machineID == nil, let gymID,
      let recent = try? store.mostRecentMachine(for: exerciseID, at: gymID)
    {
      machineID = recent.id
      machineName = recent.displayName
      machineIncrementKg = recent.stackIncrementKg
    }
    let key = ProgressionKey(exerciseID: exerciseID, machineID: machineID)
    do {
      let snapshot = try store.priorPerformanceSnapshot(
        for: [key], excluding: sessionID, asOf: now()
      )
      let resolvedIncrement =
        machineIncrementKg
        ?? (machineID.flatMap { try? store.machineIncrements(for: [$0])[$0] })
      // The movement's own equipment, so a barbell added mid-workout is offered no machine chip. A
      // failed lookup adds the movement with no modality rather than not at all, as the machine
      // lookup above does.
      let modality = (try? store.modalities(for: [exerciseID]))?[exerciseID]
      let state = ExerciseLogState.build(
        exerciseID: exerciseID,
        machineID: machineID,
        exerciseName: exerciseName,
        machineName: machineName,
        machineIncrementKg: resolvedIncrement,
        modality: modality,
        snapshot: snapshot,
        plannedSets: plannedSets
      )
      let rowID = try store.addExercise(
        to: sessionID,
        exerciseID: exerciseID,
        machineID: machineID,
        position: exercises.count,
        plannedSets: plannedSets
      )
      planRowIDs[state.id] = rowID
      exercises.append(state)
      refreshRememberedRest()
      clearError()
      return true
    } catch {
      return fail(error, .addExercise)
    }
  }

  /// Convenience for the picker, which hands back a `CatalogEntry`.
  @discardableResult
  public func addExercise(
    _ entry: CatalogEntry,
    machineID: MachineID? = nil,
    machineName: String? = nil,
    machineIncrementKg: Double? = nil,
    plannedSets: Int? = nil
  ) -> Bool {
    addExercise(
      exerciseID: entry.id,
      exerciseName: entry.name,
      machineID: machineID,
      machineName: machineName,
      machineIncrementKg: machineIncrementKg,
      plannedSets: plannedSets
    )
  }

  // MARK: - Logging

  /// Persists one row, then — and only then — marks it logged and requests rest.
  ///
  /// Returns `true` when the set was written. A `false` result leaves the row untouched and
  /// populates `lastError`.
  @discardableResult
  public func logSet(slotID: UUID, inExercise exerciseStateID: UUID) -> Bool {
    guard
      let exerciseIndex = exercises.firstIndex(where: { $0.id == exerciseStateID }),
      let slotIndex = exercises[exerciseIndex].slots.firstIndex(where: { $0.id == slotID })
    else {
      clearRecords()
      return fail(SessionCoordinatorError.unknownSlot, .logSet)
    }

    let exercise = exercises[exerciseIndex]
    let slot = exercise.slots[slotIndex]
    // Already saved, so nothing is written and nothing is claimed: no celebration to clear, no rest
    // to start. Clearing the records first made a repeated tap on a saved row take away the card
    // for the set that had earned it.
    guard !slot.isLogged else { return true }
    clearRecords()
    // A block with no plan row is the same inconsistency `changeMachine` and `removeExercise`
    // refuse. Writing a set without one makes recovery attribute it to a different block.
    guard let planRow = planRowIDs[exercise.id] else {
      return fail(SessionCoordinatorError.untrackedExercise, .logSet)
    }

    do {
      // The Store compares complete benchmarks before insertion, within the save
      // transaction. Claims are returned only after the transaction commits.
      let completedAt = now()
      let saved = try store.logSet(
        sessionID: sessionID,
        exerciseID: exercise.exerciseID,
        machineID: exercise.machineID,
        // The row's write identity, not its view identity: an undone row is re-saved as a new
        // record rather than under the primary key of the one that was deleted.
        commandID: SetID(rawValue: slot.commandID),
        // Stamped so recovery can tell two blocks of the same movement apart. Without it,
        // grouping by exercise made both blocks claim the same sets and double-counted them.
        sessionExerciseID: planRow,
        draft: slot.draft,
        // Derived by the store from what is already written, NOT from the slot index. Recovered
        // slots are renumbered, so a slot-index ordinal reissues one that is already taken.
        setOrdinal: nil,
        isWarmup: slot.isWarmup,
        // RIR shares the existing `rpe` column. It is written only while the device preference
        // offers the field, and read back for display only; no estimate, target or record below
        // reads it.
        rpe: showsRIR() ? slot.draft.rir?.storedValue : nil,
        recordIncrement: exercise.machineIncrementKg,
        at: completedAt
      )
      exercises[exerciseIndex].markLogged(slotID: slotID, setID: saved.setID, completedAt: completedAt)
      refreshSavedSummary()
      clearError()

      // Records are announced only after a successful write, for the same reason the check mark
      // is: a celebration for a set that was not saved is worse than no celebration.
      lastRecords = saved.records
      lastRecordsSetID = saved.records.isEmpty ? nil : saved.setID
      lastRecordsExerciseName = saved.records.isEmpty ? nil : exercise.exerciseName
      lastRecordsKey = saved.records.isEmpty
        ? nil : ProgressionKey(exerciseID: exercise.exerciseID, machineID: exercise.machineID)
      lastRecordsIncrementKg = saved.records.isEmpty ? nil : exercise.machineIncrementKg

      // Warm-ups do not start a rest timer: the user is still warming up. A working set starts the
      // rest the lifter last chose for this movement and, failing that, a fixed one when the caller
      // supplied it. With neither, nothing starts: the app never starts a rest of a length nobody
      // chose.
      if !slot.isWarmup,
        let duration = restLength(for: exercise.exerciseID) ?? restAfterSet
      {
        beginRest(
          duration, inExercise: exerciseStateID,
          setOrdinal: exercises[exerciseIndex].workingOrdinal(ofSlotID: slotID) ?? 1,
          startedBy: saved.setID)
      }
      return true
    } catch {
      return fail(error, .logSet)
    }
  }

  /// Takes back a saved set: deletes its row, then returns the slot to unlogged with its weight
  /// and reps kept as the draft. Editing a saved set is undo, then log again.
  ///
  /// Persist first, as `logSet` does: a failed delete leaves the row ticked, because it is still
  /// saved. The row keeps its id and place; a later log writes a new record. A rest that this
  /// set's log started ends with it, and its alarm with it: the set it was resting from no longer
  /// exists. Any other rest is left alone: one a later set started, one the lifter chose on the
  /// card, and one this coordinator did not start. The celebration is cleared when it belonged
  /// to this set. Undoing a row that is not saved is a no-op that succeeds.
  @discardableResult
  public func undoSet(slotID: UUID, inExercise exerciseStateID: UUID) -> Bool {
    guard
      let exerciseIndex = exercises.firstIndex(where: { $0.id == exerciseStateID }),
      let slot = exercises[exerciseIndex].slots.first(where: { $0.id == slotID })
    else {
      return fail(SessionCoordinatorError.unknownSlot, .undoSet)
    }
    guard let setID = slot.loggedSetID else { return true }
    do {
      try store.deleteLoggedSet(setID, in: sessionID)
      exercises[exerciseIndex].unmarkLogged(slotID: slotID)
      forgetRecords(earnedByAnyOf: [setID])
      endRest(startedByAnyOf: [setID])
      refreshSavedSummary()
      clearError()
      return true
    } catch {
      return fail(error, .undoSet)
    }
  }

  /// Corrects the weight and reps of a saved set without taking it back: the write comes first,
  /// and only once it has succeeded does the row show the new figures. The row never leaves its
  /// saved state, keeps the machine it was saved on and its save time, and a failed write leaves
  /// the screen and the database as they were.
  ///
  /// A correction is not a log. It starts no rest, and it claims no record: it only withdraws the
  /// celebration if that celebration belonged to this set, since the figures that earned it may no
  /// longer be the set's. Correcting to the figures the row already holds writes nothing and
  /// succeeds. An unsaved row is not corrected here; its figures are its draft.
  @discardableResult
  public func correctSet(
    slotID: UUID, inExercise exerciseStateID: UUID, to draft: SetEntryDraft
  ) -> Bool {
    guard
      let exerciseIndex = exercises.firstIndex(where: { $0.id == exerciseStateID }),
      let slot = exercises[exerciseIndex].slots.first(where: { $0.id == slotID })
    else {
      return fail(SessionCoordinatorError.unknownSlot, .correctSet)
    }
    guard let setID = slot.loggedSetID else {
      return fail(SessionCoordinatorError.slotIsNotLogged, .correctSet)
    }
    guard let resolved = draft.resolved() else {
      return fail(LoggerStoreError.incompleteSet, .correctSet)
    }
    if slot.draft.weightKg == resolved.weightKg, slot.draft.reps == resolved.reps {
      clearError()
      return true
    }
    do {
      try store.correctLoggedSet(setID, in: sessionID, to: draft)
      exercises[exerciseIndex].correctLogged(slotID: slotID, to: draft)
      forgetRecords(earnedByAnyOf: [setID])
      refreshSavedSummary()
      clearError()
      return true
    } catch {
      return fail(error, .correctSet)
    }
  }

  public func addSet(inExercise exerciseStateID: UUID, isWarmup: Bool = false) {
    guard let index = exercises.firstIndex(where: { $0.id == exerciseStateID }) else {
      _ = fail(SessionCoordinatorError.unknownExercise, .addSet)
      return
    }
    exercises[index].appendSlot(isWarmup: isWarmup)
  }

  /// Removes a row that was never saved, such as an accidental "Add set". In memory only,
  /// because unsaved rows are never stored. A saved row fails with `.slotIsLogged`: undo it first.
  @discardableResult
  public func removeSlot(slotID: UUID, inExercise exerciseStateID: UUID) -> Bool {
    guard
      let exerciseIndex = exercises.firstIndex(where: { $0.id == exerciseStateID }),
      let slot = exercises[exerciseIndex].slots.first(where: { $0.id == slotID })
    else {
      return fail(SessionCoordinatorError.unknownSlot, .removeSlot)
    }
    guard !slot.isLogged else { return fail(SessionCoordinatorError.slotIsLogged, .removeSlot) }
    exercises[exerciseIndex].removeSlot(id: slotID)
    clearError()
    return true
  }

  /// Removes a movement from the workout: its plan row and this workout's saved sets for it are
  /// deleted in one transaction, and only then does it leave memory. Its sets in other workouts
  /// are history and stay. The UI asks for confirmation first when the movement has saved sets.
  @discardableResult
  public func removeExercise(_ exerciseStateID: UUID) -> Bool {
    guard let index = exercises.firstIndex(where: { $0.id == exerciseStateID }) else {
      return fail(SessionCoordinatorError.unknownExercise, .removeExercise)
    }
    guard let rowID = planRowIDs[exerciseStateID] else {
      return fail(SessionCoordinatorError.untrackedExercise, .removeExercise)
    }
    let exercise = exercises[index]
    let savedSetIDs = exercise.slots.compactMap(\.loggedSetID)
    do {
      try store.removeSessionExercise(
        rowID: rowID, sessionID: sessionID, exerciseID: exercise.exerciseID,
        loggedSetIDs: savedSetIDs
      )
      exercises.remove(at: index)
      planRowIDs[exerciseStateID] = nil
      forgetRecords(earnedByAnyOf: savedSetIDs)
      endRest(startedByAnyOf: savedSetIDs)
      refreshSavedSummary()
      clearError()
      return true
    } catch {
      return fail(error, .removeExercise)
    }
  }

  /// Moves a movement up (`-1`) or down (`+1`) the workout, persisting the whole order first.
  ///
  /// Larger offsets are clamped to the ends. Returns `false` without an error when the movement
  /// is already at that end, because nothing failed: there was nothing to move.
  @discardableResult
  public func moveExercise(_ exerciseStateID: UUID, by offset: Int) -> Bool {
    guard let from = exercises.firstIndex(where: { $0.id == exerciseStateID }) else {
      return fail(SessionCoordinatorError.unknownExercise, .moveExercise)
    }
    let to = min(max(from + offset, 0), exercises.count - 1)
    guard to != from else { return false }
    var reordered = exercises
    reordered.insert(reordered.remove(at: from), at: to)
    let rowIDs = reordered.compactMap { planRowIDs[$0.id] }
    guard rowIDs.count == reordered.count else {
      return fail(SessionCoordinatorError.untrackedExercise, .moveExercise)
    }
    do {
      try store.setSessionExercisePositions(rowIDs, in: sessionID)
      // Moved in place rather than assigning `reordered`, so nothing typed into a row since the
      // copy was taken can be lost.
      exercises.insert(exercises.remove(at: from), at: to)
      clearError()
      return true
    } catch {
      return fail(error, .moveExercise)
    }
  }

  /// Records or changes this workout's gym, so a lifter who started without one, or at the
  /// wrong one, can still record machines. Persisted before `gymID` changes.
  ///
  /// Fails once any movement or saved set carries a machine from another gym, and with
  /// `LoggerStoreError.gymNotFound` for an unknown or archived gym. Naming the gym the workout
  /// already has succeeds without a write.
  ///
  /// The refusal says what holds the machine, because the way out differs. A saved set keeps the
  /// machine it was done on, so while one carries a machine, setting the movements to "Not
  /// recorded" changes nothing about this refusal: that is `.gymChangeConflictsWithSavedSets`, and
  /// only finishing or discarding the workout ends it. With no saved set holding a machine, only
  /// movements do, and clearing them is a remedy that works: `.gymChangeConflictsWithMachines`.
  @discardableResult
  public func setGym(_ gymID: GymID?) -> Bool {
    guard gymID != self.gymID else {
      clearError()
      return true
    }
    do {
      try store.setSessionGym(sessionID, to: gymID)
      self.gymID = gymID
      clearError()
      return true
    } catch LoggerStoreError.machineGymMismatch {
      let savedSetsCarryMachines = exercises.contains { exercise in
        exercise.slots.contains { $0.isLogged && $0.loggedMachineID != nil }
      }
      return fail(
        savedSetsCarryMachines
          ? SessionCoordinatorError.gymChangeConflictsWithSavedSets
          : SessionCoordinatorError.gymChangeConflictsWithMachines,
        .setGym)
    } catch {
      return fail(error, .setGym)
    }
  }

  /// Dismisses the current failure, for instance when the lifter closes its banner.
  public func clearError() {
    lastError = nil
    lastFailedCommand = nil
  }

  /// Moves an exercise to a different machine, re-prefilling the open rows nobody has typed into.
  ///
  /// Reads history for just the new key, which excludes this workout; what was already done on the
  /// destination in this workout is `ExerciseLogState`'s to apply on top, because only it knows.
  /// Logged sets keep the machine they were performed on, because they were performed on it.
  @discardableResult
  public func changeMachine(
    to machineID: MachineID?,
    machineName: String?,
    machineIncrementKg: Double? = nil,
    inExercise exerciseStateID: UUID
  ) -> Bool {
    guard let index = exercises.firstIndex(where: { $0.id == exerciseStateID }) else {
      return fail(SessionCoordinatorError.unknownExercise, .changeMachine)
    }
    let exercise = exercises[index]
    let key = ProgressionKey(exerciseID: exercise.exerciseID, machineID: machineID)
    do {
      let snapshot = try store.priorPerformanceSnapshot(
        for: [key], excluding: sessionID, asOf: now()
      )
      var prior = snapshot.prior(for: key)
      var note: String?
      if prior == nil, let fallback = snapshot.priorAllowingOtherMachines(for: key) {
        prior = fallback.performance
        if fallback.wasOtherMachine { note = "From another machine" }
      }
      // Persist before mutating in memory, so a failed write leaves the two in agreement rather
      // than leaving the app believing something the database does not.
      //
      // A missing row id is refused rather than skipped. Silently not persisting is precisely the
      // defect being fixed here — the app would show the new machine while the database kept the
      // old one — so an untracked exercise fails loudly instead of appearing to succeed.
      guard let rowID = planRowIDs[exercise.id] else {
        return fail(SessionCoordinatorError.untrackedExercise, .changeMachine)
      }
      try store.setSessionExerciseMachine(
        rowID: rowID, machineID: machineID, sessionID: sessionID, exerciseID: exercise.exerciseID
      )
      // Same rule: the equipment's own step size, not whatever the caller happened to know.
      let resolvedIncrement =
        machineIncrementKg
        ?? (machineID.flatMap { try? store.machineIncrements(for: [$0])[$0] })
      exercises[index].changeMachine(
        to: machineID, machineName: machineName, machineIncrementKg: resolvedIncrement,
        prior: prior, priorNote: note
      )
      clearError()
      return true
    } catch {
      return fail(error, .changeMachine)
    }
  }

  // MARK: - Rest

  /// The rest the lifter last chose for each movement, keyed by exercise-state id, for the card's
  /// one-tap control.
  public var lastRestByCard: [UUID: Duration] {
    var byCard: [UUID: Duration] = [:]
    for exercise in exercises {
      if let duration = rememberedRest[exercise.exerciseID] { byCard[exercise.id] = duration }
    }
    return byCard
  }

  /// Starts a rest the lifter chose, from the card's control, and remembers it for the movement so
  /// it is one tap next time. Remembering their own choice is not a default: a movement with none
  /// still asks.
  public func startRest(_ duration: Duration, afterExercise exerciseStateID: UUID) {
    guard let exercise = exercises.first(where: { $0.id == exerciseStateID }) else { return }
    remember(duration, for: exercise.exerciseID)
    let completed = exercise.slots.filter { $0.isLogged && !$0.isWarmup }.count
    beginRest(duration, inExercise: exerciseStateID, setOrdinal: completed)
  }

  /// Remembers the length the lifter picked on the rest bar for a movement's next rest. Starts
  /// nothing: the rest running now is not changed.
  public func rememberRest(_ duration: Duration, forExercise exerciseStateID: UUID) {
    guard let exercise = exercises.first(where: { $0.id == exerciseStateID }) else { return }
    remember(duration, for: exercise.exerciseID)
  }

  /// Ends the running rest, as the lifter skipping it does and as the workout closing does.
  /// Cancelling is unconditional: a rest restored after a relaunch was not started by this
  /// coordinator, but it belongs to the workout all the same.
  public func endRest() {
    onCancelRest()
    restMetadata = nil
    restExerciseID = nil
    restStartedBySetID = nil
  }

  /// Ends the running rest when one of these saved sets is the set whose log started it, because the
  /// set is gone and so is the rest that followed it. A rest that no set of these started is left
  /// running, and so is every rest when none was started by a log.
  private func endRest(startedByAnyOf setIDs: [SetID]) {
    guard let starter = restStartedBySetID, setIDs.contains(starter) else { return }
    endRest()
  }

  /// Re-reads what the lifter last chose for each movement, for a caller that has just changed the
  /// preferences underneath the coordinator, such as a saved workout's own rests being remembered
  /// once the workout exists.
  public func refreshRememberedRest() {
    guard let restPreferences else { return }
    for exercise in exercises {
      guard let stored = restPreferences.lastRest(for: exercise.exerciseID),
        rememberedRest[exercise.exerciseID] != stored
      else { continue }
      rememberedRest[exercise.exerciseID] = stored
    }
  }

  /// The movement a running rest follows. This coordinator's own record while it has one; after a
  /// relaunch the timer remembers the rest and the coordinator does not, so the movement is found
  /// from what the timer reports, by name and machine, and only when that names exactly one block.
  /// Two blocks of one movement on one machine cannot be told apart from a name, and the rest bar
  /// then offers no "next rest" rather than offering it for the wrong block.
  public func restExerciseID(matching metadata: RestMetadata?) -> UUID? {
    if let restExerciseID { return restExerciseID }
    guard let metadata else { return nil }
    let candidates = exercises.filter {
      $0.exerciseName == metadata.exerciseName && $0.machineName == metadata.machineName
    }
    return candidates.count == 1 ? candidates[0].id : nil
  }

  /// The length to start after a working set of this movement: the lifter's own last choice. The
  /// preferences are asked first, so a change made underneath this coordinator is seen.
  private func restLength(for exerciseID: ExerciseID) -> Duration? {
    restPreferences?.lastRest(for: exerciseID) ?? rememberedRest[exerciseID]
  }

  private func remember(_ duration: Duration, for exerciseID: ExerciseID) {
    guard duration > .zero else { return }
    restPreferences?.remember(duration, for: exerciseID)
    rememberedRest[exerciseID] = duration
  }

  /// - Parameter startedBy: The saved set whose log started this rest, or `nil` for a rest the lifter
  ///   chose from the card. It replaces whatever started the rest before.
  private func beginRest(
    _ duration: Duration, inExercise exerciseStateID: UUID, setOrdinal: Int,
    startedBy setID: SetID? = nil
  ) {
    guard let exercise = exercises.first(where: { $0.id == exerciseStateID }) else { return }
    let metadata = RestMetadata(
      exerciseName: exercise.exerciseName,
      setOrdinal: setOrdinal,
      plannedSets: exercise.workingSetCount,
      machineName: exercise.machineName
    )
    restMetadata = metadata
    restExerciseID = exerciseStateID
    restStartedBySetID = setID
    onStartRest(duration, metadata)
  }

  // MARK: - Finishing

  /// Closes the session now. Refuses to double-finish, so `finishedAt` cannot drift.
  ///
  /// A workout the store reports as already finished (on another device, or by a finish that
  /// raced a recovery) is not an error here: the stored instant stands and `isFinished` becomes
  /// true, so the root can let go of it. Any other failure leaves the workout open and throws.
  ///
  /// "Now" is never earlier than the newest saved set. A clock stepped back across a set just logged
  /// would otherwise end the workout before work it contains, which `finish(at:)` refuses when it is
  /// asked for explicitly; the instant is raised to that set instead, so the timeline stays whole
  /// and the lifter is not stranded in a workout they cannot close. A clock that reads earlier than
  /// the workout's own start is not adjusted: that is the store's to refuse, and the lifter is told to
  /// check the device's date and time.
  public func finish() throws {
    let current = now()
    try close(at: current >= startedAt ? max(current, lastLoggedAt ?? current) : current)
  }

  /// Closes the session at a chosen instant, for a workout left open after training ended.
  ///
  /// `endedAt` must lie between the start and now, and not before the newest saved set: a
  /// workout cannot end before work it contains. Anything else throws
  /// `SessionCoordinatorError.invalidFinishTime` and leaves the workout open.
  public func finish(at endedAt: Date) throws {
    guard endedAt >= startedAt, endedAt <= now(), endedAt >= (lastLoggedAt ?? startedAt) else {
      throw SessionCoordinatorError.invalidFinishTime
    }
    try close(at: endedAt)
  }

  private func close(at endedAt: Date) throws {
    do {
      try store.finishSession(sessionID, at: endedAt)
    } catch SessionTimelineError.alreadyFinished {
      // Closed already, so the truthful state is finished. Throwing would leave the screen
      // stuck: the root drops a coordinator only once it reports finished.
    }
    isFinished = true
    // Only now that the workout really is closed: a failed finish leaves the lifter mid-workout,
    // and mid-rest.
    endRest()
  }

  /// Deletes this open workout with its plan and saved sets, for a workout started by mistake.
  /// Sets `isDiscarded`, so the root can drop the coordinator.
  ///
  /// A workout already gone is the outcome asked for, so that succeeds too. A workout already
  /// finished is history and is kept: this throws `LoggerStoreError.sessionClosed` and sets
  /// `isFinished`, which is the truth about it.
  public func discard() throws {
    do {
      try store.discardOpenSession(sessionID)
    } catch LoggerStoreError.sessionNotFound {
      // Removed elsewhere already.
    } catch LoggerStoreError.sessionClosed {
      isFinished = true
      endRest()
      throw LoggerStoreError.sessionClosed
    }
    isDiscarded = true
    clearRecords()
    endRest()
  }

  // MARK: - Bookkeeping

  /// Records a failure beside the command that produced it. Always returns `false`, so a
  /// command can `return fail(...)`.
  private func fail(_ error: any Error, _ command: SessionCommand) -> Bool {
    lastError = error
    lastFailedCommand = command
    return false
  }

  /// Recomputes the stored summaries from the exercises. Assigned only on change, so observers
  /// of the count are not invalidated by a save that leaves it the same.
  private func refreshSavedSummary() {
    let count = exercises.reduce(0) { $0 + $1.loggedCount }
    if count != loggedSetCount { loggedSetCount = count }
    let newest = exercises.compactMap(\.lastLoggedAt).max()
    if newest != lastLoggedAt { lastLoggedAt = newest }
  }

  private func forgetRecords(earnedByAnyOf setIDs: [SetID]) {
    guard let earned = lastRecordsSetID, setIDs.contains(earned) else { return }
    clearRecords()
  }

  private func clearRecords() {
    lastRecords = []
    lastRecordsSetID = nil
    lastRecordsExerciseName = nil
    lastRecordsKey = nil
    lastRecordsIncrementKg = nil
  }
}

/// A coordinator command, named so a failure can be described by what the lifter was doing.
public nonisolated enum SessionCommand: Equatable, Sendable {
  case addExercise
  case logSet
  case undoSet
  case correctSet
  case addSet
  case removeSlot
  case removeExercise
  case moveExercise
  case changeMachine
  case setGym
}

/// One exercise on today's plan, before the session exists.
public nonisolated struct PlannedExercise: Hashable, Sendable {
  public let exerciseID: ExerciseID
  public let machineID: MachineID?
  public let exerciseName: String
  public let machineName: String?
  public let machineIncrementKg: Double?
  public let plannedSets: Int?
  /// The reps this movement is planned for. Stored on the session's own row, so targets and the
  /// finish scorecard never depend on the saved workout that supplied it.
  public let repRange: RepRange?

  public init(
    exerciseID: ExerciseID,
    machineID: MachineID? = nil,
    exerciseName: String,
    machineName: String? = nil,
    machineIncrementKg: Double? = nil,
    plannedSets: Int? = nil,
    repRange: RepRange? = nil
  ) {
    self.exerciseID = exerciseID
    self.machineID = machineID
    self.exerciseName = exerciseName
    self.machineName = machineName
    self.machineIncrementKg = machineIncrementKg
    self.plannedSets = plannedSets
    self.repRange = repRange
  }

  public var progressionKey: ProgressionKey {
    ProgressionKey(exerciseID: exerciseID, machineID: machineID)
  }
}

public enum SessionCoordinatorError: Error, Equatable, Sendable {
  case unknownExercise
  case unknownSlot
  /// The exercise exists in memory but has no `sessionExercises` row id, so a machine change has
  /// nowhere to be written. Only reachable through the public initialiser; `start`, `resume` and
  /// `addExercise` all record the id.
  case untrackedExercise
  /// `removeSlot` was asked to remove a saved row. Saved work is taken back with `undoSet`, which
  /// deletes it from storage first; a row is never dropped from the screen while still saved.
  case slotIsLogged
  /// `correctSet` was asked to correct a row that is not saved. An unsaved row's figures are its
  /// draft, which the keypad writes; there is no saved set to correct.
  case slotIsNotLogged
  /// `setGym` was refused because a movement already carries a machine from another gym and no
  /// saved set does. Machines belong to a gym, so moving the workout would contradict recorded
  /// equipment; setting those movements to "Not recorded" lifts the refusal.
  case gymChangeConflictsWithMachines
  /// `setGym` was refused because a saved set was done on a machine from another gym. A saved set
  /// keeps its machine, so setting the movements to "Not recorded" does not lift this; finishing or
  /// discarding the workout does.
  case gymChangeConflictsWithSavedSets
  /// `finish(at:)` was given an instant before the start or the newest saved set, or in the
  /// future. Nothing was written and the workout is still open.
  case invalidFinishTime
}
