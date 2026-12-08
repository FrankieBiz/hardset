import Foundation

/// What the caller does with a request to run something once the keypad has gone.
public enum PendingAfterDismissStep: Equatable, Sendable {
  /// Nothing is in the way: run it now. It was not held.
  case runNow
  /// The keypad is up. It was held; dismiss the keypad, and run it when the dismissal reports.
  case beginDismissal
  /// The keypad's own state has cleared but a sheet is still leaving. It was held; run it when that
  /// dismissal reports.
  case waitForDismissal
}

/// How long to wait for a dismissal that has not reported back before running what waits anyway.
/// A generic type cannot hold a stored constant, so it lives here.
public enum PendingAfterDismissTiming {
  /// Longer than a sheet takes to leave on a slow device, shorter than a lifter will wait for a tap
  /// that seems to have done nothing.
  public static let fallbackDelay: Duration = .seconds(1)

  /// How long after the fallback retires a presentation its own report is still expected, and
  /// recognised when it arrives. Longer than the fallback itself, so a report that is merely slow is
  /// not taken for the next sheet's, and short enough that a report that never comes (the sheet became
  /// a full-screen cover) does not go on being expected.
  public static let lateReportWindow: Duration = .seconds(5)
}

/// The thing asked for while the keypad sheet is on its way out, run once that sheet has gone.
///
/// Another sheet or a dialog opened while the keypad is still presented is refused or queued by the
/// system and pops up later, so the screen closes the keypad first and runs the request after. The
/// bookkeeping has to know which keypad it is waiting for:
///
/// - Every presentation of the keypad has a number, and a request waits for the dismissal of the
///   presentation it was made on. The system reports a dismissal without saying which sheet it was, so
///   reports are taken in the order the dismissals began, and a late report from an old sheet cannot
///   run what was asked of a newer one that is still up.
/// - A dismissal the lifter starts by hand, with Done or a swipe, is marked as begun like any other,
///   so a request made a moment later waits for it instead of running into the sheet that is leaving.
/// - Only the latest request is kept. Two requests for one dismissal would set the screen's sheet state
///   twice in one pass, and the first of them was never seen by the lifter, who was still looking at
///   the keypad when they tapped the second.
/// - A dismissal that never reports back, as when the sheet swaps for a full-screen cover while the
///   text size changes, is finished by a bounded fallback that names the presentation it waited for.
/// - The fallback cannot tell a report that is lost from one that is only late, and the system never
///   says which sheet a report is for. So a presentation the fallback retires keeps owing one report,
///   for `PendingAfterDismissTiming.lateReportWindow`: the next report to arrive is taken for it and
///   runs nothing, and the report after that is the next sheet's own. Taken the other way, a late
///   report ran what was asked of a newer sheet while that sheet was still leaving.
///
/// Pure and generic over what is run, so a test queues strings and the screen queues closures.
public struct PendingAfterDismiss<Action> {
  /// The number of the latest presentation of the keypad; 0 before the first.
  public private(set) var presentation = 0
  /// Whether that presentation is still up, as far as this value has been told.
  private var isOpen = false
  /// Presentations whose dismissal has begun and has not been reported, oldest first.
  private var leaving: [Int] = []
  /// The latest request, and the presentation whose dismissal it waits for.
  private var pending: (after: Int, action: Action)?
  /// Changes whenever something is held, dropped, begun or finished, so a fallback timer keyed on it
  /// restarts for what is newest and is cancelled when what it waited for is gone.
  public private(set) var generation = 0
  /// Presentations the fallback retired before their report came, with when, oldest first. Each is
  /// owed one report, which is dropped when it comes, or when the window passes.
  private var late: [(id: Int, retiredAt: ContinuousClock.Instant)] = []
  private let clock: @Sendable () -> ContinuousClock.Instant

