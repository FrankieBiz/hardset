import Foundation

/// What the live session's bottom stack may show, and when a half-answered finish question has to
/// be withdrawn.
///
/// The question "Finish this workout?" is about the workout as it was when it was asked. It used to
/// stay up after a set was logged or taken back, after the keypad opened, and after a failure or a
/// record arrived, and while it was up it replaced the failed-save banner. A lifter could then answer
/// a question about a workout that no longer matched it, or finish without ever seeing that the
/// last set had not been written.
public enum SessionBottomStackPolicy {
  /// The parts of the screen's state that can change what the finish question means. A change from
  /// one to another is what `keepsFinishQuestion` judges.
  public struct State: Equatable, Sendable {
    /// Every saved set, warm-ups included.
    public var loggedSetCount: Int
    public var isKeypadOpen: Bool
    /// A failure is on screen.
    public var hasError: Bool
    /// Changes on every failed command, including a retry that fails with the same words, which the
    /// message alone cannot say.
    public var errorEvent: Int
    /// The records of the set just logged, as the notice shows them.
    public var records: [PersonalRecord]

    public init(
      loggedSetCount: Int = 0, isKeypadOpen: Bool = false, hasError: Bool = false,
      errorEvent: Int = 0, records: [PersonalRecord] = []
    ) {
      self.loggedSetCount = loggedSetCount
      self.isKeypadOpen = isKeypadOpen
      self.hasError = hasError
      self.errorEvent = errorEvent
      self.records = records
    }
  }

  /// Whether an open finish question survives the screen moving from `old` to `new`. It does not when
  /// a set was logged or taken back, when the keypad opened, when a failure arrived (a new one, or the
  /// same words again), or when new records arrived. A failure or a record being dismissed, and the
  /// keypad closing, change nothing the question was about.
  public static func keepsFinishQuestion(from old: State, to new: State) -> Bool {
    if new.loggedSetCount != old.loggedSetCount { return false }
    if new.isKeypadOpen && !old.isKeypadOpen { return false }
    if new.errorEvent != old.errorEvent || (new.hasError && !old.hasError) { return false }
    if !new.records.isEmpty && new.records != old.records { return false }
    return true
  }

  /// Which of the stack's transient pieces are drawn.
  public struct Visibility: Equatable, Sendable {
    public let showsFinishQuestion: Bool
    public let showsError: Bool
    public let showsRecords: Bool
    public let showsCorrectionHint: Bool
    public let showsRestBar: Bool
  }

  /// The finish question stands in for the records, the hint and the rest bar: it is the one thing to
  /// answer now, and they return when the lifter keeps training. It never stands in for a failure,
  /// which is drawn whenever there is one. A question left over from a workout that now has no sets
  /// is not a question, and hides nothing.
  public static func visibility(
    isConfirmingFinish: Bool, loggedSetCount: Int, hasError: Bool, hasRecords: Bool,
    wantsCorrectionHint: Bool, restIsActive: Bool
  ) -> Visibility {
    let asking = isConfirmingFinish && loggedSetCount > 0
    return Visibility(
      showsFinishQuestion: asking,
      showsError: hasError,
      showsRecords: !asking && hasRecords,
      showsCorrectionHint: !asking && wantsCorrectionHint,
      showsRestBar: !asking && restIsActive)
  }
}
