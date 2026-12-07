import Foundation
import HardsetCore
import Testing

/// What the live session's bottom stack may show, and when a half-answered finish question has to go.
///
/// The question "Finish this workout?" used to stay up after the workout under it changed, so a
/// lifter could answer a question about a workout that no longer matched it, and while it was up it
/// replaced the failed-save banner, hiding the one message that said a set had not been written.
@Suite("The finish question never outlives the workout it asked about, and never hides a failure")
struct SessionBottomStackPolicyTests {
  private typealias Policy = SessionBottomStackPolicy
  private typealias State = SessionBottomStackPolicy.State

  private let record = PersonalRecord(kind: .heaviestLoad, weightKg: 100, reps: 5)
  private let otherRecord = PersonalRecord(kind: .repsAtLoad, weightKg: 100, reps: 6)

  // MARK: - When the question goes

  @Test("A change that is none of the listed ones leaves the question up")
  func unrelatedChangeKeepsTheQuestion() {
    let base = State(loggedSetCount: 3, errorEvent: 2)
    #expect(Policy.keepsFinishQuestion(from: base, to: base))
    // A rest starting or a hint arriving is not in the state, so it cannot be a reason either.
    var closed = base
    closed.isKeypadOpen = false
    #expect(Policy.keepsFinishQuestion(from: base, to: closed))
  }

  @Test("Logging or taking back a set withdraws the question")
  func loggedCountChangeClearsIt() {
    let before = State(loggedSetCount: 3)
    #expect(!Policy.keepsFinishQuestion(from: before, to: State(loggedSetCount: 4)))
    #expect(!Policy.keepsFinishQuestion(from: before, to: State(loggedSetCount: 2)))
    // The last set taken back: the question is about nothing at all.
    #expect(!Policy.keepsFinishQuestion(from: State(loggedSetCount: 1), to: State(loggedSetCount: 0)))
  }

  @Test("Opening the keypad withdraws the question, and closing it does not bring it back or matter")
  func keypadOpeningClearsIt() {
    let closed = State(loggedSetCount: 3, isKeypadOpen: false)
    let open = State(loggedSetCount: 3, isKeypadOpen: true)
    #expect(!Policy.keepsFinishQuestion(from: closed, to: open))
    #expect(Policy.keepsFinishQuestion(from: open, to: closed))
    #expect(Policy.keepsFinishQuestion(from: open, to: open))
  }

  @Test("A failure arriving withdraws the question, including a repeat of the same message")
  func errorArrivalClearsIt() {
    let quiet = State(loggedSetCount: 3)
    let failed = State(loggedSetCount: 3, hasError: true, errorEvent: 1)
    #expect(!Policy.keepsFinishQuestion(from: quiet, to: failed))

    // The same words again: a retry that fails clears and sets the message in one update, so only
    // the event counter says a second failure happened.
    let again = State(loggedSetCount: 3, hasError: true, errorEvent: 2)
    #expect(!Policy.keepsFinishQuestion(from: failed, to: again))

    // A host that passes no counter still shows a message arriving.
    let noCounter = State(loggedSetCount: 3, hasError: true, errorEvent: 0)
    #expect(!Policy.keepsFinishQuestion(from: quiet, to: noCounter))
  }

  @Test("A failure being dismissed or already showing does not withdraw the question")
  func errorGoingAwayKeepsIt() {
    let failed = State(loggedSetCount: 3, hasError: true, errorEvent: 1)
    let dismissed = State(loggedSetCount: 3, hasError: false, errorEvent: 1)
    #expect(Policy.keepsFinishQuestion(from: failed, to: dismissed))
    #expect(Policy.keepsFinishQuestion(from: failed, to: failed))
  }

  @Test("New records withdraw the question; dismissing them or the same ones again does not")
  func recordArrivalClearsIt() {
    let quiet = State(loggedSetCount: 3)
    let earned = State(loggedSetCount: 3, records: [record])
    #expect(!Policy.keepsFinishQuestion(from: quiet, to: earned))
    #expect(!Policy.keepsFinishQuestion(from: earned, to: State(loggedSetCount: 3, records: [otherRecord])))
    #expect(Policy.keepsFinishQuestion(from: earned, to: quiet))
    #expect(Policy.keepsFinishQuestion(from: earned, to: earned))
  }

  // MARK: - What is drawn

  @Test("The failed-save banner is drawn whether or not the question is up")
  func theBannerIsNeverHiddenByTheQuestion() {
    for confirming in [true, false] {
      let shown = Policy.visibility(
        isConfirmingFinish: confirming, loggedSetCount: 3, hasError: true, hasRecords: true,
        wantsCorrectionHint: true, restIsActive: true)
      #expect(shown.showsError)
    }
    let none = Policy.visibility(
      isConfirmingFinish: true, loggedSetCount: 3, hasError: false, hasRecords: false,
      wantsCorrectionHint: false, restIsActive: false)
    #expect(!none.showsError)
  }

