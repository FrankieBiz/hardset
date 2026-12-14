import Foundation
import Testing

@testable import HardsetCore

/// Reps in reserve is an optional, whole-number report. These hold its shape, how it reads, and the
/// two rules that keep it display-only: it never changes what a set resolves to, and it survives a
/// recovery exactly as recorded.
@Suite("Reps in reserve stays optional and display-only")
struct RIRTests {
  let now = Date(timeIntervalSince1970: 7_000_000)
  let exercise = ExerciseID()
  let machine = MachineID()

  @Test("The field offers zero through four or more, and nothing else")
  func offeredValues() {
    for value in 0...4 {
      let rir = RIR(value: value)
      #expect(rir?.value == value)
    }
    #expect(RIR(value: -1) == nil)
    #expect(RIR(value: 5) == nil)
    #expect(RIR.values == 0...4)
    #expect(RIR.fourOrMore.value == 4)
  }

  @Test("The compact and spoken labels name the open-ended value")
  func labels() {
    #expect(RIR.zero.label == "RIR 0")
    #expect(RIR.two.label == "RIR 2")
    #expect(RIR.fourOrMore.label == "RIR 4+")
    #expect(RIR.two.optionLabel == "2")
    #expect(RIR.fourOrMore.optionLabel == "4+")
    #expect(RIR.two.spokenLabel == "2 reps in reserve")
    #expect(RIR.fourOrMore.spokenLabel == "4 or more reps in reserve")
  }

  @Test("Storage reads a whole number in range, and leaves anything else alone")
  func storedReading() {
    #expect(RIR(storedValue: 0) == .zero)
    #expect(RIR(storedValue: 2.0) == .two)
    #expect(RIR(storedValue: 4) == .fourOrMore)
    #expect(RIR(storedValue: nil) == nil)
    #expect(RIR(storedValue: 2.5) == nil)
    #expect(RIR(storedValue: -1) == nil)
    #expect(RIR(storedValue: 5) == nil)
    #expect(RIR(storedValue: .nan) == nil)
    #expect(RIR(storedValue: .infinity) == nil)
    #expect(RIR.two.storedValue == 2)
    #expect(RIR.fourOrMore.storedValue == 4)
  }

  @Test("A draft carries RIR without requiring it, and it changes no resolved value")
  func draftIsOptional() {
    let plain = SetEntryDraft(weightKg: 100, reps: 8)
    #expect(plain.rir == nil)
    #expect(plain.isLoggable)

    let reported = SetEntryDraft(weightKg: 100, reps: 8, rir: .two)
    #expect(reported.rir == .two)
    #expect(reported.isLoggable)
    let resolvedPlain = plain.resolved()
    let resolvedReported = reported.resolved()
    #expect(resolvedPlain?.weightKg == resolvedReported?.weightKg)
    #expect(resolvedPlain?.reps == resolvedReported?.reps)
  }

  @Test("A recovered set keeps the RIR it was logged with")
  func resumeKeepsRIR() {
    let state = ExerciseLogState.resume(
      exerciseID: exercise,
      machineID: machine,
      exerciseName: "Leg Press",
      loggedSets: [
        .init(
          setID: SetID(), weightKg: 100, reps: 8, rir: .two, isWarmup: false,
          machineID: machine, completedAt: now)
      ],
      snapshot: .empty(capturedAt: now)
    )
    #expect(state.slots.count == 1)
    #expect(state.slots[0].isLogged)
    #expect(state.slots[0].draft.rir == .two)
  }

  @Test("Correcting weight or reps leaves the recorded RIR untouched")
  func correctionKeepsRIR() {
    var state = ExerciseLogState.build(
      exerciseID: exercise,
      machineID: machine,
      exerciseName: "Leg Press",
      snapshot: .empty(capturedAt: now)
    )
    let slotID = state.slots[0].id
    state.slots[0].draft = SetEntryDraft(weightKg: 100, reps: 8, rir: .one)
    state.markLogged(slotID: slotID, setID: SetID(), completedAt: now)

    let corrected = state.correctLogged(
      slotID: slotID, to: SetEntryDraft(weightKg: 102.5, reps: 9))
    #expect(corrected)
    #expect(state.slots[0].draft.weightKg == 102.5)
    #expect(state.slots[0].draft.reps == 9)
    #expect(state.slots[0].draft.rir == .one)
  }
}
