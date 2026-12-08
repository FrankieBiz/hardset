import Foundation
import GRDB
import HardsetCore
import SQLiteData

/// Reads every trained movement into the Progress tab's board.
///
/// One read of the working benchmarks, grouped by movement and machine, and one trend per group. The
/// board does this for every movement at once, so each trend replays only the sessions that decide
/// a stall instead of the whole history (see `ProgressTrendAnalyzer.trend`). The work happens
/// inside the read, on the database's own queue, so opening the tab never holds up the main actor.
public nonisolated struct ProgressBoardStore: Sendable {
  private let database: any DatabaseWriter

  public init(database: any DatabaseWriter) {
    self.database = database
  }

  public func loadBoard() async throws -> ProgressBoard {
    try Task.checkCancellation()
    let board = try await database.read { db in
      try Self.readBoard(in: db)
    }
    try Task.checkCancellation()
    return board
  }

  public struct Generation: Equatable, Sendable {
    fileprivate let writerChanges: Int
    fileprivate let databaseVersion: Int
  }

  /// Read both counters on the writer connection. The total changes count sees local writes,
  /// and SQLite's data version sees commits from other connections.
  public func generation() async throws -> Generation {
    try await database.writeWithoutTransaction { db in
      Generation(
        writerChanges: db.totalChangesCount,
        databaseVersion: try Int.fetchOne(db, sql: "PRAGMA data_version") ?? 0)
    }
  }

  private static func readBoard(in db: Database) throws -> ProgressBoard {
    // Archived movements are retired. Imported equipment stays an explicitly unknown series.
    let exercises = try Exercise.where { !$0.isArchived }.fetchAll(db)
    guard !exercises.isEmpty else { return .empty }
    let byExercise = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })

    let grouped = try benchmarkSamples(of: byExercise, in: db)
    guard !grouped.isEmpty else { return .empty }

    let machines = try machinesByID(grouped.keys.compactMap { $0.machineID?.rawValue }, in: db)

    var entries: [ProgressBoard.Entry] = []
    for (key, samples) in grouped {
      guard let exercise = byExercise[key.exerciseID.rawValue] else { continue }
      let machine = key.machineID.flatMap { machines[$0.rawValue] }
      // Unknown modality cannot establish that the entered load is the whole load moved.
      let modality = ExerciseModality(rawValue: exercise.modality)
      let estimates = modality?.estimatesOneRepMax ?? false
      guard
        let trend = ProgressTrendAnalyzer.trend(
          key: key, samples: samples, incrementKg: machine?.stackIncrementKg,
          estimatesOneRepMax: estimates, assumesAddedLoad: modality == nil)
      else { continue }
      let machineLabel: String?
      if key.isImported { machineLabel = ProgressCopy.importedHistory }
      else if let machine { machineLabel = MachineRecord(row: machine).displayName }
      else if key.machineID == nil && (modality == .machine || modality == .cable) {
        machineLabel = ProgressCopy.noMachineRecorded
      } else { machineLabel = nil }
      entries.append(
        ProgressBoard.Entry(
          row: ProgressBoard.Row(
            trend: trend, exerciseName: exercise.name,
            machineName: machineLabel),
          bodyPart: MuscleFilterCategory.category(for: MuscleKey(stored: exercise.primaryMuscle))
        ))
    }
    return ProgressBoard.make(entries)
  }

  /// The board needs each distinct load/rep benchmark in a session once. Repeats cannot
  /// improve any benchmark or set a record over their first occurrence. Keep exact loads
  /// for the detector's tolerance and keep the first timestamp for session and replay order.
  private static func benchmarkSamples(
    of byExercise: [UUID: Exercise], in db: Database
  ) throws -> [ProgressionKey: [ProgressionSample]] {
    // Use the same typed Date decoder as the full-set read, including fractional seconds.
    let rows = try #sql("""
      SELECT b.exerciseID, b.machineID, b.sessionID, b.weightKg, b.reps, b.completedAt,
        s.notes LIKE 'Imported from %' AS isImported
      FROM (
        SELECT l.exerciseID, l.machineID, l.sessionID, l.weightKg, l.reps, min(l.completedAt) AS completedAt
        FROM loggedSets AS l
        JOIN exercises AS e ON e.id = l.exerciseID AND NOT e.isArchived
        WHERE NOT l.isWarmup
        GROUP BY l.exerciseID, l.machineID, l.sessionID, l.weightKg, l.reps
      ) AS b
      JOIN sessions AS s ON s.id = b.sessionID
      """, as: (UUID, UUID?, UUID, Double, Int, Date, Bool).self).fetchCursor(db)
    var grouped: [ProgressionKey: [ProgressionSample]] = [:]
    while let (exerciseID, machineID, sessionID, weightKg, reps, completedAt, imported) = try rows.next() {
      appendSample(
        exerciseID: exerciseID, machineID: machineID, sessionID: sessionID,
        weightKg: weightKg, reps: reps, completedAt: completedAt,
        isImported: imported, exercises: byExercise, to: &grouped)
    }
    return grouped
  }

  /// The account needs every working set and warm-up of its movement, including repeats,
  /// so "Worked from" can show which sets were counted and which were left out.
  private static func groupedSamples(
    of exercise: Exercise, isWarmup: Bool, in db: Database
  ) throws -> [ProgressionKey: [ProgressionSample]] {
    let sets: [(UUID?, UUID, Double, Int, Date)] = try LoggedSet
      .where { $0.exerciseID.eq(exercise.id) && $0.isWarmup.eq(isWarmup) }
      .select { ($0.machineID, $0.sessionID, $0.weightKg, $0.reps, $0.completedAt) }
      .fetchAll(db)
    let sessionIDs = Array(Set(sets.map { $0.1 }))
    let imported = Set(try idSlices(sessionIDs).flatMap { ids in
      try Session.where { $0.id.in(ids) && $0.notes.like("Imported from %") }.select(\.id).fetchAll(db)
    })
    let exercises = [exercise.id: exercise]
    var grouped: [ProgressionKey: [ProgressionSample]] = [:]
    for (machineID, sessionID, weightKg, reps, completedAt) in sets {
      appendSample(
        exerciseID: exercise.id, machineID: machineID, sessionID: sessionID,
        weightKg: weightKg, reps: reps, completedAt: completedAt,
        isImported: imported.contains(sessionID), exercises: exercises, to: &grouped)
    }
    return grouped
  }

  private static func appendSample(
    exerciseID: UUID, machineID: UUID?, sessionID: UUID, weightKg: Double, reps: Int,
    completedAt: Date, isImported: Bool, exercises: [UUID: Exercise],
    to grouped: inout [ProgressionKey: [ProgressionSample]]
  ) {
    let imported = isImported || exercises[exerciseID]?.notes.hasPrefix(CatalogSeeder.importedNotesPrefix) == true
    let key = ProgressionKey(
      exerciseID: ExerciseID(rawValue: exerciseID), machineID: machineID.map(MachineID.init(rawValue:)),
      isImported: imported)
    grouped[key, default: []].append(
      ProgressionSample(
        sessionID: SessionID(rawValue: sessionID), machineID: key.machineID, weightKg: weightKg,
        reps: reps, completedAt: completedAt, isImported: imported))
  }

  private static func machinesByID(_ ids: [UUID], in db: Database) throws -> [UUID: Machine] {
    try idSlices(Array(Set(ids))).reduce(into: [:]) { machines, slice in
      for machine in try Machine.where({ $0.id.in(slice) }).fetchAll(db) {
        machines[machine.id] = machine
      }
    }
  }

  // MARK: - The working behind a row's change

  /// The account behind one row's six-week change, for its "Worked from" control.
  ///
  /// Read when it is asked for, from the same sets and through the same functions the row's figure
  /// came from, so the sheet cannot say
  /// what the row did not do. `nil` when the row has no change to explain.
  public func loadChangeWorking(
    for key: ProgressionKey, format: WorkedFromFormat
  ) async throws -> WorkedFromAccount? {
    try Task.checkCancellation()
    let account = try await database.read { db in
      try Self.readChangeWorking(for: key, format: format, in: db)
    }
    try Task.checkCancellation()
    return account
  }

  private static func readChangeWorking(
    for key: ProgressionKey, format: WorkedFromFormat, in db: Database
  ) throws -> WorkedFromAccount? {
    let id = key.exerciseID.rawValue
    guard let exercise = try Exercise.where({ $0.id.eq(id) && !$0.isArchived }).fetchOne(db) else {
      return nil
    }
    // Every series of the movement, so the sets on other equipment in the same sessions are counted
    // as left out. `ChangeWorking` picks the row's own series by key.
    let samples = try groupedSamples(of: exercise, isWarmup: false, in: db)
      .values.flatMap { $0 }
    let warmups = try groupedSamples(of: exercise, isWarmup: true, in: db)
      .values.flatMap { $0 }
    let machines = try machinesByID(samples.compactMap { $0.machineID?.rawValue }, in: db)
    let modality = ExerciseModality(rawValue: exercise.modality)
    // The board's own names for a series, so the sheet names the row it was opened from.
    func label(_ key: ProgressionKey) -> String {
      if key.isImported { return ProgressCopy.importedHistory }
      if let machine = key.machineID.flatMap({ machines[$0.rawValue] }) {
        return MachineRecord(row: machine).displayName
      }
      if key.machineID == nil && (modality == .machine || modality == .cable) {
        return ProgressCopy.noMachineRecorded
      }
      return key.machineID == nil ? "Free weight" : "Unnamed machine"
    }
    return ChangeWorking.sixWeek(
      key: key, samples: samples, warmups: warmups, estimatesOneRepMax: modality?.estimatesOneRepMax ?? false,
      assumesAddedLoad: modality == nil, label: label
    )?.account(format: format)
  }
}
