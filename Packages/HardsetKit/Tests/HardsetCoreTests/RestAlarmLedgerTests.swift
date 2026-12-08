import Foundation
import HardsetCore
import Testing

@Suite("Retired rest alarms under either OS behaviour while alarms are denied")
struct RestAlarmLedgerTests {
  @Test("Granted permission finishes an absent alarm and cancels a present one")
  func grantedResolves() {
    #expect(RestAlarmLedger.disposition(authorized: true, found: false) == .drop)
    #expect(RestAlarmLedger.disposition(authorized: true, found: true) == .cancel)
    // A query the OS could not answer is still attempted, so its failure is reported.
    #expect(RestAlarmLedger.disposition(authorized: true, found: nil) == .cancel)
  }

  /// The OS hides a denied app's alarms: the ID must survive, or the alarm is forgotten and rings.
  @Test("A denied app that the OS reports as absent keeps its ID")
  func deniedAbsentKeeps() {
    #expect(RestAlarmLedger.disposition(authorized: false, found: false) == .keep)
  }

  /// The OS refuses the query while denied: nothing is known, so nothing is dropped.
  @Test("A denied app whose query fails keeps its ID")
  func deniedUnknownKeeps() {
    #expect(RestAlarmLedger.disposition(authorized: false, found: nil) == .keep)
  }

  @Test("A denied app that can see a present alarm tries to cancel it")
  func deniedPresentCancels() {
    #expect(RestAlarmLedger.disposition(authorized: false, found: true) == .cancel)
  }
}

/// While alarms are denied every rest still mints an alarm ID, and none of them is ever handed to the
/// OS. Retiring them as if they had been kept every one for ever, because a denied app cannot ask the
/// OS whether an alarm exists. An ID the journal says was never scheduled has nothing to cancel and
/// nothing to wait for.
@Suite("A retired alarm that was never handed to the OS is forgotten, whatever the OS says")
struct RetiredAlarmNeverScheduledTests {
  @Test("Never scheduled and denied: absent or unanswerable, the ID is dropped instead of kept for ever")
  func deniedNeverScheduledDrops() {
    #expect(RestAlarmLedger.disposition(authorized: false, found: false, wasScheduled: false) == .drop)
    #expect(RestAlarmLedger.disposition(authorized: false, found: nil, wasScheduled: false) == .drop)
  }

  @Test("Never scheduled and granted: nothing to cancel, so no cancellation can fail and be reported")
  func grantedNeverScheduledDrops() {
    #expect(RestAlarmLedger.disposition(authorized: true, found: false, wasScheduled: false) == .drop)
    #expect(RestAlarmLedger.disposition(authorized: true, found: nil, wasScheduled: false) == .drop)
  }

  /// The journal can be wrong about an alarm the OS plainly shows: cancel it rather than trust the flag.
  @Test("An alarm the OS shows is canceled even when the journal says it was never scheduled")
  func presentAlarmIsCanceledRegardlessOfTheFlag() {
    #expect(RestAlarmLedger.disposition(authorized: true, found: true, wasScheduled: false) == .cancel)
    #expect(RestAlarmLedger.disposition(authorized: false, found: true, wasScheduled: false) == .cancel)
  }

  @Test("A scheduled alarm, and one with no flag, keeps every answer it had")
  func scheduledAlarmsAreUnchanged() {
    for authorized in [true, false] {
      for found in [true, false, nil] as [Bool?] {
        #expect(
          RestAlarmLedger.disposition(authorized: authorized, found: found, wasScheduled: true)
            == RestAlarmLedger.disposition(authorized: authorized, found: found))
      }
    }
    #expect(RestAlarmLedger.disposition(authorized: false, found: false) == .keep)
  }
}

@Suite("The journal remembers which retired alarms were ever scheduled, and old rows decode as scheduled")
struct RestCheckpointRetiredAlarmTests {
  private let first = UUID()
  private let second = UUID()
  private let third = UUID()

  @Test("An alarm retired without a flag is taken to have been scheduled")
  func defaultsToScheduled() {
    #expect(RestCheckpoint.RetiredAlarm(id: first).wasScheduled)
    let checkpoint = RestCheckpoint(retiredAlarmIDs: [first, second])
    #expect(checkpoint.retiredAlarmIDs == [first, second])
    #expect(checkpoint.retiredAlarms.map(\.wasScheduled) == [true, true])
  }

  /// A journal row written before the flag existed: the IDs are a plain array of strings.
  @Test("A row written before the flag decodes with every retired alarm scheduled")
  func legacyRowDecodes() throws {
    let json = """
      {"state":{"idle":{}},"alarmID":"\(third.uuidString)","retiredAlarmIDs":["\(first.uuidString)","\(second.uuidString)"]}
      """
    let decoded = try JSONDecoder().decode(RestCheckpoint.self, from: Data(json.utf8))

    #expect(decoded.alarmID == third)
    #expect(decoded.retiredAlarmIDs == [first, second])
    #expect(decoded.retiredAlarms.map(\.wasScheduled) == [true, true])
  }

  @Test("A never-scheduled retired alarm survives the journal, beside the ones that were scheduled")
  func flagRoundTrips() throws {
    let checkpoint = RestCheckpoint(
      alarmID: third,
      retiredAlarms: [
        .init(id: first, wasScheduled: false), .init(id: second), .init(id: third, wasScheduled: false),
      ])

    let decoded = try JSONDecoder().decode(
      RestCheckpoint.self, from: JSONEncoder().encode(checkpoint))

    #expect(decoded == checkpoint)
    #expect(decoded.retiredAlarms.map(\.wasScheduled) == [false, true, false])
    #expect(decoded.retiredAlarmIDs == [first, second, third])
  }

  /// A build that does not know the flag reads `retiredAlarmIDs` as it always has, and keeps them all.
  @Test("The retired alarm IDs stay a plain array of IDs on disk, so nothing that reads them breaks")
  func idsStayAPlainArray() throws {
    let checkpoint = RestCheckpoint(
      retiredAlarms: [.init(id: first, wasScheduled: false), .init(id: second)])

    let object = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(checkpoint)) as? [String: Any])

    #expect(object["retiredAlarmIDs"] as? [String] == [first.uuidString, second.uuidString])
  }

  @Test("A checkpoint with nothing retired writes no flag at all")
  func emptyWritesNoFlag() throws {
    let object = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(RestCheckpoint())) as? [String: Any])

    #expect(object["unscheduledRetiredAlarmIDs"] == nil)
    #expect(object["retiredAlarmIDs"] as? [String] == [])
  }
}
