import HardsetCore
import Testing

/// A clock the test moves, so the window a late report is recognised in never has to be waited for.
private final class StepClock: @unchecked Sendable {
  var now = ContinuousClock.now
  func advance(_ duration: Duration) { now = now.advanced(by: duration) }
}

/// What happens to a thing asked for while the keypad sheet is still on its way out.
///
/// One slot used to hold it with no idea which presentation it belonged to: a request made after the
/// keypad's state had cleared but before the sheet finished leaving ran at once and was refused by the
/// system, a manual Done left no trace that a dismissal was coming, a late report from an old sheet
/// ran what had been asked of the newer one while it was still up, a tap on a figure left the old
/// request waiting to fire later, and a dismissal that never reported back (the sheet swapping to a
/// full-screen cover as the text size changed) left it for ever. Every presentation has a number, and
/// a request waits for the dismissal of the presentation it was made on.
@Suite("A request made while the keypad is leaving waits for its own presentation, and runs once")
struct PendingAfterDismissTests {
  private typealias Pending = PendingAfterDismiss<String>

  /// A pending state with its first presentation open, as the screen has after the keypad opens.
  private func opened() -> Pending {
    var pending = Pending()
    pending.presentationBegan()
    return pending
  }

  // MARK: - Running at once

  @Test("With no keypad up and nothing leaving, a request runs at once and nothing is held")
  func runsAtOnce() {
    var pending = Pending()
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
    #expect(!pending.hasPending)
    #expect(pending.finishDismissal() == nil)
  }

  @Test("Once the keypad has left, the next request runs at once again")
  func afterDismissalRunsAtOnce() {
    var pending = opened()
    #expect(pending.request("gym", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.finishDismissal() == "gym")
    #expect(!pending.isDismissing)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
    #expect(!pending.hasPending)
  }

  // MARK: - Waiting

  @Test("With the keypad up, the request waits for it to be dismissed and then runs exactly once")
  func waitsForTheDismissal() {
    var pending = opened()
    #expect(pending.request("gym", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.hasPending)
    #expect(pending.isDismissing)

    #expect(pending.finishDismissal() == "gym")
    #expect(!pending.hasPending)
    // The system can report the dismissal again; nothing runs twice.
    #expect(pending.finishDismissal() == nil)
  }

  @Test("A request made while the keypad is leaving waits instead of running into the sheet")
  func waitsWhileLeaving() {
    var pending = opened()
    #expect(pending.request("add movement", keypadIsPresented: true) == .beginDismissal)
    // The keypad's own state has cleared, but the sheet has not finished leaving.
    #expect(pending.request("finish", keypadIsPresented: false) == .waitForDismissal)
    #expect(pending.finishDismissal() == "finish")
  }

  @Test("Several requests for one dismissal run only the latest, so the screen's sheet state is set once")
  func latestRequestWins() {
    var pending = opened()
    _ = pending.request("add movement", keypadIsPresented: true)
    _ = pending.request("finish", keypadIsPresented: false)
    _ = pending.request("discard", keypadIsPresented: false)

    #expect(pending.finishDismissal() == "discard")
    #expect(pending.finishDismissal() == nil)
    #expect(!pending.hasPending)
  }

  @Test("Two requests before the keypad's own state has cleared also leave only the latest")
  func latestRequestWinsBeforeTheStateClears() {
    var pending = opened()
    #expect(pending.request("first", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.request("second", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.finishDismissal() == "second")
  }

  // MARK: - A manual Done

  @Test("A dismissal the lifter started with Done is in flight, so the next request waits for it")
  func manualDismissalIsInFlight() {
    var pending = opened()
    pending.dismissalBegan()
    #expect(pending.isDismissing)
    #expect(!pending.hasPending)

    // The keypad's state is already nil, but the sheet is still leaving.
    #expect(pending.request("add movement", keypadIsPresented: false) == .waitForDismissal)
    #expect(pending.finishDismissal() == "add movement")
    #expect(!pending.isDismissing)
  }

