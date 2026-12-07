import Foundation

/// The words VoiceOver hears when a rest ends, for the ends the rest bar cannot speak itself.
///
/// The bar is drawn only while a rest is running or paused, so a control that ends the rest removes
/// the bar in the same update that changes the state, and the bar's own change observer never runs.
/// The screen that hosts it speaks instead, from what the lifter last pressed.
public enum RestSpeechCopy {
  /// The rest the lifter skipped.
  public static let skipped = "Rest skipped"
  /// A rest that minus 15 took to nothing: the lifter ended it, by arithmetic.
  public static let ended = "Rest ended"
  /// A rest that has run out. Also what pausing a rest that had already run out comes to.
  public static let over = "Rest over"

  /// A rest control as the lifter pressed it.
  public enum Control: Equatable, Sendable {
    case skip
    /// Plus or minus a length. Only a subtraction can end a rest.
    case adjust(Duration)
    case pauseResume
  }

  /// The control last pressed and when. The screen holds it until the rest's state changes.
  public struct Intent: Equatable, Sendable {
    public let control: Control
    public let at: Date

    public init(control: Control, at: Date) {
      self.control = control
      self.at = at
    }
  }

  /// How long a press stays the likely cause of a rest ending. A press whose write failed leaves the
  /// rest running and the press behind, and a rest that later ends by itself must not be reported as
  /// the lifter's skip. The write that ends a rest takes milliseconds.
  public static let intentLifetime: TimeInterval = 3

  /// What to say when a rest has just gone idle, given the control last pressed. `nil` when there is
  /// nothing to say: nothing was pressed, the press is too old, or the control cannot end a rest.
  public static func endAnnouncement(for intent: Intent?, now: Date) -> String? {
    guard let intent else { return nil }
    let age = now.timeIntervalSince(intent.at)
    guard age >= 0, age <= intentLifetime else { return nil }
    switch intent.control {
    case .skip:
      return skipped
    case .adjust(let delta):
      return delta < .zero ? ended : nil
    case .pauseResume:
      return over
    }
  }
}
