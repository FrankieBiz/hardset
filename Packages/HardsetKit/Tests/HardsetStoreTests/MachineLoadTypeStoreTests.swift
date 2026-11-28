import Foundation
import GRDB
import HardsetCore
import SQLiteData
import Testing

@testable import HardsetStore

/// `machines.loadType` drives wording and nothing else. These hold that the stored string reaches
/// the three places that word a machine's labelled load (the receipt's lines, the history summary
/// under Train's volume and a movement's load history), that a string this build does not know reads
/// as unknown, and that no figure moves with it.
@Suite("Machine load type reaches the words that need it")
struct MachineLoadTypeStoreTests {
  private struct Fixture {
    let db: DatabaseQueue
    let press: ExerciseID
    let plates: MachineID
    let stack: MachineID
    let session: SessionID
    let start: Date
  }

  /// One finished workout: a warm-up and two working sets on a plate-loaded machine, one working set
  /// on a machine whose stored type this build has never heard of, and a set with no machine.
  private func fixture(
    loadTypes: (plates: String, stack: String) = ("plateLoaded", "pendulum")
  ) async throws -> Fixture {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let db = try DatabaseQueue(configuration: configuration)
    try HardsetMigrations.migrator().migrate(db)
    let press = ExerciseID(), session = SessionID(), gym = GymID()
    let plates = MachineID(), stack = MachineID()
    let start = Date(timeIntervalSince1970: 15_000_000)
    try await db.write { db in
      try Exercise.insert { Exercise.Draft(id: press.rawValue, name: "Press", modality: "machine") }.execute(db)
      try Gym.insert { Gym.Draft(id: gym.rawValue, name: "Gym") }.execute(db)
      try Machine.insert {
        Machine.Draft(
          id: plates.rawValue, gymID: gym.rawValue, name: "Plate press", loadType: loadTypes.plates)
      }.execute(db)
      try Machine.insert {
        Machine.Draft(
          id: stack.rawValue, gymID: gym.rawValue, name: "Stack press", loadType: loadTypes.stack)
      }.execute(db)
      try Session.insert {
        Session.Draft(
          id: session.rawValue, startedAt: start, finishedAt: start.addingTimeInterval(3600))
      }.execute(db)
      let rows: [(UUID?, Double, Int, Bool, Double)] = [
        (plates.rawValue, 40, 12, true, 60),
        (plates.rawValue, 100, 10, false, 120),
        (plates.rawValue, 100, 8, false, 240),
        (stack.rawValue, 50, 10, false, 360),
        (nil, 20, 10, false, 480),
      ]
      for (index, row) in rows.enumerated() {
        try LoggedSet.insert {
          LoggedSet.Draft(
            id: UUID(), sessionID: session.rawValue, exerciseID: press.rawValue,
            machineID: row.0, setOrdinal: index, weightKg: row.1, reps: row.2, isWarmup: row.3,
            completedAt: start.addingTimeInterval(row.4))
        }.execute(db)
      }
    }
    return Fixture(db: db, press: press, plates: plates, stack: stack, session: session, start: start)
  }

  @Test("A receipt's lines carry their machine's load type, and a set with no machine carries none")
  func receiptLines() async throws {
    let f = try await fixture()
    let receipt = try await ReceiptStore(database: f.db).load(f.session)
    #expect(receipt.lines.map(\.machineLoadType) == [.plateLoaded, .plateLoaded, .plateLoaded, .unknown, nil])
  }

  @Test("The volume working is worded from the machines the working sets were on")
  func volumeWorkingWords() async throws {
    let f = try await fixture()
    let receipt = try await ReceiptStore(database: f.db).load(f.session)
    let format = WorkedFromFormat(unit: .kilograms, locale: Locale(identifier: "en_US"))
    let account = SessionVolumeWorking.derive(lines: receipt.lines).account(title: "Press day", format: format)
    // A plate-loaded machine and one of unknown type: a mix, worded as unknown.
    #expect(account.rule.contains("Each load is taken as labelled on the machine."))
    #expect(account.rule.contains("A pulley or lever can make a labelled kilogram heavier or lighter at the handle."))
  }

  @Test("A history summary says which load types its working sets were on")
  func summaryLoadTypes() async throws {
    let f = try await fixture()
    let summary = try #require(try await HistoryStore(database: f.db).loadRecentSessions(limit: 1).first)
    #expect(summary.loadTypes == [.plateLoaded, .unknown])
    #expect(MachineLoadType.volumeCaption(for: summary.loadTypes) == "Sum of weight × reps, as labelled on each machine.")
  }

