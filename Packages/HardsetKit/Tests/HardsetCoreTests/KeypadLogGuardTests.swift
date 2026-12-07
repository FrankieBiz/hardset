import HardsetCore
import Testing

/// A clock the test moves. The guard reads it, so a test never waits half a second.
private final class StepClock: @unchecked Sendable {
  var now = ContinuousClock.now
  func advance(_ duration: Duration) { now = now.advanced(by: duration) }
}

/// "Next" and "Log set" are drawn in the same place on the keypad, and the reps field after Next is
/// already prefilled from last time, so a double tap on Next used to land on "Log set" and save a set
/// nobody confirmed. The guard refuses that second tap, and nothing else.
@Suite("A second tap on the spot where Next was cannot log the set it just opened")
struct KeypadLogGuardTests {
  private func guardWithClock() -> (KeypadLogGuard, StepClock) {
    let clock = StepClock()
    return (KeypadLogGuard(clock: { clock.now }), clock)
  }

  @Test("A guard that has never been armed does not stand in the way of a log")
  func neverArmedPermits() {
    let (logGuard, _) = guardWithClock()
    #expect(logGuard.permitsLog)
  }

  @Test("Right after the keypad moves to a field, Log set is refused")
  func refusesImmediatelyAfterRetarget() {
    var (logGuard, _) = guardWithClock()
    logGuard.arm()
    #expect(!logGuard.permitsLog)
  }

  @Test("Log set is permitted once half a second has passed with nothing typed")
  func permitsAfterTheWindow() {
    var (logGuard, clock) = guardWithClock()
    logGuard.arm()
    clock.advance(.milliseconds(499))
    #expect(!logGuard.permitsLog)
    clock.advance(.milliseconds(1))
    #expect(logGuard.permitsLog)
    clock.advance(.seconds(30))
    #expect(logGuard.permitsLog)
  }

  @Test("A digit or a step typed since the retarget permits Log set at once")
  func entryPermitsAtOnce() {
    var (logGuard, clock) = guardWithClock()
    logGuard.arm()
    clock.advance(.milliseconds(120))
    logGuard.noteEntry()
    #expect(logGuard.permitsLog)
  }

  @Test("Each retarget arms the guard again, and an earlier entry does not carry over")
  func retargetRearmsAndForgetsEntry() {
    var (logGuard, clock) = guardWithClock()
    logGuard.arm()
    logGuard.noteEntry()
    #expect(logGuard.permitsLog)

    // Next, to the reps: the weight typed a moment ago is not a confirmation of the reps.
    clock.advance(.milliseconds(50))
    logGuard.arm()
    #expect(!logGuard.permitsLog)

    clock.advance(.milliseconds(500))
    #expect(logGuard.permitsLog)

    // And again, to another set's field.
    logGuard.arm()
    #expect(!logGuard.permitsLog)
  }

  @Test("Retargeting restarts the half second, it does not keep the earlier start")
  func retargetRestartsTheWindow() {
    var (logGuard, clock) = guardWithClock()
    logGuard.arm()
    clock.advance(.milliseconds(400))
    logGuard.arm()
    clock.advance(.milliseconds(400))
    #expect(!logGuard.permitsLog)
    clock.advance(.milliseconds(100))
    #expect(logGuard.permitsLog)
  }

  @Test("Closing the keypad disarms it, so a later log from the row is never held back")
  func disarmPermits() {
    var (logGuard, _) = guardWithClock()
    logGuard.arm()
    logGuard.disarm()
    #expect(logGuard.permitsLog)
  }

  @Test("The window is half a second unless a caller says otherwise")
  func windowIsHalfASecond() {
    #expect(KeypadLogGuard.window == .milliseconds(500))
    let clock = StepClock()
    var short = KeypadLogGuard(window: .milliseconds(100), clock: { clock.now })
    short.arm()
    clock.advance(.milliseconds(100))
    #expect(short.permitsLog)
  }
}
