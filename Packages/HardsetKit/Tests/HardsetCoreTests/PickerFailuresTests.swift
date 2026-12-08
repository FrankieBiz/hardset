import Testing

@testable import HardsetCore

/// A picker sheet in the live session can hold two failures at once: its own (a list that could not
/// be read, a machine that could not be removed) and the coordinator's, on a choice the lifter made.
/// The session already speaks the second to VoiceOver, so the sheet speaks only the first. These
/// tests pin that routing, because the case that went wrong was both failing in one tap: adding a
/// machine whose list then could not be re-read and whose selection was then refused.
@Suite("A picker sheet speaks its own failures and shows the session's without repeating them")
struct PickerFailuresTests {
  private let unreadable = "This gym’s machines could not be read. You can still log without one."
  private let refused = "That machine could not be found, so nothing was changed."
  private let removal = "That machine could not be removed. Try again."

  // MARK: - The compound failure

  @Test("A list that cannot be re-read and a choice that is refused are two failures, each spoken once")
  func listThenChoice() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.choiceFailed(refused, sessionSpeaksIt: true)

    // The sheet speaks the read failure, with the read failure's words, once. The refusal is the
    // session's to speak, and it must not reach the sheet's speech in place of the first.
    #expect(failures.spoken == unreadable)
    #expect(failures.spokenCount == 1)
    // Neither is hidden: the banner has both, the refusal first.
    #expect(failures.banner == "\(refused) \(unreadable)")
  }

  @Test("The same two failures in the other order change nothing the sheet says")
  func choiceThenList() {
    var failures = PickerFailures()
    failures.choiceFailed(refused, sessionSpeaksIt: true)
    failures.ownFailed(unreadable)

    #expect(failures.spoken == unreadable)
    #expect(failures.spokenCount == 1)
    #expect(failures.banner == "\(refused) \(unreadable)")
  }

  @Test("A refused choice never replaces the words of a failure the sheet has already counted")
  func choiceDoesNotOverwriteSpeech() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    let before = failures.spokenCount
    failures.choiceFailed(refused, sessionSpeaksIt: true)

    #expect(failures.spokenCount == before)
    #expect(failures.spoken == unreadable)
  }

  // MARK: - The session's failure alone

  @Test("A failure the session speaks is shown by the sheet and not spoken by it")
  func sessionSpokenChoiceIsSilentInTheSheet() {
    var failures = PickerFailures()
    failures.choiceFailed(refused, sessionSpeaksIt: true)

    #expect(failures.banner == refused)
    #expect(failures.spoken == nil)
    #expect(failures.spokenCount == 0)
  }

  @Test("A failure the session left silent is spoken by the sheet, so nobody is left saying nothing")
  func silentSessionFallsBackToTheSheet() {
    var failures = PickerFailures()
    failures.choiceFailed(refused, sessionSpeaksIt: false)

    #expect(failures.spoken == refused)
    #expect(failures.spokenCount == 1)
  }

  @Test("Choosing again and failing again with the same words is the session's to repeat")
  func repeatedChoiceStaysSilentInTheSheet() {
    var failures = PickerFailures()
    failures.choiceFailed(refused, sessionSpeaksIt: true)
    failures.choiceFailed(refused, sessionSpeaksIt: true)

    #expect(failures.spokenCount == 0)
    #expect(failures.banner == refused)
  }

  // MARK: - The sheet's own failures

  @Test("A read that fails the same way again is not news while its banner stands")
  func repeatedReadFailureIsSpokenOnce() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.ownFailed(unreadable)
    failures.ownFailed(unreadable)

    #expect(failures.spokenCount == 1)
  }

  @Test("A read that fails with new words is spoken again")
  func newReadFailureIsSpoken() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.ownFailed("Your gyms could not be read. Close this and try again.")

    #expect(failures.spokenCount == 2)
    #expect(failures.spoken == "Your gyms could not be read. Close this and try again.")
  }

  @Test("A retry the lifter made that fails with the same words is spoken again")
  func retriedActionIsSpokenAgain() {
    var failures = PickerFailures()
    failures.ownFailed(removal, speakingAgain: true)
    failures.ownFailed(removal, speakingAgain: true)

    #expect(failures.spokenCount == 2)
    #expect(failures.spoken == removal)
  }

  @Test("A re-read the lifter's own tap caused is spoken again; one the screen made on its own is not")
  func tappedRereadIsSpokenAgainAndPassiveIsNot() {
    var failures = PickerFailures()
    // The sheet opens and reads: a failure, spoken once.
    failures.ownFailed(unreadable)
    // The search, or the picker appearing, reads again and fails the same way: not news.
    failures.ownFailed(unreadable)
    #expect(failures.spokenCount == 1)

    // The lifter taps "Add a machine" or "Add a gym", and the re-read after it fails with the words
    // already on screen. They asked again, so they are told again.
    failures.ownFailed(unreadable, speakingAgain: true)
    #expect(failures.spokenCount == 2)
    failures.ownFailed(unreadable, speakingAgain: true)
    #expect(failures.spokenCount == 3)

    // And the screen's own reads afterwards are quiet again.
    failures.ownFailed(unreadable)
    #expect(failures.spokenCount == 3)
  }

  @Test("A read that failed, then succeeded, then failed again is spoken each time")
  func recoveredThenFailedAgain() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.readSucceeded()
    failures.ownFailed(unreadable)

    #expect(failures.spokenCount == 2)
  }

  // MARK: - Clearing

  @Test("A successful read starts the sheet over, as it always did")
  func readSuccessClearsBothFailures() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.choiceFailed(refused, sessionSpeaksIt: true)
    failures.readSucceeded()

    #expect(failures.banner == nil)
  }

  @Test("A read that recovers takes back what the sheet had waiting to say, and keeps counting")
  func readSuccessWithdrawsWhatWasWaiting() {
    var failures = PickerFailures()
    // The picker opened on a failed read, so the sheet has it waiting to be spoken as it appears,
    // a moment after the screen's own announcement. The read then succeeds inside that moment.
    failures.ownFailed(unreadable)
    #expect(failures.spoken == unreadable)
    let counted = failures.spokenCount

    failures.readSucceeded()

    // Nothing is left to speak, so the pending announcement of the old failure has nothing to say.
    #expect(failures.banner == nil)
    #expect(failures.spoken == nil)
    // The count is not rewound: a failure that comes back with the same words is still a new one.
    #expect(failures.spokenCount == counted)
    failures.ownFailed(unreadable)
    #expect(failures.spokenCount == counted + 1)
    #expect(failures.spoken == unreadable)
  }

  @Test("A choice that succeeds clears the refusal and keeps the list's own failure")
  func choiceSuccessKeepsTheListFailure() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.choiceFailed(refused, sessionSpeaksIt: true)
    failures.choiceSucceeded()

    #expect(failures.banner == unreadable)
  }

  @Test("Closing the sheet clears what it showed, and a later failure is still a new one")
  func resetKeepsTheCountMoving() {
    var failures = PickerFailures()
    failures.ownFailed(unreadable)
    failures.reset()

    #expect(failures.banner == nil)
    #expect(failures.spoken == nil)

    failures.ownFailed(unreadable)
    #expect(failures.spokenCount == 2)
  }

  // MARK: - The banner

  @Test("One set of words is shown once, however it arrived")
  func identicalWordsAreNotRepeated() {
    var failures = PickerFailures()
    failures.ownFailed(refused)
    failures.choiceFailed(refused, sessionSpeaksIt: true)

    #expect(failures.banner == refused)
  }

  @Test("With nothing wrong there is nothing to show or say")
  func quietByDefault() {
    let failures = PickerFailures()

    #expect(failures.banner == nil)
    #expect(failures.spoken == nil)
    #expect(failures.spokenCount == 0)
  }
}