  @Test("A workout on plate-loaded machines only is worded as plates added")
  func summaryOnePlateType() async throws {
    let f = try await fixture(loadTypes: ("plateLoaded", "plateLoaded"))
    let summary = try #require(try await HistoryStore(database: f.db).loadRecentSessions(limit: 1).first)
    #expect(summary.loadTypes == [.plateLoaded])
    #expect(
      MachineLoadType.volumeCaption(for: summary.loadTypes)
        == "Sum of weight × reps, as the plates you added to each machine.")
  }

  @Test("A workout with no machine, or only a warm-up on one, has no load types")
  func summaryWithoutMachines() async throws {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let db = try DatabaseQueue(configuration: configuration)
    try HardsetMigrations.migrator().migrate(db)
    let press = ExerciseID(), session = SessionID(), gym = GymID(), machine = MachineID()
    let start = Date(timeIntervalSince1970: 15_000_000)
    try await db.write { db in
      try Exercise.insert { Exercise.Draft(id: press.rawValue, name: "Press") }.execute(db)
      try Gym.insert { Gym.Draft(id: gym.rawValue, name: "Gym") }.execute(db)
      try Machine.insert {
        Machine.Draft(id: machine.rawValue, gymID: gym.rawValue, name: "Plate press", loadType: "plateLoaded")
      }.execute(db)
      try Session.insert {
        Session.Draft(id: session.rawValue, startedAt: start, finishedAt: start.addingTimeInterval(3600))
      }.execute(db)
      try LoggedSet.insert {
        LoggedSet.Draft(
          id: UUID(), sessionID: session.rawValue, exerciseID: press.rawValue,
          machineID: machine.rawValue, setOrdinal: 0, weightKg: 40, reps: 12, isWarmup: true,
          completedAt: start.addingTimeInterval(60))
      }.execute(db)
      try LoggedSet.insert {
        LoggedSet.Draft(
          id: UUID(), sessionID: session.rawValue, exerciseID: press.rawValue,
          machineID: nil, setOrdinal: 1, weightKg: 20, reps: 10, isWarmup: false,
          completedAt: start.addingTimeInterval(120))
      }.execute(db)
    }
    let summary = try #require(try await HistoryStore(database: db).loadRecentSessions(limit: 1).first)
    #expect(summary.loadTypes.isEmpty)
    #expect(MachineLoadType.volumeCaption(for: summary.loadTypes) == "Sum of weight × reps.")
  }

  @Test("A movement's load history knows each machine's type, and the estimate's words follow it")
  func historyLoadTypes() async throws {
    let f = try await fixture()
    let history = try ProgressionStore(database: f.db).history(for: f.press)
    let plateKey = ProgressionKey(exerciseID: f.press, machineID: f.plates)
    let stackKey = ProgressionKey(exerciseID: f.press, machineID: f.stack)
    #expect(history.loadType(for: plateKey) == .plateLoaded)
    #expect(history.loadType(for: stackKey) == .unknown, "a stored string this build does not know")
    #expect(history.loadType(for: ProgressionKey(exerciseID: f.press, machineID: nil)) == .unknown)

    let working = try #require(
      EstimateWorking.deriveLatest(
        key: plateKey, samples: history.samples, warmups: history.warmupSamples,
        estimatesOneRepMax: history.estimatesOneRepMax, assumesAddedLoad: history.assumesAddedLoad,
        loadType: history.loadType(for: plateKey), label: history.label(for:)))
    let account = working.account(format: WorkedFromFormat(unit: .kilograms, locale: Locale(identifier: "en_US")))
    #expect(account.rule.hasSuffix("On this machine's scale: each load is taken as the plates you added, not measured at the handle."))
    // 100 kg for 10 reps is the figure: 133.3 kg, to the nearest 0.5.
    #expect(account.figure == "133.5 kg")
  }

  @Test("The load type moves no figure: a different stored type gives the same history and receipt sums")
  func figuresDoNotMove() async throws {
    let a = try await fixture(loadTypes: ("plateLoaded", "cable"))
    let b = try await fixture(loadTypes: ("unknown", "unknown"))
    let summaryA = try #require(try await HistoryStore(database: a.db).loadRecentSessions(limit: 1).first)
    let summaryB = try #require(try await HistoryStore(database: b.db).loadRecentSessions(limit: 1).first)
    #expect(summaryA.volume == summaryB.volume)
    let historyA = try ProgressionStore(database: a.db).history(for: a.press)
    let historyB = try ProgressionStore(database: b.db).history(for: b.press)
    func estimates(_ history: ProgressionHistory) -> [Double] {
      history.series.flatMap { $0.points.compactMap(\.bestEstimatedOneRepMaxKg) }.sorted()
    }
    #expect(!estimates(historyA).isEmpty)
    #expect(estimates(historyA) == estimates(historyB))
  }
}