  @Test("A dismissal with nothing waiting is reported and clears, and the next request runs at once")
  func manualDismissalWithNothingWaitingClears() {
    var pending = opened()
    pending.dismissalBegan()
    #expect(pending.finishDismissal() == nil)
    #expect(!pending.isDismissing)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("A dismissal begins once per presentation, and not at all with no presentation open")
  func dismissalBeganIsOncePerPresentation() {
    var pending = Pending()
    pending.dismissalBegan()
    #expect(!pending.isDismissing)

    pending.presentationBegan()
    pending.dismissalBegan()
    pending.dismissalBegan()
    #expect(pending.finishDismissal() == nil)
    // Only one dismissal was owed.
    #expect(!pending.isDismissing)
  }

  // MARK: - Presentations

  @Test("Each presentation has a number, one more than the last")
  func presentationsAreNumbered() {
    var pending = Pending()
    #expect(pending.presentationBegan() == 1)
    pending.dismissalBegan()
    #expect(pending.presentationBegan() == 2)
    #expect(pending.presentation == 2)
  }

  /// The late report from the sheet the lifter closed with Done, arriving after the keypad has opened
  /// again and a request has been made on the newer one.
  @Test("An old sheet's report cannot run what was asked of the newer presentation")
  func oldReportDoesNotDrainANewerRequest() {
    var pending = opened()
    pending.dismissalBegan()
    pending.presentationBegan()
    #expect(pending.request("add movement", keypadIsPresented: true) == .beginDismissal)

    // The first sheet reports it has gone: the second is still up.
    #expect(pending.finishDismissal() == nil)
    #expect(pending.hasPending)
    #expect(pending.isDismissing)

    // The second reports: now it runs, once.
    #expect(pending.finishDismissal() == "add movement")
    #expect(!pending.hasPending)
    #expect(!pending.isDismissing)
  }

  @Test("A report for a numbered presentation drains requests made on it and on older ones, no newer")
  func reportByNumber() {
    var pending = opened()
    pending.dismissalBegan()
    pending.presentationBegan()
    _ = pending.request("on the second", keypadIsPresented: true)

    #expect(pending.finishDismissal(id: 1) == nil)
    #expect(pending.hasPending)
    #expect(pending.finishDismissal(id: 2) == "on the second")
    #expect(!pending.isDismissing)
  }

  @Test("A report for a newer presentation also finishes the older dismissals that never reported")
  func newerReportFinishesOlderOnes() {
    var pending = opened()
    pending.dismissalBegan()
    pending.presentationBegan()
    _ = pending.request("run me", keypadIsPresented: true)

    #expect(pending.finishDismissal(id: 2) == "run me")
    #expect(!pending.isDismissing)
    #expect(pending.finishDismissal() == nil)
  }

  @Test("A request made with the old sheet still leaving and the new one down waits for the new one")
  func requestWaitsForTheNewestLeaving() {
    var pending = opened()
    pending.dismissalBegan()
    pending.presentationBegan()
    pending.dismissalBegan()
    #expect(pending.request("settings", keypadIsPresented: false) == .waitForDismissal)

    #expect(pending.finishDismissal() == nil)
    #expect(pending.finishDismissal() == "settings")
  }

  // MARK: - Changing your mind

  @Test("Opening the keypad on a figure again drops what was waiting, so it cannot fire late")
  func discardClearsStaleActions() {
    var pending = opened()
    _ = pending.request("gym", keypadIsPresented: true)

    pending.discard()

    #expect(!pending.hasPending)
    #expect(pending.finishDismissal() == nil)
  }

  @Test("Dropping what waited does not forget a dismissal that is still coming")
  func discardKeepsTheDismissalInFlight() {
    var pending = opened()
    pending.dismissalBegan()
    pending.presentationBegan()
    _ = pending.request("gym", keypadIsPresented: true)

    pending.discard()

    #expect(!pending.hasPending)
    #expect(pending.isDismissing)
    // The new sheet comes down again and is waited for, with the old one's report still owed.
    #expect(pending.request("settings", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.finishDismissal() == nil)
    #expect(pending.finishDismissal() == "settings")
  }

  // MARK: - The bounded fallback

  @Test("A dismissal that never reports back is flushed by the fallback, once")
  func fallbackFlushesAStalledDismissal() throws {
    var pending = opened()
    _ = pending.request("add movement", keypadIsPresented: true)
    let id = try #require(pending.latestLeaving)

    #expect(pending.flushStalled(through: id, keypadIsPresented: false) == "add movement")
    #expect(!pending.hasPending)
    #expect(!pending.isDismissing)
    // The dismissal reports in late: there is nothing left to run.
    #expect(pending.finishDismissal() == nil)
    #expect(pending.flushStalled(through: id, keypadIsPresented: false) == nil)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("A manual dismissal that never reports back stops holding later requests once the fallback runs")
  func fallbackClearsAnInFlightDismissalWithNothingWaiting() throws {
    var pending = opened()
    pending.dismissalBegan()
    let id = try #require(pending.latestLeaving)
    #expect(pending.request("held", keypadIsPresented: false) == .waitForDismissal)
    pending.discard()

    #expect(pending.flushStalled(through: id, keypadIsPresented: false) == nil)
    #expect(!pending.isDismissing)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("The fallback does nothing for the presentation that is up, and keeps what is waiting")
  func fallbackWaitsForAPresentedKeypad() throws {
    var pending = opened()
    _ = pending.request("gym", keypadIsPresented: true)
    let id = try #require(pending.latestLeaving)

    #expect(pending.flushStalled(through: id, keypadIsPresented: true) == nil)
    #expect(pending.hasPending)
    #expect(pending.finishDismissal() == "gym")
  }

  @Test("The fallback still clears an old presentation's dismissal while a newer keypad is up")
  func fallbackClearsAnOldDismissalUnderANewKeypad() throws {
    var pending = opened()
    pending.dismissalBegan()
    let old = try #require(pending.latestLeaving)
    pending.presentationBegan()

    #expect(pending.flushStalled(through: old, keypadIsPresented: true) == nil)
    #expect(!pending.isDismissing)
  }

  @Test("The fallback does not run a request made on a newer presentation than the one it waited for")
  func fallbackKeepsANewerRequest() throws {
    var pending = opened()
    pending.dismissalBegan()
    let old = try #require(pending.latestLeaving)
    pending.presentationBegan()
    _ = pending.request("on the newer", keypadIsPresented: true)

    #expect(pending.flushStalled(through: old, keypadIsPresented: false) == nil)
    #expect(pending.hasPending)
    // The first report is the retired presentation's own, arriving late; the newer one's runs it.
    #expect(pending.finishDismissal() == nil)
    #expect(pending.finishDismissal() == "on the newer")
  }

  // MARK: - A report that arrives after the fallback has retired its presentation

  private func pendingWithClock() -> (Pending, StepClock) {
    let clock = StepClock()
    return (Pending(clock: { clock.now }), clock)
  }

  /// The system reports a dismissal without saying which sheet it was. When the fallback has retired
  /// presentation 1 before its report came, that report can still arrive, and by then presentation 2
  /// may be leaving with a request waiting on it. Taken for 2's, it ran the request while 2's sheet was
  /// still on screen and left 2's own report with nothing to run.
  @Test("A late report from a presentation the fallback retired cannot run a newer one's request")
  func lateReportFromARetiredPresentationIsIgnored() throws {
    var (pending, _) = pendingWithClock()
    pending.presentationBegan()  // 1
    pending.dismissalBegan()
    let first = try #require(pending.latestLeaving)
    // 1's report never came in time: the fallback finishes it.
    #expect(pending.flushStalled(through: first, keypadIsPresented: false) == nil)
    #expect(!pending.isDismissing)

    pending.presentationBegan()  // 2
    pending.dismissalBegan()
    #expect(pending.request("open Gym", keypadIsPresented: false) == .waitForDismissal)

    // 1's report finally arrives. It is 1's, and 2's sheet is still leaving.
    #expect(pending.finishDismissal() == nil)
    #expect(pending.hasPending)
    #expect(pending.isDismissing)

    // 2's own report runs the request, once.
    #expect(pending.finishDismissal() == "open Gym")
    #expect(!pending.hasPending)
    #expect(!pending.isDismissing)
    #expect(pending.finishDismissal() == nil)
  }

  @Test("A late report is ignored once each: two retired presentations owe two reports")
  func eachRetiredPresentationOwesOneLateReport() throws {
    var (pending, _) = pendingWithClock()
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.flushStalled(through: try #require(pending.latestLeaving), keypadIsPresented: false)
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.flushStalled(through: try #require(pending.latestLeaving), keypadIsPresented: false)

    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.request("settings", keypadIsPresented: false)

    #expect(pending.finishDismissal() == nil)
    #expect(pending.finishDismissal() == nil)
    #expect(pending.hasPending)
    #expect(pending.finishDismissal() == "settings")
  }

  /// The system may also never report at all, as when the sheet swaps for a full-screen cover. A report
  /// owed by a retired presentation is only waited for a bounded time, or every later report would be
  /// taken for it.
  @Test("A late report that never comes stops being expected, so a later real report runs its request")
  func expectedLateReportExpires() throws {
    var (pending, clock) = pendingWithClock()
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.flushStalled(through: try #require(pending.latestLeaving), keypadIsPresented: false)

    clock.advance(PendingAfterDismissTiming.lateReportWindow + .milliseconds(1))
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.request("open Gym", keypadIsPresented: false)

    #expect(pending.finishDismissal() == "open Gym")
  }

  @Test("A report inside the window is still taken for the retired presentation")
  func lateReportInsideTheWindowIsIgnored() throws {
    var (pending, clock) = pendingWithClock()
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.flushStalled(through: try #require(pending.latestLeaving), keypadIsPresented: false)

    clock.advance(PendingAfterDismissTiming.lateReportWindow)
    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.request("open Gym", keypadIsPresented: false)

    #expect(pending.finishDismissal() == nil)
    #expect(pending.finishDismissal() == "open Gym")
  }

  @Test("A numbered report for the retired presentation settles what it owed")
  func numberedReportSettlesALateReport() throws {
    var (pending, _) = pendingWithClock()
    pending.presentationBegan()
    pending.dismissalBegan()
    let first = try #require(pending.latestLeaving)
    _ = pending.flushStalled(through: first, keypadIsPresented: false)

    #expect(pending.finishDismissal(id: first) == nil)

    pending.presentationBegan()
    pending.dismissalBegan()
    _ = pending.request("open Gym", keypadIsPresented: false)
    #expect(pending.finishDismissal() == "open Gym")
  }

  @Test("An ordinary report leaves nothing behind to be mistaken for the next presentation's")
  func ordinaryReportExpectsNothingMore() {
    var (pending, _) = pendingWithClock()
    pending.presentationBegan()
    _ = pending.request("gym", keypadIsPresented: true)
    #expect(pending.finishDismissal() == "gym")

    pending.presentationBegan()
    _ = pending.request("settings", keypadIsPresented: true)
    #expect(pending.finishDismissal() == "settings")
  }

  @Test("An old dismissal cleared by the fallback under a newer keypad also owes a late report")
  func staleDismissalClearedUnderANewKeypadOwesAReport() throws {
    var (pending, _) = pendingWithClock()
    pending.presentationBegan()
    pending.dismissalBegan()
    let old = try #require(pending.latestLeaving)
    pending.presentationBegan()
    #expect(pending.flushStalled(through: old, keypadIsPresented: true) == nil)

    _ = pending.request("settings", keypadIsPresented: true)
    #expect(pending.finishDismissal() == nil)  // the first sheet's report, late
    #expect(pending.finishDismissal() == "settings")
  }

  @Test("The window a late report is recognised in is longer than the fallback and still short")
  func lateReportWindowIsBounded() {
    #expect(PendingAfterDismissTiming.lateReportWindow > PendingAfterDismissTiming.fallbackDelay)
    #expect(PendingAfterDismissTiming.lateReportWindow <= .seconds(10))
  }

  @Test("The generation changes whenever something is queued, dropped or finished, and not otherwise")
  func generationMarksChanges() {
    var pending = Pending()
    let initial = pending.generation
    _ = pending.request("run now", keypadIsPresented: false)
    #expect(pending.generation == initial)

    pending.presentationBegan()
    _ = pending.request("gym", keypadIsPresented: true)
    let queued = pending.generation
    #expect(queued != initial)

    _ = pending.request("finish", keypadIsPresented: false)
    #expect(pending.generation != queued)

    let beforeDiscard = pending.generation
    pending.discard()
    #expect(pending.generation != beforeDiscard)

    // Dropping nothing is not a change a waiting fallback has to hear about.
    let afterDiscard = pending.generation
    pending.discard()
    #expect(pending.generation == afterDiscard)

    _ = pending.finishDismissal()
    #expect(pending.generation != afterDiscard)
  }

  @Test("A dismissal begun by hand starts the fallback's clock too")
  func manualDismissalChangesTheGeneration() {
    var pending = opened()
    let before = pending.generation
    pending.dismissalBegan()
    #expect(pending.generation != before)
  }

  @Test("The fallback waits long enough for a normal dismissal and not so long a tap seems dead")
  func fallbackDelayIsBounded() {
    #expect(PendingAfterDismissTiming.fallbackDelay >= .milliseconds(600))
    #expect(PendingAfterDismissTiming.fallbackDelay <= .seconds(2))
  }
}
