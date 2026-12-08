import Foundation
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

/// The digits typed into the keypad are not written to the draft until the lifter leaves the figure,
/// so the row beside the pad has to be shown what the lifter has typed: otherwise its minus and plus
/// step the stale draft and the step replaces the digits, and a blank weight's steps stay dimmed
/// however much has been typed.
@Suite("A row beside the keypad sees the digits typed, so a step starts from them")
struct KeypadTypedDraftTests {
  private func typed(_ digits: [Int], allowsDecimal: Bool = true) -> NumericEntryBuffer {
    var buffer = NumericEntryBuffer(
      value: nil, allowsDecimal: allowsDecimal, maximumIntegerDigits: allowsDecimal ? 4 : 3,
      maximumFractionDigits: allowsDecimal ? 2 : 0)
    for digit in digits { buffer.append(digit: digit) }
    return buffer
  }

  /// What the row's step buttons do to the draft they are shown (`SetRowView.adjustLoad`).
  private func step(_ draft: SetEntryDraft, by delta: Double) -> SetEntryDraft? {
    guard let current = draft.weightKg else { return nil }
    var updated = draft
    updated.weightKg = max(0, current + delta)
    return updated
  }

  @Test("Typed weight and typed reps are applied to their own figure and leave the other alone")
  func appliesToItsOwnFigure() {
    let draft = SetEntryDraft(weightKg: 60, reps: 8)
    let weight = KeypadTypedDraft.applying(typed([1, 0, 0]), to: draft, figure: .weight, unit: .kilograms)
    #expect(weight.weightKg == 100)
    #expect(weight.reps == 8)
    let reps = KeypadTypedDraft.applying(typed([1, 2], allowsDecimal: false), to: draft, figure: .reps, unit: .kilograms)
    #expect(reps.reps == 12)
    #expect(reps.weightKg == 60)
  }

  @Test("A figure typed in pounds is written as kilograms")
  func poundsBecomeKilograms() {
    let applied = KeypadTypedDraft.applying(
      typed([1, 3, 5]), to: SetEntryDraft(weightKg: nil, reps: nil), figure: .weight, unit: .pounds)
    #expect(applied.weightKg == WeightUnit.pounds.toKilograms(135))
  }

  @Test("An empty buffer clears the figure instead of becoming zero")
  func emptyClears() {
    let applied = KeypadTypedDraft.applying(
      typed([]), to: SetEntryDraft(weightKg: 60, reps: 8), figure: .weight, unit: .kilograms)
    #expect(applied.weightKg == nil)
    #expect(applied.reps == 8)
  }

  @Test("A prefill nobody touched agrees with its draft, so no unit round trip ever rewrites it")
  func untouchedPrefillAgrees() {
    let draft = SetEntryDraft(weightKg: 61.2, reps: 8)
    let seeded = NumericEntryBuffer(value: WeightUnit.pounds.fromKilograms(61.2))
    #expect(KeypadTypedDraft.agrees(seeded, with: draft, figure: .weight, unit: .pounds))
    // Shown as it is: the canonical kilograms are not replaced by 134.92 lb read back.
    #expect(KeypadTypedDraft.shown(draft, typing: seeded, figure: .weight, unit: .pounds) == draft)
    #expect(KeypadTypedDraft.shown(draft, typing: seeded, figure: .weight, unit: .pounds).weightKg == 61.2)
  }

  @Test("Digits typed over a prefill disagree with it, and the row is shown them")
  func typedDigitsAreShown() {
    let draft = SetEntryDraft(weightKg: 60, reps: 8)
    let shown = KeypadTypedDraft.shown(draft, typing: typed([1, 0, 0]), figure: .weight, unit: .kilograms)
    #expect(shown.weightKg == 100)
    #expect(shown.reps == 8)
  }

  /// The regression: the step took the stale 60, stepped it to 62.5, and the host replaced the typed
  /// 100 with it.
  @Test("A step on the row starts from the typed weight, not from the draft behind it")
  func stepStartsFromTheTypedWeight() throws {
    let stale = SetEntryDraft(weightKg: 60, reps: 8)
    let shown = KeypadTypedDraft.shown(stale, typing: typed([1, 0, 0]), figure: .weight, unit: .kilograms)

    let stepped = try #require(step(shown, by: 2.5))

    #expect(stepped.weightKg == 102.5)
  }

  @Test("A blank weight with digits typed can be stepped, because the row is shown a weight")
  func blankWeightIsSteppableOnceTyped() throws {
    let blank = SetEntryDraft(weightKg: nil, reps: nil)
    #expect(step(blank, by: 2.5) == nil)

    let shown = KeypadTypedDraft.shown(blank, typing: typed([5, 0]), figure: .weight, unit: .kilograms)

    #expect(try #require(step(shown, by: 2.5)).weightKg == 52.5)
  }

  @Test("Stepping the weight while reps are typed keeps the typed reps")
  func steppingTheOtherFigureKeepsTheTypedOne() throws {
    let stale = SetEntryDraft(weightKg: 60, reps: 8)
    let shown = KeypadTypedDraft.shown(
      stale, typing: typed([1, 2], allowsDecimal: false), figure: .reps, unit: .kilograms)

    let stepped = try #require(step(shown, by: 2.5))

    #expect(stepped.weightKg == 62.5)
    #expect(stepped.reps == 12)
  }

  @Test("The figure a draft holds is read as a number for either field")
  func figureOfADraft() {
    let draft = SetEntryDraft(weightKg: 62.5, reps: 8)
    #expect(KeypadTypedDraft.figure(of: draft, figure: .weight) == 62.5)
    #expect(KeypadTypedDraft.figure(of: draft, figure: .reps) == 8)
    #expect(KeypadTypedDraft.figure(of: SetEntryDraft(weightKg: nil, reps: nil), figure: .weight) == nil)
  }
}
