import Foundation

/// Refuses a "Log set" tap that lands too soon after the keypad moved to a field, unless the lifter
/// has typed or stepped something since.
///
/// "Next" and "Log set" sit in the same place on the pad, and the reps field Next opens is already
/// prefilled from last time, so it is loggable the moment it appears. A double tap on Next, or a
/// thumb still travelling when the label changes, therefore saved a set nobody confirmed, and a
/// logged set starts a rest and can claim a record. Half a second is longer than a double tap and
/// shorter than a lifter reading a figure and deciding it is right.
///
/// Pure and clocked, like the rest of Core's timing rules, so a test moves the clock and never
/// waits. The clock is monotonic: a wall clock that steps back cannot hold the button shut.
public struct KeypadLogGuard: Sendable {
  /// How long after a retarget a tap on "Log set" with nothing entered is refused.
  public static let window: Duration = .milliseconds(500)

  private let window: Duration
  private let clock: @Sendable () -> ContinuousClock.Instant
  private var armedAt: ContinuousClock.Instant?
  private var hasEntry = false

  public init(
    window: Duration = KeypadLogGuard.window,
    clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) {
    self.window = window
    self.clock = clock
  }

  /// The keypad opened on a field, or moved to another one: Next, a tap on another figure, another
  /// set. Starts the window again and forgets any entry made on the field it left.
  public mutating func arm() {
    armedAt = clock()
    hasEntry = false
  }

  /// A digit, a decimal point, a delete or a quick step was pressed on the field the keypad is on.
  /// Each is the lifter doing something to this figure, so it ends the refusal at once.
  public mutating func noteEntry() {
    hasEntry = true
  }

  /// The keypad closed. A log from anywhere else is no longer this guard's business.
  public mutating func disarm() {
    armedAt = nil
    hasEntry = false
  }

  /// Whether "Log set" may log now. `true` for a guard that is not armed, after an entry, and once
  /// the window has passed.
  public var permitsLog: Bool {
    guard let armedAt, !hasEntry else { return true }
    return clock() - armedAt >= window
  }
}
