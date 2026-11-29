import Foundation
import Testing

@testable import HardsetCore

/// The rest payload is archived into the device journal and into the Live Activity, so a field
/// added later must not make an older saved rest unreadable.
@Suite("Rest metadata stays readable as it grows")
struct RestMetadataTests {
  @Test("A rest saved before its total was recorded still decodes")
  func decodesWithoutTotal() throws {
    let json = Data(#"{"exerciseName":"Press","setOrdinal":2,"machineName":"Cybex"}"#.utf8)
    let metadata = try JSONDecoder().decode(RestMetadata.self, from: json)
    #expect(metadata == RestMetadata(exerciseName: "Press", setOrdinal: 2, machineName: "Cybex"))
    #expect(metadata.totalRest == nil)
  }

  @Test("The total rest round trips with the rest of the payload")
  func roundTrip() throws {
    let metadata = RestMetadata(exerciseName: "Press", setOrdinal: 2, plannedSets: 4,
      machineName: "Cybex", totalRest: .seconds(105))
    let decoded = try JSONDecoder().decode(RestMetadata.self, from: JSONEncoder().encode(metadata))
    #expect(decoded == metadata)
    #expect(decoded.totalRest == .seconds(105))
  }

  @Test("Recording a total changes nothing else")
  func withTotalRest() {
    let metadata = RestMetadata(exerciseName: "Press", setOrdinal: 2, plannedSets: 4, machineName: "Cybex")
    let counted = metadata.withTotalRest(.seconds(90))
    #expect(counted.totalRest == .seconds(90))
    #expect(counted.withTotalRest(nil) == metadata)
    #expect(counted.setLabel == metadata.setLabel)
  }

  @Test("A rest after a logged set names the movement and the set")
  func contextNamesTheSet() {
    let counted = RestMetadata(exerciseName: "Chest Press", setOrdinal: 2, plannedSets: 4)
    #expect(counted.followsLoggedSet)
    #expect(counted.barContext == "Chest Press, set 2 of 4")
    #expect(counted.spokenContext == "after Chest Press, Set 2 of 4")
    let unplanned = RestMetadata(exerciseName: "Chest Press", setOrdinal: 3)
    #expect(unplanned.barContext == "Chest Press, set 3")
  }

  @Test("A rest started before any set is logged names no set")
  func contextNamesNoSetBeforeTheFirst() {
    for planned in [nil, 3] as [Int?] {
      let early = RestMetadata(exerciseName: "Barbell Bench Press", setOrdinal: 0, plannedSets: planned)
      #expect(!early.followsLoggedSet)
      #expect(early.barContext == "Barbell Bench Press")
      #expect(early.spokenContext == "for Barbell Bench Press")
      #expect(!early.barContext.lowercased().contains("set"))
      #expect(!early.spokenContext.lowercased().contains("set"))
    }
  }
}
