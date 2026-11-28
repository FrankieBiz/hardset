import Foundation
import Testing

@testable import HardsetCore

/// `machines.loadType` is a synchronized TEXT column whose values are permanent, and it is read for
/// wording only. These hold the vocabulary and the words, so a renamed value or a sentence that
/// stopped saying what the number is cannot pass.
@Suite("Machine load type: wording from a permanent vocabulary")
struct MachineLoadTypeTests {
  @Test("The stored strings are pinned, and unknown is the column's default")
  func vocabularyIsPermanent() {
    #expect(
      MachineLoadType.allCases.map(\.rawValue)
        == ["selectorized", "cable", "plateLoaded", "smith", "unknown"])
    #expect(MachineLoadType(storedValue: "unknown") == .unknown)
    #expect(MachineLoadType(storedValue: "plateLoaded") == .plateLoaded)
  }

  @Test("A string this build does not know reads as unknown, never a crash")
  func unrecognisedIsUnknown() {
    #expect(MachineLoadType(storedValue: "pendulum") == .unknown)
    #expect(MachineLoadType(storedValue: "") == .unknown)
    #expect(MachineLoadType(storedValue: "Cable") == .unknown, "case-sensitive, like every stored token")
  }

  @Test("Every type says what the number is, so unknown is never a blank")
  func everyTypeSaysWhatTheNumberIs() {
    for type in MachineLoadType.allCases {
      #expect(type.loadBasis.hasPrefix("as "), "\(type)")
      #expect(type.estimateScaleSentence.hasPrefix("On this machine's scale:"), "\(type)")
      #expect(type.estimateScaleSentence.contains("not measured at the handle"), "\(type)")
      #expect(!type.handleCaveat.isEmpty, "\(type)")
    }
  }

  @Test("Train's volume caption: unknown says labelled on each machine, with no machine says only what it is")
  func volumeCaption() {
    #expect(
      MachineLoadType.volumeCaption(for: [.unknown])
        == "Sum of weight × reps, as labelled on each machine.")
    #expect(MachineLoadType.volumeCaption(for: []) == "Sum of weight × reps.")
    #expect(
      MachineLoadType.volumeCaption(for: [.cable])
        == "Sum of weight × reps, as labelled on each machine's weight stack.")
    #expect(
      MachineLoadType.volumeCaption(for: [.plateLoaded, .smith])
        == "Sum of weight × reps, as labelled on each machine.",
      "a mix is the unknown wording, which is true of all of them")
    #expect(
      MachineLoadType.volumeCaption(for: [.smith])
        == "Sum of weight × reps, as the plates you added to each machine.")
  }
}
