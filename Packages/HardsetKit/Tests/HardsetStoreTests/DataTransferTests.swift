import Foundation
import GRDB
import HardsetCore
import SQLiteData
import Testing
@testable import HardsetStore

@Suite("Atomic imports and free complete exports")
struct DataTransferTests {
  let csv = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,RPE,Notes\n2026-11-01 10:00:00,Push,1h 2m,Press,1,100,8,8,Keep this\n2026-11-01 10:00:00,Push,1h 2m,Press,2,100,7,,\n"
  private func database() throws -> DatabaseQueue {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let database = try DatabaseQueue(configuration: configuration)
    try HardsetMigrations.migrator().migrate(database)
    return database
  }

  @Test("Strong unit choice, real dates and unknown equipment survive persistence")
  func strong() async throws {
    let db = try database()
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .pounds, timeZone: TimeZone(secondsFromGMT: 0)!)
    #expect(preview.setCount == 2)
    #expect(preview.sessions[0].finishedAt.timeIntervalSince(preview.sessions[0].startedAt) == 3720)
    let transfer = DataTransferStore(database: db)
    #expect(try await transfer.importWorkouts(preview) == 2)
    let result = try await db.read { db in
      (try LoggedSet.fetchAll(db), try Exercise.fetchAll(db), try Session.fetchAll(db))
    }
    #expect(result.0.count == 2)
    #expect(result.0.allSatisfy { $0.machineID == nil && abs($0.weightKg - WeightUnit.pounds.toKilograms(100)) < 0.00001 })
    #expect(result.1[0].name.contains("Imported"))
    #expect(result.1[0].primaryMuscle == "unknown")
    #expect(result.2[0].notes.contains("Unevaluated Machine"))
    #expect(try LoggerStore(database: db).openSession() == nil)
    await #expect(throws: WorkoutImportError.alreadyImported) { try await transfer.importWorkouts(preview) }
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 2)
  }

  @Test("Re-exported unknown movements reuse their imported series despite case or spacing changes")
  func normalizedUnknownMovementAcrossExports() async throws {
    let db = try database()
    let transfer = DataTransferStore(database: db)
    _ = try await transfer.importWorkouts(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let later = csv.replacingOccurrences(of: "2026-11-01", with: "2026-11-08")
      .replacingOccurrences(of: ",Press,", with: ", press ,")
    _ = try await transfer.importWorkouts(WorkoutCSVImport.preview(later, strongUnit: .kilograms))
    #expect(try await db.read { try Exercise.fetchAll($0).count } == 1)
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 4)
  }

  @Test("Matching a movement preserves imported notes without overwriting native notes")
  func matchedMovementKeepsNotes() async throws {
    let db = try database()
    let id = UUID()
    try await db.write { db in
      try Exercise.insert { Exercise.Draft(id: id, name: "Press", notes: "My setup") }.execute(db)
    }
    let repeated = csv.replacingOccurrences(of: ",100,7,,", with: ",100,7,,Keep this")
    _ = try await DataTransferStore(database: db).importWorkouts(
      WorkoutCSVImport.preview(repeated, strongUnit: .kilograms))
    let stored = try await db.read { db in
      (try Exercise.fetchAll(db), try Session.fetchAll(db))
    }
    #expect(stored.0.count == 1)
    #expect(stored.0.first?.id == id)
    #expect(stored.0.first?.notes == "My setup")
    let session = try #require(stored.1.first)
    #expect(session.notes.components(separatedBy: "Press: Keep this").count == 2)
    #expect(session.notes.hasPrefix("Imported from Strong"))
    let receipt = try await ReceiptStore(database: db).load(SessionID(rawValue: session.id))
    #expect(receipt.notes.contains("Press: Keep this"))
  }

  @Test("Hevy English timestamps, quoted fields and canonical units")
  func hevy() throws {
    let text = "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps\nPush,\"1 Nov 2026, 10:00\",\"1 Nov 2026, 11:00\",\"Press, seated\",0,warmup,20,10\n"
    let result = try WorkoutCSVImport.preview(text, strongUnit: .pounds)
    #expect(result.source == "Hevy")
    #expect(result.sessions[0].sets[0].exercise == "Press, seated")
    #expect(result.sessions[0].sets[0].weightKg == 20)
    #expect(result.sessions[0].sets[0].isWarmup)
  }

  @Test("Hevy file with both weight columns: each row reads the one it filled, in its own unit")
  func hevyBothWeightColumns() throws {
    let header = "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,weight_lbs,reps"
    let text = [header,
      "Push,\"1 Nov 2026, 10:00\",\"1 Nov 2026, 11:00\",Press,0,normal,,225,8",
      "Push,\"1 Nov 2026, 10:00\",\"1 Nov 2026, 11:00\",Press,1,normal,100,,8"].joined(separator: "\n") + "\n"
    let sets = try WorkoutCSVImport.preview(text, strongUnit: .kilograms).sessions[0].sets
    #expect(sets.count == 2)
    #expect(sets[0].weightKg == WeightUnit.pounds.toKilograms(225))
    #expect(sets[1].weightKg == 100)
  }

  @Test("A Hevy row that fills both weight columns is refused, because its unit is unclear")
  func hevyBothWeightColumnsFilled() {
    let text = "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,weight_lbs,reps\n"
      + "Push,\"1 Nov 2026, 10:00\",\"1 Nov 2026, 11:00\",Press,0,normal,100,225,8\n"
    #expect(throws: WorkoutImportError.self) {
      try WorkoutCSVImport.preview(text, strongUnit: .kilograms)
    }
  }

  @Test("Padded reps, weight and RPE cells read as their values")
  func paddedNumericCells() throws {
    let text = "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps,rpe\n"
      + "Push,\"1 Nov 2026, 10:00\",\"1 Nov 2026, 11:00\",Press,0,normal,\" 100 \",\" 8 \",\" 8.5 \"\n"
    let set = try #require(try WorkoutCSVImport.preview(text, strongUnit: .kilograms).sessions.first?.sets.first)
    #expect(set.weightKg == 100)
    #expect(set.reps == 8)
    #expect(set.rpe == 8.5)
  }

  @Test("Padded external weight units and warm-up markers retain their meaning")
  func paddedUnitAndWarmupMarkers() throws {
    let input = """
      Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Weight Unit,Reps,set_type
      2026-11-01 10:00:00,Push,1h,Press," W "," 110 "," lb ",8,
      2026-11-01 10:00:00,Push,1h,Press,1,50," kg ",8," Warmup "
      2026-11-01 10:00:00,Push,1h,Press,2,60," kg ",8,normal
      """
    let preview = try WorkoutCSVImport.preview(input, strongUnit: .kilograms)
    let sets = try #require(preview.sessions.first?.sets)
    #expect(sets.map(\.weightKg) == [WeightUnit.pounds.toKilograms(110), 50, 60])
    #expect(sets.map(\.isWarmup) == [true, true, false])
  }

  @Test("Invalid rows fail before persistence", arguments: ["nan", "inf", "-1", ""])
  func invalidWeight(_ weight: String) {
    #expect(throws: WorkoutImportError.self) {
      try WorkoutCSVImport.preview(csv.replacingOccurrences(of: ",100,", with: ",\(weight),"), strongUnit: .kilograms)
    }
  }

  @Test("A rejected set rolls back the whole file, and retry succeeds")
  func atomic() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
    try await db.write { db in
      try db.execute(sql: "CREATE TRIGGER failImport BEFORE INSERT ON loggedSets WHEN NEW.reps = 7 BEGIN SELECT RAISE(ABORT, 'full'); END")
    }
    await #expect(throws: (any Error).self) { try await store.importWorkouts(preview) }
    let counts = try await db.read { db in
      try ["exercises", "sessions", "loggedSets", "deviceImportBatches"].map {
        try Int.fetchOne(db, sql: "SELECT count(*) FROM \($0)")!
      }
    }
    #expect(counts == [0, 0, 0, 0])
    try await db.write { try $0.execute(sql: "DROP TRIGGER failImport") }
    #expect(try await store.importWorkouts(preview) == 2)
  }

  @Test("CSV, JSON and SQLite exports contain committed data and remain independent")
  func exports() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
    _ = try await store.importWorkouts(preview)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    for format in DataTransferStore.Format.allCases {
      let url = try await store.export(format, directory: folder)
      #expect(FileManager.default.fileExists(atPath: url.path))
      switch format {
      case .csv:
        let rows = try CSVDocument.decode(String(contentsOf: url, encoding: .utf8))
        #expect(rows.count == 3)
        #expect(rows[0].contains("machineID"))
      case .json:
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let tables = try #require(object["tables"] as? [String: [[String: Any]]])
        #expect(tables["loggedSets"]?.count == 2)
        #expect(tables["exercises"]?.count == 1)
        #expect(tables["deviceImportBatches"]?.count == 1)
      case .sqlite:
        let copy = try DatabaseQueue(path: url.path)
        #expect(try await copy.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM loggedSets") } == 2)
        #expect(try await copy.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") } == "ok")
      }
    }
    let first = try await store.export(.json, directory: folder)
    let second = try await store.export(.json, directory: folder)
    #expect(first != second)
    #expect(try Data(contentsOf: first) == Data(contentsOf: second))
  }

  // MARK: - The replay ledger

  /// Strong and Hevy re-export the whole history each time, so storing each file grew the
  /// database, and every JSON and SQLite export, by up to 20 MB per catch-up import. A digest is
  /// enough to recognise the same file again.
  @Test("An import keeps a digest of the file, not a copy of it")
  func ledgerKeepsDigest() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
    _ = try await store.importWorkouts(preview)
    let ledger: Row? = try await db.read { db in
      try Row.fetchOne(db, sql: "SELECT sourceCSV, sourceDigest, byteCount FROM deviceImportBatches")
    }
    let row = try #require(ledger)
    #expect(row["sourceCSV"] as String == "")
    #expect(row["sourceDigest"] as String == SHA256Digest.hex(of: Data(csv.utf8)))
    #expect(row["byteCount"] as Int == csv.utf8.count)
    await #expect(throws: WorkoutImportError.alreadyImported) { try await store.importWorkouts(preview) }

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    for format in [DataTransferStore.Format.json, .sqlite] {
      let exported = try Data(contentsOf: try await store.export(format, directory: folder))
      #expect(exported.range(of: Data("Date,Workout Name,Duration".utf8)) == nil, "\(format)")
    }
  }

  /// Files imported before the ledger kept digests are still recognised, and their copies freed.
  @Test("Upgrading replaces stored files with their digests")
  func ledgerUpgrade() async throws {
    let db = try DatabaseQueue()
    try HardsetMigrations.migrator().migrate(db, upTo: "v9_progressionOrder")
    try await db.write { db in
      try db.execute(sql: "INSERT INTO deviceImportBatches(id, sourceCSV) VALUES (?, ?)",
        arguments: [UUID().uuidString.lowercased(), self.csv])
    }
    try HardsetMigrations.migrator().migrate(db)
    let ledger: Row? = try await db.read { db in
      try Row.fetchOne(db, sql: "SELECT sourceCSV, sourceDigest, byteCount FROM deviceImportBatches")
    }
    let row = try #require(ledger)
    #expect(row["sourceCSV"] as String == "")
    #expect(row["sourceDigest"] as String == SHA256Digest.hex(of: Data(csv.utf8)))
    #expect(row["byteCount"] as Int == csv.utf8.count)
  }

  /// Each export is its own folder, and a SQLite export is a whole copy of the database. Folders an
  /// earlier export left behind are removed once no share sheet can still be reading them.
  @Test("An export removes stale folders from earlier exports and nothing else")
  func staleExportsRemoved() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let now = Date()
    let stale = try await store.export(.csv, directory: folder, madeAt: now)
    let staleFolder = stale.deletingLastPathComponent()
    try FileManager.default.setAttributes(
      [.modificationDate: now.addingTimeInterval(-2 * 3600)], ofItemAtPath: staleFolder.path)
    let recent = try await store.export(.csv, directory: folder, madeAt: now)
    let unrelated = folder.appendingPathComponent("Keep me", isDirectory: true)
    try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
    try FileManager.default.setAttributes(
      [.modificationDate: now.addingTimeInterval(-2 * 3600)], ofItemAtPath: unrelated.path)

    let latest = try await store.export(.json, directory: folder, madeAt: now)
    #expect(!FileManager.default.fileExists(atPath: staleFolder.path))
    #expect(FileManager.default.fileExists(atPath: recent.path))
    #expect(FileManager.default.fileExists(atPath: latest.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
  }

  @Test("The digest is SHA-256")
  func digestVectors() {
    #expect(SHA256Digest.hex(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(SHA256Digest.hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(SHA256Digest.hex(of: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
      == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    #expect(SHA256Digest.hex(of: Data(("abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmno"
      + "ijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu").utf8))
      == "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1")
    // Many blocks. A million bytes is the standard vector, but too slow for an unoptimised build
    // running beside timing-sensitive suites.
    #expect(SHA256Digest.hex(of: Data(repeating: UInt8(ascii: "a"), count: 1000))
      == "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
  }

  // MARK: - Overlapping exports

  /// Strong and Hevy export the whole history every time, so a later file repeats every workout
  /// an earlier one carried. Each workout already imported from the same app is skipped; only the
  /// new ones are written.
  @Test("A newer export imports only the workouts not already imported")
  func overlappingExport() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let utc = TimeZone(secondsFromGMT: 0)!
    _ = try await store.importWorkouts(try WorkoutCSVImport.preview(csv, strongUnit: .kilograms, timeZone: utc))
    // A native workout at the same instant and title is the lifter's own, not an import.
    try await db.write { db in
      try Session.insert {
        Session.Draft(id: UUID(), title: "Legs", startedAt: Date(timeIntervalSince1970: 1_793_728_800),
          finishedAt: Date(timeIntervalSince1970: 1_793_732_400))
      }.execute(db)
    }
    let newer = csv
      + "2026-11-03 18:00:00,Legs,1h,Squat,1,140,5,,\n2026-11-03 18:00:00,Legs,1h,Squat,2,140,5,,\n"
      + "2026-11-05 10:00:00,Push,1h,Press,1,105,8,,\n"
    let preview = try WorkoutCSVImport.preview(newer, strongUnit: .kilograms, timeZone: utc)
    #expect(try await store.alreadyImportedWorkoutCount(in: preview) == 1)

    let result = try await store.commit(preview)
    #expect(result == WorkoutImportResult(importedWorkouts: 2, importedSets: 3, skippedWorkouts: 1))
    let counts = try await db.read { db in
      (try Session.fetchCount(db), try LoggedSet.fetchCount(db),
       try Int.fetchOne(db, sql: "SELECT count(*) FROM deviceImportBatches")!,
       try Exercise.fetchAll(db).map(\.name).sorted())
    }
    #expect(counts.0 == 4)
    #expect(counts.1 == 5)
    #expect(counts.2 == 2)
    // The second file's presses join the first file's imported movement instead of starting a
    // second one with the same name, so imported history is not split in two.
    #expect(counts.3 == ["Press (Imported • Strong)", "Squat (Imported • Strong)"])
  }

  /// Strong's dates carry no offset, so they were read in the zone the phone was in. After a move
  /// from New York to London the same wall-clock dates parse to instants five hours apart, which
  /// must not make every earlier workout look new. Each import records its zone in its notes.
  @Test("A newer export read in another time zone skips the workouts already imported")
  func reimportAfterTimeZoneChange() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let london = try #require(TimeZone(identifier: "Europe/London"))
    _ = try await store.importWorkouts(try WorkoutCSVImport.preview(csv, strongUnit: .kilograms, timeZone: newYork))
    let newer = csv + "2026-11-05 10:00:00,Push,1h,Press,1,105,8,,\n"
    let preview = try WorkoutCSVImport.preview(newer, strongUnit: .kilograms, timeZone: london)
    #expect(try await store.alreadyImportedWorkoutCount(in: preview) == 1)
    let result = try await store.commit(preview)
    #expect(result == WorkoutImportResult(importedWorkouts: 1, importedSets: 1, skippedWorkouts: 1))
    #expect(try await db.read { try Session.fetchCount($0) } == 2)

    // An export whose dates carry an offset is the same instant in any zone.
    let offsetCSV = csv.replacingOccurrences(of: "2026-11-01 10:00:00", with: "2026-11-01T15:00:00Z")
    let other = try database()
    let otherStore = DataTransferStore(database: other)
    _ = try await otherStore.importWorkouts(try WorkoutCSVImport.preview(offsetCSV, strongUnit: .kilograms, timeZone: newYork))
    let again = try WorkoutCSVImport.preview(offsetCSV + "\n", strongUnit: .kilograms, timeZone: london)
    #expect(try await otherStore.alreadyImportedWorkoutCount(in: again) == 1)
  }

  /// A row stamped inside the spring-forward gap names a wall time that did not exist locally. It
  /// must not fail the whole file.
  @Test("A wall time inside a daylight-saving gap is read rather than failing the file")
  func daylightSavingGap() throws {
    let newYork = try #require(TimeZone(identifier: "America/New_York"))
    let text = csv.replacingOccurrences(of: "2026-11-01 10:00:00", with: "2024-03-10 02:30:00")
    let preview = try WorkoutCSVImport.preview(text, strongUnit: .kilograms, timeZone: newYork)
    let start = preview.sessions[0].startedAt
    // 02:30 does not exist that night; the instant lands in the hour around it, not a day away.
    let gapStart = Date(timeIntervalSince1970: 1_710_054_000)  // 2024-03-10 07:00 UTC
    #expect(abs(start.timeIntervalSince(gapStart)) <= 3600)
    // Invalid dates are still refused.
    let invalid = csv.replacingOccurrences(of: "2026-11-01 10:00:00", with: "2026-02-30 10:00:00")
    #expect(throws: WorkoutImportError.self) {
      try WorkoutCSVImport.preview(invalid, strongUnit: .kilograms, timeZone: newYork)
    }
  }

  /// Formatters are built once per preview, not once per date per format. Three years of Strong
  /// history is around fifteen thousand rows; Hevy parses two dates per row. A year of it keeps
  /// this test light beside timing-sensitive suites.
  @Test("A long export previews quickly")
  func largePreviewIsFast() throws {
    var strong = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,RPE,Notes\n"
    var hevy = "title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps\n"
    let day = 86_400.0
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    let workouts = (0..<300).map { Date(timeIntervalSince1970: 1_600_000_000 + Double($0) * day) }
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let strongDates = workouts.map(formatter.string(from:))
    formatter.dateFormat = "d MMM yyyy, HH:mm"
    let hevyStarts = workouts.map(formatter.string(from:))
    let hevyEnds = workouts.map { formatter.string(from: $0.addingTimeInterval(3600)) }
    for row in 0..<4_500 {
      let workout = row / 15
      strong += "\(strongDates[workout]),Push,1h,Press,\(row % 15 + 1),100,8,,\n"
      hevy += "Push,\"\(hevyStarts[workout])\",\"\(hevyEnds[workout])\",Press,\(row % 15),normal,100,8\n"
    }
    let utc = TimeZone(secondsFromGMT: 0)!
    let began = Date()
    let strongPreview = try WorkoutCSVImport.preview(strong, strongUnit: .kilograms, timeZone: utc)
    let hevyPreview = try WorkoutCSVImport.preview(hevy, strongUnit: .kilograms, timeZone: utc)
    let elapsed = Date().timeIntervalSince(began)
    #expect(strongPreview.sessions.count == 300)
    #expect(hevyPreview.setCount == 4_500)
    // Building formatters per cell took 41 s here for fifteen thousand rows of each format.
    #expect(elapsed < 2.5, "Preview took \(elapsed) s")
  }

  @Test("A different file holding only imported workouts writes nothing")
  func nothingNew() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.importWorkouts(try WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    // Same workout, re-exported with Windows line endings: a different file, the same history.
    let again = try WorkoutCSVImport.preview(csv.replacingOccurrences(of: "\n", with: "\r\n"), strongUnit: .kilograms)
    #expect(try await store.commit(again) == WorkoutImportResult(importedWorkouts: 0, importedSets: 0, skippedWorkouts: 1))
    let counts = try await db.read { db in
      (try LoggedSet.fetchCount(db), try Int.fetchOne(db, sql: "SELECT count(*) FROM deviceImportBatches")!)
    }
    #expect(counts.0 == 2)
    // Nothing was imported from it, so it is not retained as an import.
    #expect(counts.1 == 1)
  }

  // MARK: - Rows that are not loaded strength sets

  /// Planks, cardio and unweighted sets carry no load × reps to record. In the lenient mode the
  /// preview lists them by row and leaves them out; nothing is invented for them.
  @Test("Timed, distance and unloaded rows are listed and left out, not fatal")
  func skippedRows() throws {
    let text = """
      Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes
      2026-11-01 10:00:00,Push,1h,Press,1,100,8,0,0,
      2026-11-01 10:00:00,Push,1h,Plank,1,0,0,0,60,
      2026-11-01 10:00:00,Push,1h,Pull-up,1,,10,,,
      2026-11-01 10:00:00,Push,1h,Run,1,,,5,1200,

      """
    #expect(throws: WorkoutImportError.self) { try WorkoutCSVImport.preview(text, strongUnit: .kilograms) }
    let preview = try WorkoutCSVImport.preview(text, strongUnit: .kilograms, skippingUnsupportedRows: true)
    #expect(preview.setCount == 1)
    #expect(preview.sessions[0].sets.map(\.exercise) == ["Press"])
    #expect(preview.skipped == [
      .init(line: 3, reason: .noReps), .init(line: 4, reason: .noLoad), .init(line: 5, reason: .noReps),
    ])
  }

  @Test("Malformed rows still stop a lenient preview", arguments: ["nan", "-1", "inf"])
  func lenientStillRejectsMalformed(_ weight: String) {
    #expect(throws: WorkoutImportError.self) {
      try WorkoutCSVImport.preview(csv.replacingOccurrences(of: ",100,", with: ",\(weight),"),
        strongUnit: .kilograms, skippingUnsupportedRows: true)
    }
  }

  @Test("A file with no loaded strength sets says so")
  func onlyUnsupportedRows() {
    let text = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Seconds\n2026-11-01 10:00:00,Core,10m,Plank,1,0,0,60\n"
    #expect(throws: WorkoutImportError.noSupportedSets(skipped: 1)) {
      try WorkoutCSVImport.preview(text, strongUnit: .kilograms, skippingUnsupportedRows: true)
    }
  }

  /// Comma-decimal locales export with semicolons, so "82,5" is a number only in such a file.
  @Test("Comma decimals are read from semicolon files only")
  func commaDecimals() throws {
    let semicolon = "Date;Workout Name;Duration;Exercise Name;Set Order;Weight;Reps;RPE\n2026-11-01 10:00:00;Push;1h;Press;1;82,5;8;7,5\n"
    let set = try WorkoutCSVImport.preview(semicolon, strongUnit: .kilograms).sessions[0].sets[0]
    #expect(set.weightKg == 82.5)
    #expect(set.rpe == 7.5)
    let comma = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n2026-11-01 10:00:00,Push,1h,Press,1,\"82,5\",8\n"
    #expect(throws: WorkoutImportError.self) { try WorkoutCSVImport.preview(comma, strongUnit: .kilograms) }
  }

  // MARK: - Export naming

  @Test("Exports are named by the day they were made")
  func exportName() async throws {
    let store = DataTransferStore(database: try database())
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    // 23:30 UTC on 1 November is already 2 November in Auckland.
    let instant = Date(timeIntervalSince1970: 1_793_575_800)
    let utc = try await store.export(.csv, directory: folder, madeAt: instant, timeZone: TimeZone(secondsFromGMT: 0)!)
    #expect(utc.lastPathComponent == "Hardset-2026-11-01.csv")
    let auckland = try await store.export(.sqlite, directory: folder, madeAt: instant,
      timeZone: TimeZone(identifier: "Pacific/Auckland")!)
    #expect(auckland.lastPathComponent == "Hardset-2026-11-02.sqlite")
  }

  // MARK: - Corrections and order

  @Test("Each new import records exact session, plan and set identities for an honest undo")
  func newImportRecordsItsRows() async throws {
    let db = try database()
    _ = try await DataTransferStore(database: db).commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    try await db.read { db in
      let batch = try #require(try Row.fetchOne(db, sql: "SELECT undoRows, undoOrder FROM deviceImportBatches"))
      let json: String = batch["undoRows"]
      let rows = try JSONDecoder().decode([String: [UUID]].self, from: Data(json.utf8))
      #expect(Set(rows["sessions"] ?? []) == Set(try Session.fetchAll(db).map(\.id)))
      #expect(Set(rows["plans"] ?? []) == Set(try SessionExercise.fetchAll(db).map(\.id)))
      #expect(Set(rows["sets"] ?? []) == Set(try LoggedSet.fetchAll(db).map(\.id)))
      #expect((batch["undoOrder"] as Int) == 1)
    }
  }

  @Test("Undoing a wrong-unit import allows the same CSV to be imported with the correct unit")
  func undoRepairsWrongUnitImport() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let wrong = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
    _ = try await store.commit(wrong)
    let corrected = try WorkoutCSVImport.preview(csv, strongUnit: .pounds)
    await #expect(throws: WorkoutImportError.alreadyImported) { try await store.commit(corrected) }
    let undo = try #require(try await store.lastImportUndo())
    #expect(undo.sessionCount == 1 && undo.setCount == 2)
    #expect(undo.confirmationMessage.contains("1 session and 2 sets"))
    try await store.undoLastImport(undo)
    #expect(try await db.read { try Session.fetchAll($0).isEmpty })
    #expect(try await db.read { try LoggedSet.fetchAll($0).isEmpty })
    #expect(try await store.lastImportUndo() == nil)
    #expect(try await store.commit(corrected).importedSets == 2)
    #expect(try await db.read { try LoggedSet.fetchAll($0).allSatisfy {
      abs($0.weightKg - WeightUnit.pounds.toKilograms(100)) < 0.00001
    } })
    #expect(try await db.read { try Exercise.fetchAll($0).count } == 1)
  }

  @Test("Undo removes only newly created workouts, preserving skipped imports and native history")
  func undoPreservesEarlierAndNativeWorkouts() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let native = UUID()
    try await db.write { db in
      let exercise = try #require(try Exercise.fetchAll(db).first)
      try Session.insert { Session.Draft(id: native, title: "Native") }.execute(db)
      try LoggedSet.insert { LoggedSet.Draft(id: UUID(), sessionID: native, exerciseID: exercise.id,
        weightKg: 80, reps: 5, completedAt: Date()) }.execute(db)
    }
    let original = try await db.read { db in
      (Set(try Session.fetchAll(db).map(\.id)), Set(try LoggedSet.fetchAll(db).map(\.id)),
        Set(try SessionExercise.fetchAll(db).map(\.id)))
    }
    let additional = csv.split(separator: "\n").dropFirst().joined(separator: "\n")
      .replacingOccurrences(of: "2026-11-01", with: "2026-11-08")
    let result = try await store.commit(WorkoutCSVImport.preview(csv + additional, strongUnit: .kilograms))
    #expect(result.importedWorkouts == 1 && result.skippedWorkouts == 1)
    let undo = try #require(try await store.lastImportUndo())
    #expect(undo.sessionCount == 1 && undo.setCount == 2)
    try await store.undoLastImport(undo)
    try await db.read { db in
      let sessions = Set(try Session.fetchAll(db).map(\.id))
      let sets = Set(try LoggedSet.fetchAll(db).map(\.id))
      let plans = Set(try SessionExercise.fetchAll(db).map(\.id))
      #expect(sessions == original.0)
      #expect(sets == original.1)
      #expect(plans == original.2)
    }
    #expect(try await store.lastImportUndo()?.setCount == 2)
  }

  @Test("A restore that adds workouts with no sets is undone by its own batch, never an older one")
  func undoOfSetlessRestoreLeavesEarlierImport() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let earlier = Set(try await db.read { try Session.fetchAll($0).map(\.id) })
    // A finished workout with no sets, as another phone's export can hold.
    let source = try RestoreFixture.freshInstall()
    try await source.write { db in
      try Session.insert {
        Session.Draft(id: UUID(), title: "Empty", startedAt: Date(timeIntervalSince1970: 1_800_000_000),
          finishedAt: Date(timeIntervalSince1970: 1_800_003_600))
      }.execute(db)
    }
    let json = try await RestoreFixture.exportJSON(source)
    let result = try await store.commit(WorkoutCSVImport.preview(json, strongUnit: .kilograms))
    #expect(result.importedWorkouts == 1 && result.importedSets == 0)

    let undo = try #require(try await store.lastImportUndo())
    #expect(undo.sessionCount == 1 && undo.setCount == 0)
    try await store.undoLastImport(undo)
    #expect(Set(try await db.read { try Session.fetchAll($0).map(\.id) }) == earlier)
    #expect(try await store.lastImportUndo()?.sessionCount == earlier.count)
  }

  @Test("A confirmation cannot undo a newer import or silently change its deletion counts")
  func staleUndoConfirmationIsRejected() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let first = try #require(try await store.lastImportUndo())
    _ = try await store.commit(WorkoutCSVImport.preview(
      csv.replacingOccurrences(of: "2026-11-01", with: "2026-11-08"), strongUnit: .kilograms))
    await #expect(throws: WorkoutImportUndoError.changed) { try await store.undoLastImport(first) }
    let second = try #require(try await store.lastImportUndo())
    try await db.write { db in
      let json = try #require(try String.fetchOne(db,
        sql: "SELECT undoRows FROM deviceImportBatches WHERE id = ?", arguments: [second.id.uuidString.lowercased()]))
      let ids = try JSONDecoder().decode([String: [UUID]].self, from: Data(json.utf8))
      let set = try #require(ids["sets"]?.first)
      try db.execute(sql: "DELETE FROM loggedSets WHERE id = ?", arguments: [set.uuidString.lowercased()])
    }
    await #expect(throws: WorkoutImportUndoError.changed) { try await store.undoLastImport(second) }
    let remaining = try #require(try await store.lastImportUndo())
    #expect(remaining.setCount == 1)
    try await store.undoLastImport(remaining)
    #expect(try await db.read { try Session.fetchAll($0).count } == 1)
  }

  @Test("A partial reimport retains the original identities of its surviving workouts")
  func partialReimportPreservesEarlierUndoIdentities() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let additional = csv.split(separator: "\n").dropFirst().joined(separator: "\n")
      .replacingOccurrences(of: "2026-11-01", with: "2026-11-08")
    let preview = try WorkoutCSVImport.preview(csv + additional, strongUnit: .kilograms)
    _ = try await store.commit(preview)
    try await db.write { db in
      let session = try #require(try Session.fetchAll(db).first)
      try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [session.id.uuidString.lowercased()])
    }
    let result = try await store.commit(preview)
    #expect(result.importedWorkouts == 1 && result.skippedWorkouts == 1)
    try await store.undoLastImport(try #require(try await store.lastImportUndo()))
    let earlier = try #require(try await store.lastImportUndo())
    #expect(earlier.sessionCount == 1 && earlier.setCount == 2)
    try await store.undoLastImport(earlier)
    #expect(try await db.read { try Session.fetchAll($0).isEmpty })
  }

  @Test("Later sets or plan rows are never removed by an import undo", arguments: [false, true])
  func undoRefusesLaterAdditions(plan: Bool) async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let undo = try #require(try await store.lastImportUndo())
    try await db.write { db in
      let session = try #require(try Session.fetchAll(db).first)
      let exercise = try #require(try Exercise.fetchAll(db).first)
      if plan {
        try SessionExercise.insert { SessionExercise.Draft(id: UUID(), sessionID: session.id,
          exerciseID: exercise.id, position: 9) }.execute(db)
      } else {
        try LoggedSet.insert { LoggedSet.Draft(id: UUID(), sessionID: session.id, exerciseID: exercise.id,
          weightKg: 60, reps: 10, completedAt: Date()) }.execute(db)
      }
    }
    await #expect(throws: WorkoutImportUndoError.containsLaterChanges) { try await store.undoLastImport(undo) }
    await #expect(throws: WorkoutImportUndoError.containsLaterChanges) { try await store.lastImportUndo() }
    #expect(try await db.read { try Session.fetchAll($0).count } == 1)
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == (plan ? 2 : 3))
    #expect(try await db.read { try SessionExercise.fetchAll($0).count } == (plan ? 2 : 1))
  }

  @Test("Moving an imported row into another workout prevents an undo from deleting it")
  func movedImportRowsAreProtected() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let undo = try #require(try await store.lastImportUndo())
    try await db.write { db in
      let native = UUID()
      let set = try #require(try LoggedSet.fetchAll(db).first)
      try Session.insert { Session.Draft(id: native, title: "Native") }.execute(db)
      try db.execute(sql: "UPDATE loggedSets SET sessionID = ? WHERE id = ?",
        arguments: [native.uuidString.lowercased(), set.id.uuidString.lowercased()])
    }
    await #expect(throws: WorkoutImportUndoError.containsLaterChanges) { try await store.undoLastImport(undo) }
    #expect(try await db.read { try Session.fetchAll($0).count } == 2)
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 2)
  }

  @Test("A damaged undo ledger never falls back to guessing row identities")
  func corruptUndoLedgerIsRefused() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let undo = try #require(try await store.lastImportUndo())
    try await db.write { try $0.execute(sql: "UPDATE deviceImportBatches SET undoRows = '{}'") }
    await #expect(throws: WorkoutImportUndoError.unidentified) { try await store.undoLastImport(undo) }
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 2)
  }

  @Test("A failed undo rolls back every deletion and retains its replay ledger")
  func failedUndoRollsBack() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    let undo = try #require(try await store.lastImportUndo())
    try await db.write { db in
      try db.execute(sql: """
        CREATE TEMP TRIGGER reject_import_undo BEFORE DELETE ON loggedSets BEGIN
          SELECT RAISE(ABORT, 'injected undo failure');
        END
        """)
    }
    await #expect(throws: (any Error).self) { try await store.undoLastImport(undo) }
    #expect(try await store.lastImportUndo() == undo)
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 2)
    #expect(try await db.read { try SessionExercise.fetchAll($0).count } == 1)
    try await db.write { try $0.execute(sql: "DROP TRIGGER reject_import_undo") }
    try await store.undoLastImport(undo)
    #expect(try await store.lastImportUndo() == nil)
  }

  @Test("The upgrade preserves legacy imports without inventing undo identities")
  func legacyImportsAreNotBackfilled() async throws {
    let db = try DatabaseQueue()
    try HardsetMigrations.migrator().migrate(db, upTo: "v12_finishedWorkoutLookup")
    let legacy = UUID()
    try await db.write { db in
      try db.execute(sql: "INSERT INTO deviceImportBatches(id, sourceCSV, sourceDigest, byteCount) VALUES (?, '', 'legacy', 10)",
        arguments: [legacy.uuidString.lowercased()])
      try Session.insert { Session.Draft(id: legacy, title: "Legacy import",
        notes: "Imported from Strong", startedAt: .distantPast, finishedAt: .distantPast) }.execute(db)
    }
    try HardsetMigrations.migrator().migrate(db)
    let store = DataTransferStore(database: db)
    #expect(try await store.lastImportUndo() == nil)
    try await db.read { db in
      let row = try #require(try Row.fetchOne(db, sql: "SELECT * FROM deviceImportBatches"))
      #expect((row["sourceDigest"] as String) == "legacy")
      #expect((row["undoRows"] as String?) == nil)
      #expect((row["undoOrder"] as Int?) == nil)
    }
    _ = try await store.commit(WorkoutCSVImport.preview(csv, strongUnit: .kilograms))
    try await store.undoLastImport(try #require(try await store.lastImportUndo()))
    #expect(try await db.read { try Session.fetchAll($0).map(\.id) } == [legacy])
    #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM deviceImportBatches") } == 1)
  }

  @Test("Import undo selects rows through indexes, even when the identity list exceeds SQL bind limits")
  func undoQueriesUseIndexes() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let large = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n"
      + (1...1100).map { "2026-11-01 10:00:00,Push,1h,Press,\($0),100,8" }.joined(separator: "\n")
    _ = try await store.commit(WorkoutCSVImport.preview(large, strongUnit: .kilograms))
    let queries: [(String, String)] = [
      ("deviceImportBatches", "SELECT id, undoRows FROM deviceImportBatches WHERE undoOrder IS NOT NULL ORDER BY undoOrder DESC LIMIT 1"),
      ("deviceImportBatches", "SELECT id, undoRows FROM deviceImportBatches WHERE sourceDigest = ? AND byteCount = 10"),
      ("sessions", "SELECT id FROM sessions WHERE id IN (SELECT value FROM json_each(?))"),
      ("loggedSets", "SELECT id, sessionID FROM loggedSets WHERE id IN (SELECT value FROM json_each(?))"),
      ("sessionExercises", "SELECT id, sessionID FROM sessionExercises WHERE id IN (SELECT value FROM json_each(?))"),
      ("loggedSets", "SELECT id FROM loggedSets WHERE sessionID IN (SELECT value FROM json_each(?))"),
      ("sessionExercises", "SELECT id FROM sessionExercises WHERE sessionID IN (SELECT value FROM json_each(?))"),
      ("sessions", "DELETE FROM sessions WHERE id IN (SELECT value FROM json_each(?))"),
    ]
    try await db.read { db in
      for (table, sql) in queries {
        let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: sql.contains("?") ? ["[]"] : [])
          .map { $0["detail"] as String }.joined(separator: "; ")
        #expect(plan.contains("SEARCH \(table) USING"), Comment(rawValue: plan))
        #expect(!plan.contains("TEMP B-TREE"), Comment(rawValue: plan))
      }
    }
    let undo = try #require(try await store.lastImportUndo())
    #expect(undo.setCount == 1100)
    try await store.undoLastImport(undo)
    #expect(try await db.read { try LoggedSet.fetchAll($0).isEmpty })
  }

  /// Deleting an import's workouts in History and choosing the same file again imports it again,
  /// rather than refusing a file whose workouts are no longer anywhere in the app.
  @Test("The same file imports again after its workouts were deleted")
  func reimportAfterDeletion() async throws {
    let db = try database()
    let store = DataTransferStore(database: db)
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
    _ = try await store.importWorkouts(preview)
    await #expect(throws: WorkoutImportError.alreadyImported) { try await store.importWorkouts(preview) }
    try await db.write { db in
      try db.execute(sql: "DELETE FROM loggedSets; DELETE FROM sessionExercises; DELETE FROM sessions")
    }
    #expect(try await store.importWorkouts(preview) == 2)
    #expect(try await db.read { try LoggedSet.fetchAll($0).count } == 2)
    #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM deviceImportBatches") } == 1)
  }

  /// Sets leave in the order they were performed. Ordering by the per-movement set number first
  /// interleaved movements: a workout done Press, Press, Row exported as Press 1, Row 1, Press 2.
  @Test("CSV export lists sets in the order they were performed")
  func exportOrder() async throws {
    let db = try database()
    let session = UUID()
    let press = UUID()
    let row = UUID()
    let start = Date(timeIntervalSince1970: 1_000_000)
    try await db.write { db in
      try Exercise.insert { Exercise.Draft(id: press, name: "Press") }.execute(db)
      try Exercise.insert { Exercise.Draft(id: row, name: "Row") }.execute(db)
      try Session.insert {
        Session.Draft(id: session, startedAt: start, finishedAt: start.addingTimeInterval(3600))
      }.execute(db)
      for (exercise, ordinal, minute) in [(press, 1, 1), (press, 2, 5), (row, 1, 9)] {
        try LoggedSet.insert {
          LoggedSet.Draft(sessionID: session, exerciseID: exercise, setOrdinal: ordinal, weightKg: 50,
            reps: 8, completedAt: start.addingTimeInterval(Double(minute) * 60))
        }.execute(db)
      }
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = try await DataTransferStore(database: db).export(.csv, directory: folder)
    let rows = try CSVDocument.decode(String(contentsOf: url, encoding: .utf8))
    let name = try #require(rows.first?.firstIndex(of: "exerciseName"))
    let ordinal = try #require(rows.first?.firstIndex(of: "setOrdinal"))
    #expect(rows.dropFirst().map { "\($0[name]) \($0[ordinal])" } == ["Press 1", "Press 2", "Row 1"])
  }
}