  public init(clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }) {
    self.clock = clock
  }

  public var hasPending: Bool { pending != nil }
  /// A dismissal has begun and has not been reported.
  public var isDismissing: Bool { !leaving.isEmpty }
  /// The newest presentation whose dismissal is still owed: the one a fallback timer waits for.
  public var latestLeaving: Int? { leaving.last }

  /// The keypad opened on a figure, a new presentation. Returns its number.
  @discardableResult
  public mutating func presentationBegan() -> Int {
    presentation += 1
    isOpen = true
    return presentation
  }

  /// The keypad is going: Done, a swipe, a set logged from the pad, anything that clears it. Marks the
  /// dismissal as begun, once for the presentation, so the sheet that is leaving is waited for by
  /// whatever is asked of the screen from here until it reports.
  public mutating func dismissalBegan() {
    guard isOpen else { return }
    markLeaving()
  }

  /// Asks to run `action` once the keypad is not presented. `keypadIsPresented` is the screen's own
  /// answer to whether the keypad is up right now. When the result is `.runNow` the caller runs the
  /// action itself and nothing is held. Any other result holds it, replacing an earlier request.
  public mutating func request(_ action: Action, keypadIsPresented: Bool) -> PendingAfterDismissStep {
    if keypadIsPresented {
      markLeaving()
      pending = (presentation, action)
      generation += 1
      return .beginDismissal
    }
    if let newest = leaving.last {
      pending = (newest, action)
      generation += 1
      return .waitForDismissal
    }
    return .runNow
  }

  /// The system reported a keypad has gone, without saying which. Reports arrive in the order the
  /// dismissals began. One that a retired presentation is still owed (see the type's note) is that
  /// presentation's, and returns nothing; otherwise this finishes the oldest dismissal that is owed, and
  /// returns what waited for it or an older one. A report with nothing owed returns nothing.
  public mutating func finishDismissal() -> Action? {
    let now = clock()
    late.removeAll { now - $0.retiredAt > PendingAfterDismissTiming.lateReportWindow }
    if !late.isEmpty {
      late.removeFirst()
      return nil
    }
    guard let oldest = leaving.first else { return nil }
    return finishDismissal(id: oldest)
  }

  /// The dismissal of presentation `id` is over, and so are those of every older presentation: a newer
  /// sheet cannot have been presented while an older one was still up. Returns the request that waited
  /// for it, if it was made on this presentation or an older one, and never one made on a newer one. A
  /// report that names its presentation settles anything a retired one of them still owed.
  public mutating func finishDismissal(id: Int) -> Action? {
    late.removeAll { $0.id <= id }
    return settle(through: id)
  }

  /// The bounded fallback for a dismissal that has not reported back, for the presentation it waited
  /// for. It finishes that dismissal and returns what waited, as a report would, unless that
  /// presentation is the one still up, in which case nothing has been dismissed and nothing happens.
  ///
  /// The presentations it retires keep owing the report the system has not yet sent, for
  /// `PendingAfterDismissTiming.lateReportWindow`, so that report is not taken for a newer sheet's.
  public mutating func flushStalled(through id: Int, keypadIsPresented: Bool) -> Action? {
    guard !(keypadIsPresented && id >= presentation) else { return nil }
    let now = clock()
    let retired = leaving.filter { $0 <= id }
    let action = settle(through: id)
    late.append(contentsOf: retired.map { (id: $0, retiredAt: now) })
    return action
  }

  /// The screen has changed its mind about the keypad, as a tap on a figure does: a request that
  /// waited is stale and must not run later, over the keypad that is opening. A dismissal that is
  /// still coming is still coming, and is still waited for.
  public mutating func discard() {
    guard pending != nil else { return }
    pending = nil
    generation += 1
  }

  /// Finishes the dismissals of presentation `id` and every older one, and takes the request that
  /// waited for them.
  private mutating func settle(through id: Int) -> Action? {
    let owed = leaving.count
    leaving.removeAll { $0 <= id }
    if leaving.count != owed { generation += 1 }
    guard let held = pending, held.after <= id else { return nil }
    pending = nil
    generation += 1
    return held.action
  }

  private mutating func markLeaving() {
    isOpen = false
    guard !leaving.contains(presentation) else { return }
    leaving.append(presentation)
    generation += 1
  }
}