  @Test("While the question is up it stands in for the records, the hint and the rest bar")
  func theQuestionReplacesTheOtherTransients() {
    let asking = Policy.visibility(
      isConfirmingFinish: true, loggedSetCount: 3, hasError: false, hasRecords: true,
      wantsCorrectionHint: true, restIsActive: true)
    #expect(asking.showsFinishQuestion)
    #expect(!asking.showsRecords)
    #expect(!asking.showsCorrectionHint)
    #expect(!asking.showsRestBar)

    let training = Policy.visibility(
      isConfirmingFinish: false, loggedSetCount: 3, hasError: false, hasRecords: true,
      wantsCorrectionHint: true, restIsActive: true)
    #expect(!training.showsFinishQuestion)
    #expect(training.showsRecords)
    #expect(training.showsCorrectionHint)
    #expect(training.showsRestBar)
  }

  @Test("A question left over from a workout that now has no sets is not drawn, and hides nothing")
  func staleQuestionWithNoSetsHidesNothing() {
    let stale = Policy.visibility(
      isConfirmingFinish: true, loggedSetCount: 0, hasError: true, hasRecords: false,
      wantsCorrectionHint: false, restIsActive: true)
    #expect(!stale.showsFinishQuestion)
    #expect(stale.showsError)
    #expect(stale.showsRestBar)
  }

  @Test("Things that are not asked for are not drawn")
  func absentThingsStayAbsent() {
    let nothing = Policy.visibility(
      isConfirmingFinish: false, loggedSetCount: 3, hasError: false, hasRecords: false,
      wantsCorrectionHint: false, restIsActive: false)
    #expect(!nothing.showsError)
    #expect(!nothing.showsRecords)
    #expect(!nothing.showsCorrectionHint)
    #expect(!nothing.showsRestBar)
    #expect(!nothing.showsFinishQuestion)
  }
}

/// The rest bar leaves the screen in the same update that ends the rest, so it cannot speak that end:
/// its own change observer never runs. The screen that unmounts it speaks instead, from what the
/// lifter last pressed. These are the words, and when they are owed.
@Suite("Ending a rest with a control is spoken by the screen, in the lifter's own terms, and only then")
struct RestSpeechCopyTests {
  private let pressed = Date(timeIntervalSince1970: 8_000_000)

  private func intent(_ control: RestSpeechCopy.Control) -> RestSpeechCopy.Intent {
    RestSpeechCopy.Intent(control: control, at: pressed)
  }

  @Test("Skip says the rest was skipped")
  func skipIsSpoken() {
    #expect(
      RestSpeechCopy.endAnnouncement(for: intent(.skip), now: pressed.addingTimeInterval(0.2))
        == "Rest skipped")
  }

  @Test("Minus 15 that takes a rest to nothing says the rest ended, and plus 15 cannot end one")
  func adjustingToZeroIsSpoken() {
    let soon = pressed.addingTimeInterval(0.2)
    #expect(
      RestSpeechCopy.endAnnouncement(for: intent(.adjust(.seconds(-15))), now: soon) == "Rest ended")
    #expect(RestSpeechCopy.endAnnouncement(for: intent(.adjust(.seconds(15))), now: soon) == nil)
  }

  @Test("Pausing or resuming a rest that had already run out says it is over")
  func pauseOfAnExpiredRestIsSpoken() {
    #expect(
      RestSpeechCopy.endAnnouncement(for: intent(.pauseResume), now: pressed.addingTimeInterval(0.2))
        == "Rest over")
  }

  @Test("With nothing pressed there is nothing to say: a rest that ran out on its own is not a skip")
  func noIntentIsSilent() {
    #expect(RestSpeechCopy.endAnnouncement(for: nil, now: pressed) == nil)
  }

  /// A press whose write failed leaves the rest running and the intent behind; a later, unrelated end
  /// must not be reported as the lifter's skip.
  @Test("A press that is no longer recent is not what ended the rest")
  func staleIntentIsSilent() {
    let late = pressed.addingTimeInterval(RestSpeechCopy.intentLifetime + 0.1)
    #expect(RestSpeechCopy.endAnnouncement(for: intent(.skip), now: late) == nil)
    let justInside = pressed.addingTimeInterval(RestSpeechCopy.intentLifetime)
    #expect(RestSpeechCopy.endAnnouncement(for: intent(.skip), now: justInside) == "Rest skipped")
  }

  @Test("A clock that moved back since the press does not make a skip read as recent")
  func clockStepBackIsSilent() {
    #expect(
      RestSpeechCopy.endAnnouncement(for: intent(.skip), now: pressed.addingTimeInterval(-5)) == nil)
  }

  @Test("The words other screens already use are the same ones")
  func sharedWords() {
    #expect(RestSpeechCopy.over == "Rest over")
    #expect(RestSpeechCopy.skipped == "Rest skipped")
  }
}
