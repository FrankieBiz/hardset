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

/// The figure of a set the keypad is typing into.
public enum KeypadFigure: Hashable, Sendable {
  case weight
  case reps
}

/// Digits typed into the keypad and not yet written to the set's draft, and what the screen does with
/// them.
///
/// At ordinary sizes the digits stay in the keypad's own state until the lifter leaves the figure, so
/// a key does not rebuild the screen. The row beside the pad still has to be shown what was typed:
/// its minus and plus step the draft they are given, so a stale draft made a step replace the digits,
/// and a blank weight stayed dimmed however much had been typed. `shown` is the draft with the digits
/// applied, for the one row the keypad is on.
public enum KeypadTypedDraft {
  /// The draft with the digits typed into `figure` applied. An empty buffer clears the figure; there is
  /// no zero in between, so a row nobody typed into cannot become loggable.
  public static func applying(
    _ buffer: NumericEntryBuffer, to draft: SetEntryDraft, figure: KeypadFigure, unit: WeightUnit
  ) -> SetEntryDraft {
    var updated = draft
    switch figure {
    case .weight:
      updated.weightKg = buffer.value.map(unit.toKilograms)
    case .reps:
      updated.reps = buffer.value.flatMap { Int(exactly: $0) }
    }
    return updated
  }

  /// Whether the buffer already says what the draft holds. A prefill nobody touched always agrees; a
  /// disagreement means digits were typed, or the draft was changed by something else. The weight is
  /// compared to the hundredth of the unit the lifter reads, which is all the buffer can hold.
  public static func agrees(
    _ buffer: NumericEntryBuffer, with draft: SetEntryDraft, figure: KeypadFigure, unit: WeightUnit
  ) -> Bool {
    switch figure {
    case .weight:
      let typed = buffer.value.map(unit.toKilograms)
      if let saved = draft.weightKg, let typed {
        return abs(saved - typed) <= unit.toKilograms(0.005) + 1e-10
      }
      return draft.weightKg == typed
    case .reps:
      return buffer.value.flatMap { Int(exactly: $0) } == draft.reps
    }
  }

  /// What a row beside the keypad is shown: the draft itself when the buffer agrees with it, so an
  /// untouched canonical load is never replaced by its rounded pounds reading, and the draft with the
  /// typed digits applied when it does not.
  public static func shown(
    _ draft: SetEntryDraft, typing buffer: NumericEntryBuffer, figure: KeypadFigure, unit: WeightUnit
  ) -> SetEntryDraft {
    agrees(buffer, with: draft, figure: figure, unit: unit)
      ? draft : applying(buffer, to: draft, figure: figure, unit: unit)
  }

  /// The figure a draft holds, as a number, for telling whether something changed it.
  public static func figure(of draft: SetEntryDraft, figure: KeypadFigure) -> Double? {
    switch figure {
    case .weight: draft.weightKg
    case .reps: draft.reps.map(Double.init)
    }
  }
}
