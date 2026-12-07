import HardsetCore
import Testing

/// What happens to a thing asked for while the keypad sheet is still on its way out.
///
/// One slot used to hold it: a second request replaced the first, a request made after the keypad's
/// state had cleared but before the sheet finished leaving ran at once and was refused by the system,
/// a tap on a figure left the old request waiting to fire later, and a dismissal that never reported
/// back (the sheet swapping to a full-screen cover as the text size changed) left it for ever.
@Suite("A request made while the keypad is leaving waits its turn, runs once, and never goes stale")
struct PendingAfterDismissTests {
  private typealias Pending = PendingAfterDismiss<String>

  @Test("With no keypad up and nothing leaving, a request runs at once and nothing is held")
  func runsAtOnce() {
    var pending = Pending()
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
    #expect(!pending.hasPending)
    #expect(pending.finishDismissal().isEmpty)
  }

  @Test("With the keypad up, the request waits for it to be dismissed and then runs exactly once")
  func waitsForTheDismissal() {
    var pending = Pending()
    #expect(pending.request("gym", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.hasPending)

    #expect(pending.finishDismissal() == ["gym"])
    #expect(!pending.hasPending)
    // The system can report the dismissal again; nothing runs twice.
    #expect(pending.finishDismissal().isEmpty)
  }

  @Test("A request made while the keypad is leaving is queued behind the first, not run at once")
  func queuesWhileLeaving() {
    var pending = Pending()
    #expect(pending.request("add movement", keypadIsPresented: true) == .beginDismissal)
    // The keypad's own state has cleared, but the sheet has not finished leaving.
    #expect(pending.request("finish", keypadIsPresented: false) == .waitForDismissal)
    #expect(pending.request("discard", keypadIsPresented: false) == .waitForDismissal)

    #expect(pending.finishDismissal() == ["add movement", "finish", "discard"])
  }

  @Test("A second request before the keypad's state has cleared keeps the first, in order")
  func secondRequestKeepsTheFirst() {
    var pending = Pending()
    #expect(pending.request("first", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.request("second", keypadIsPresented: true) == .beginDismissal)
    #expect(pending.finishDismissal() == ["first", "second"])
  }

  @Test("Once the keypad has left, the next request runs at once again")
  func afterDismissalRunsAtOnce() {
    var pending = Pending()
    _ = pending.request("gym", keypadIsPresented: true)
    _ = pending.finishDismissal()
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
    #expect(!pending.hasPending)
  }

  @Test("Opening the keypad on a figure again drops what was waiting, so it cannot fire late")
  func discardClearsStaleActions() {
    var pending = Pending()
    _ = pending.request("gym", keypadIsPresented: true)
    _ = pending.request("finish", keypadIsPresented: false)

    pending.discard()

    #expect(!pending.hasPending)
    #expect(pending.finishDismissal().isEmpty)
    // Nothing is leaving any more, so the next request is not held behind a dismissal that is not
    // coming.
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("A dismissal that never reports back is flushed by the fallback, in order, once")
  func fallbackFlushesAStalledDismissal() {
    var pending = Pending()
    _ = pending.request("add movement", keypadIsPresented: true)
    _ = pending.request("finish", keypadIsPresented: false)

    #expect(pending.flushIfStalled(keypadIsPresented: false) == ["add movement", "finish"])
    #expect(!pending.hasPending)
    // The dismissal reports in late: there is nothing left to run.
    #expect(pending.finishDismissal().isEmpty)
    #expect(pending.flushIfStalled(keypadIsPresented: false).isEmpty)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("The fallback does nothing while the keypad is presented, and keeps what is waiting")
  func fallbackWaitsForAPresentedKeypad() {
    var pending = Pending()
    _ = pending.request("gym", keypadIsPresented: true)

    #expect(pending.flushIfStalled(keypadIsPresented: true).isEmpty)
    #expect(pending.hasPending)
    #expect(pending.finishDismissal() == ["gym"])
  }

  @Test("The fallback with nothing waiting does nothing")
  func fallbackWithNothingWaiting() {
    var pending = Pending()
    #expect(pending.flushIfStalled(keypadIsPresented: false).isEmpty)
    #expect(pending.request("settings", keypadIsPresented: false) == .runNow)
  }

  @Test("The generation changes whenever something is queued or dropped, and not otherwise")
  func generationMarksChanges() {
    var pending = Pending()
    let initial = pending.generation
    _ = pending.request("run now", keypadIsPresented: false)
    #expect(pending.generation == initial)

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
  }

  @Test("The fallback waits long enough for a normal dismissal and not so long a tap seems dead")
  func fallbackDelayIsBounded() {
    #expect(PendingAfterDismissTiming.fallbackDelay >= .milliseconds(600))
    #expect(PendingAfterDismissTiming.fallbackDelay <= .seconds(2))
  }
}
