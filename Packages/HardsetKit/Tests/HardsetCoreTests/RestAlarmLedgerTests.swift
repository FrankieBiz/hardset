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
