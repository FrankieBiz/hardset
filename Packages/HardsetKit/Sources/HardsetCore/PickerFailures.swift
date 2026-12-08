import Foundation

/// What one picker sheet in the live session shows, and what it says aloud, about its failures.
///
/// A sheet can hold two kinds of failure at once, and they have different speakers:
/// - **Its own**: a list that could not be read or re-read, a machine that could not be removed. No
///   one else knows about these, so the sheet speaks them to VoiceOver itself.
/// - **A choice's**: the coordinator refused what the lifter picked, a movement not added, a machine
///   not changed, a gym not set. The session records that failure and `SessionView` already speaks it
///   on every failed command, so the sheet shows the words and does not say them a second time.
///
/// They used to share one string and one counter. Adding a machine reads the list again and then
/// selects the new machine, so a list that failed to re-read followed by a selection that was
/// refused wrote the refusal over the read failure's words while the sheet's counter still said "one
/// to speak": the sheet spoke the refusal that the session was already speaking, and the read failure
/// was never shown or said. Keeping the two apart makes each failure one announcement and one
/// sentence on screen, whatever order they arrive in, and whatever the render in between.
///
/// A pure value so the routing is tested on any host; the screen holds one per picker and passes
/// `banner`, `spokenCount` and `spoken` to it.
public nonisolated struct PickerFailures: Equatable, Sendable {
  /// A failure of the sheet's own, in the lifter's words.
  public private(set) var ownFailure: String?
  /// A failure the coordinator recorded on a choice, in the lifter's words.
  public private(set) var choiceFailure: String?
  /// Counts the failures the sheet is to speak. It only goes up, including across `reset()`, so a
  /// failure that repeats the previous words is still a change the screen can see.
  public private(set) var spokenCount = 0
  /// The words of the last failure the sheet was told to speak. Never the session's own.
  public private(set) var spoken: String?

  public init() {}

  /// Everything that is wrong, for the banner: the refused choice first, being what the lifter just
  /// did, then the sheet's own. Nothing is dropped, and identical words are not shown twice.
  public var banner: String? {
    switch (choiceFailure, ownFailure) {
    case let (choice?, own?): choice == own ? choice : "\(choice) \(own)"
    case let (choice?, nil): choice
    case let (nil, own?): own
    case (nil, nil): nil
    }
  }

  /// The sheet's own failure: a list read, a re-read or a removal that did not work.
  ///
  /// - Parameter speakingAgain: Whether to speak it even though the words are the ones already
  ///   showing. A read that fails again as the lifter keeps typing is not news and passes `false`; a
  ///   removal the lifter tapped again is, and passes `true`, because they asked a second time.
  public mutating func ownFailed(_ message: String, speakingAgain: Bool = false) {
    let isNew = ownFailure != message
    ownFailure = message
    if isNew || speakingAgain { speak(message) }
  }

  /// A choice the coordinator refused.
  ///
  /// - Parameter sessionSpeaksIt: Whether the session announces this failure. It does for every
  ///   failure the coordinator records, so the sheet shows the words and stays silent. When it does
  ///   not, the sheet speaks them, so a failure is never said by no one.
  public mutating func choiceFailed(_ message: String, sessionSpeaksIt: Bool) {
    choiceFailure = message
    if !sessionSpeaksIt { speak(message) }
  }

  /// A read that worked starts the sheet over: whatever it was showing is no longer the case, and
  /// whatever the sheet had waiting to say about it is withdrawn. A picker that opens on a failure
  /// speaks it a moment after it appears, so a read that recovers inside that moment must leave
  /// nothing to speak. `spokenCount` is not rewound, so the same failure coming back is still new.
  public mutating func readSucceeded() {
    ownFailure = nil
    choiceFailure = nil
    spoken = nil
  }

  /// A choice that went through. The sheet's own failure is still true and stays.
  public mutating func choiceSucceeded() {
    choiceFailure = nil
  }

  /// The sheet closed. The count is kept, so the next failure is a new one.
  public mutating func reset() {
    ownFailure = nil
    choiceFailure = nil
    spoken = nil
  }

  private mutating func speak(_ message: String) {
    spokenCount &+= 1
    spoken = message
  }
}
