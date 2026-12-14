import Foundation

/// Reps in reserve, as the lifter reports them: a whole number from none to four or more.
///
/// This is a report of effort, not a measurement, so it is kept as the four whole values a lifter
/// can honestly tell apart. `4` means "four or more": no set that reaches it is treated as a
/// different report from one that stopped further away, and nothing is inferred about how many
/// reps were actually left.
///
/// The value is recorded in the existing `loggedSets.rpe` column and displayed beside the set. It
/// is deliberately display-only: no estimate, suggestion or record reads it, so a mistyped RIR
/// cannot silently change a load the lifter was told to attempt.
public struct RIR: Hashable, Sendable {
  /// The whole values the field offers, ascending. The last is the open-ended "4+".
  public static let values = 0...4

  /// `0...4`, where `4` means four or more.
  public let value: Int

  /// The value as the field offers it, `0...4`, or `nil` outside that range.
  public init?(value: Int) {
    guard Self.values.contains(value) else { return nil }
    self.value = value
  }

  /// The value read back from storage, or `nil` when the stored number is not an RIR.
  ///
  /// The `rpe` column is a `Double`, and imported history may carry values this feature did not
  /// write. Only a finite whole number in `0...4` is read as RIR; a fractional or out-of-range
  /// value is left alone rather than rounded into a claim. Four is the open-ended report, so
  /// `4` and `4.0` both read as "4+".
  public init?(storedValue: Double?) {
    guard let storedValue, storedValue.isFinite,
      storedValue == storedValue.rounded(),
      let value = Int(exactly: storedValue)
    else { return nil }
    self.init(value: value)
  }

  /// Who reports this value, in the words the menu and the row use.
  public static let zero = RIR(value: 0)!
  public static let one = RIR(value: 1)!
  public static let two = RIR(value: 2)!
  public static let three = RIR(value: 3)!
  public static let fourOrMore = RIR(value: 4)!

  /// The value to write into `loggedSets.rpe`. Four is stored as `4`, the open-ended report.
  public var storedValue: Double { Double(value) }

  /// The compact mark drawn beside a set: `RIR 2`, or `RIR 4+` for the open-ended value.
  public var label: String {
    value == 4 ? "RIR 4+" : "RIR \(value)"
  }

  /// The option as the field lists it: `0`, `1`, `2`, `3`, `4+`.
  public var optionLabel: String {
    value == 4 ? "4+" : String(value)
  }

  /// The value in words, for VoiceOver and the menu's help.
  public var spokenLabel: String {
    value == 4 ? "4 or more reps in reserve" : "\(value) reps in reserve"
  }
}
