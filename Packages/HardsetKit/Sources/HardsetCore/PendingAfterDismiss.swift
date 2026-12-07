import Foundation

/// What the caller does with a request to run something once the keypad has gone.
public enum PendingAfterDismissStep: Equatable, Sendable {
  /// Nothing is in the way: run it now. It was not held.
  case runNow
  /// The keypad is up. It was queued; dismiss the keypad, and run it when the dismissal reports.
  case beginDismissal
  /// The keypad's own state has cleared but the sheet is still leaving. It was queued behind what
  /// was already waiting; run it when the dismissal reports.
  case waitForDismissal
}

/// How long to wait for a dismissal that has not reported back before running what waits anyway.
/// A generic type cannot hold a stored constant, so it lives here.
public enum PendingAfterDismissTiming {
  /// Longer than a sheet takes to leave on a slow device, shorter than a lifter will wait for a tap
  /// that seems to have done nothing.
  public static let fallbackDelay: Duration = .seconds(1)
}

/// The things asked for while the keypad sheet is on its way out, run once it has gone.
///
/// Another sheet or a dialog opened while the keypad is still presented is refused or queued by the
/// system and pops up later, so the screen closes the keypad first and runs the request after. A
/// single slot for that request lost the first of two, ran a request made after the keypad's state
/// had cleared but before the sheet had left, kept an old request alive across a new tap on a
/// figure, and held a request for ever when the dismissal never reported back, which is what a
/// sheet swapping to a full-screen cover as the text size changes does.
///
/// Requests run in the order they were made, each once. Pure and generic over what is run, so a test
/// queues strings and the screen queues closures.
public struct PendingAfterDismiss<Action> {
  private var queue: [Action] = []
  private var isDismissing = false
  /// Changes whenever something is queued or dropped, so a fallback timer keyed on it restarts for
  /// the newest request and is cancelled when what it waited for is gone.
  public private(set) var generation = 0

  public init() {}

  public var hasPending: Bool { !queue.isEmpty }

  /// Asks to run `action` once the keypad is not presented. `keypadIsPresented` is the screen's own
  /// answer to whether the keypad is up right now. When the result is `.runNow` the caller runs the
  /// action itself and nothing is held.
  public mutating func request(_ action: Action, keypadIsPresented: Bool) -> PendingAfterDismissStep {
    if keypadIsPresented {
      queue.append(action)
      isDismissing = true
      generation += 1
      return .beginDismissal
    }
    if isDismissing {
      queue.append(action)
      generation += 1
      return .waitForDismissal
    }
    return .runNow
  }

  /// The system reported the keypad has gone: everything that waited, in order. A second report, or
  /// one after the fallback has already run them, returns nothing.
  public mutating func finishDismissal() -> [Action] {
    isDismissing = false
    return drain()
  }

  /// The screen has changed its mind about the keypad, as a tap on a figure does: what waited is
  /// stale and must not run later, and nothing is leaving any more.
  public mutating func discard() {
    isDismissing = false
    let hadPending = !queue.isEmpty
    queue.removeAll()
    if hadPending { generation += 1 }
  }

  /// The bounded fallback for a dismissal that never reported back: everything that waited, in order,
  /// once the keypad is confirmed gone. While the keypad is presented it returns nothing and keeps
  /// the queue, because the dismissal has not happened and the report may still come.
  public mutating func flushIfStalled(keypadIsPresented: Bool) -> [Action] {
    guard !keypadIsPresented, !queue.isEmpty else { return [] }
    isDismissing = false
    return drain()
  }

  private mutating func drain() -> [Action] {
    let actions = queue
    queue.removeAll()
    if !actions.isEmpty { generation += 1 }
    return actions
  }
}
