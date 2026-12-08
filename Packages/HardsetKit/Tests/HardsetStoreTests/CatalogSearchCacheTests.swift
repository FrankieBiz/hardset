import Foundation
import GRDB
import HardsetCore
import SQLiteData
import Testing

@testable import HardsetStore

/// The picker searches on every pause in typing. Reading and decoding every `exercises` row for each
/// of those searches was the cost; the decoded list is now kept until the table changes. These tests
/// hold both halves of that: a repeated search reads nothing, and every kind of write to the table
/// (the seeder's own, another store's, a failed one, an import) is noticed by the next search, so the
/// list is never older than the database.
@Suite("Catalogue search keeps the decoded list and notices every change to the exercises table")
struct CatalogSearchCacheTests {
  let now = Date(timeIntervalSince1970: 7_600_000)

  private func migratedDatabase() throws -> any DatabaseWriter {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let queue = try DatabaseQueue(configuration: configuration)
    try HardsetMigrations.migrator().migrate(queue)
    return queue
  }

  private let legPress = CatalogExercise(
    id: "11111111-1111-5111-8111-111111111111",
    slug: "leg-press", name: "Leg Press", modality: .machine,
    primaryMuscle: .quadriceps,
    contributions: [.init(.quadriceps, role: .direct, certainty: .moderate, source: .anatomy)]
  )

  private let latPulldown = CatalogExercise(
    id: "22222222-2222-5222-8222-222222222222",
    slug: "lat-pulldown", name: "Lat Pulldown", modality: .cable,
    primaryMuscle: .lats,
    contributions: [.init(.lats, role: .direct, certainty: .moderate, source: .anatomy)]
  )

  /// A Strong export of one movement, one set on each of the given days.
  private func strongCSV(days: [String]) -> String {
    "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n"
      + days.map { "\($0) 10:00:00,Push,1h,Bench Press (Barbell),1,100,5\n" }.joined()
  }

  private func importCSV(_ database: any DatabaseWriter, _ csv: String) async throws {
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms, timeZone: utc)
    _ = try await DataTransferStore(database: database).commit(preview)
  }

  // MARK: - Hits

  @Test("A repeated search, with the same query or another, reads the table once")
  func repeatedSearchesReadOnce() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress, latPulldown], now: now)
    #expect(seeder.cacheLoadCount == 0)

    #expect(try seeder.search("leg").map(\.name) == ["Leg Press"])
    #expect(seeder.cacheLoadCount == 1)

    #expect(try seeder.search("leg").map(\.name) == ["Leg Press"])
    #expect(try seeder.search("pull").map(\.name) == ["Lat Pulldown"])
    #expect(try seeder.search("").count == 2)
    #expect(try seeder.selectableExercises().count == 2)
    #expect(seeder.cacheLoadCount == 1)
  }

  @Test("What the cache returns is what a fresh read returns")
  func cachedListEqualsAFreshRead() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress, latPulldown], now: now)
    _ = try seeder.createCustomExercise(
      named: "Hip adduction",
      attribution: CustomAttribution(primary: .adductors, modality: .machine), now: now)

    let first = try seeder.selectableExercises()
    let second = try seeder.selectableExercises()
    #expect(seeder.cacheLoadCount == 1)
    #expect(first == second)
    #expect(first == (try CatalogSeeder(database: database).selectableExercises()))
  }

  @Test("A seed that changes nothing writes nothing, so it keeps the cache")
  func idempotentSeedKeepsTheCache() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress, latPulldown], now: now)
    _ = try seeder.search("leg")

    #expect(try seeder.seed([legPress, latPulldown], now: now) == 0)
    _ = try seeder.search("leg")
    #expect(seeder.cacheLoadCount == 1)
  }

  @Test("A write to another table keeps the cache")
  func unrelatedWritesKeepTheCache() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress], now: now)
    _ = try seeder.search("leg")

    _ = try GymStore(database: database).createGym(name: "Iron Works", now: now)
    _ = try seeder.search("leg")
    #expect(seeder.cacheLoadCount == 1)
  }

  @Test("A write that is rolled back keeps the cache and is never shown")
  func rolledBackWriteKeepsTheCache() throws {
    struct Abandoned: Error {}
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress], now: now)
    _ = try seeder.search("")

    let attempted = Date(timeIntervalSince1970: 7_600_001)
    #expect(throws: Abandoned.self) {
      try database.write { db in
        try Exercise.insert {
          Exercise.Draft(
            id: UUID(), name: "Phantom curl", modality: "unknown", primaryMuscle: "unknown",
            secondaryMusclesJSON: "[]", createdAt: attempted)
        }.execute(db)
        throw Abandoned()
      }
    }

    #expect(try seeder.search("phantom").isEmpty)
    #expect(try seeder.search("").map(\.name) == ["Leg Press"])
    #expect(seeder.cacheLoadCount == 1)
  }

  // MARK: - Invalidation

  @Test("A movement the lifter creates is in the next search")
  func creatingInvalidates() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress], now: now)
    #expect(try seeder.search("adduction").isEmpty)
    #expect(seeder.cacheLoadCount == 1)

    let made = try seeder.createCustomExercise(named: "Hip adduction", now: now)

    #expect(try seeder.search("adduction").map(\.id) == [made.id])
    #expect(seeder.cacheLoadCount == 2)
    #expect(try seeder.search("adduction").map(\.id) == [made.id])
    #expect(seeder.cacheLoadCount == 2)
  }

  @Test("A movement the lifter retags or renames is read back under its new name and muscles")
  func retaggingInvalidates() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    let made = try seeder.createCustomExercise(named: "Lever row", now: now)
    #expect(try seeder.search("lever").first?.isUnattributed == true)

    let attribution = try #require(
      CustomAttribution(primary: .upperBack, secondary: [.rearDelts], modality: .machine))
    try seeder.updateCustomExercise(made.id, name: "Nautilus lever row", attribution: attribution)

    let found = try #require(try seeder.search("nautilus").first)
    #expect(found.id == made.id)
    #expect(found.primaryMuscle.storedValue == "upperBack")
    #expect(found.modality == .machine)
    #expect(try seeder.search("lever").map(\.name) == ["Nautilus lever row"])
    #expect(seeder.cacheLoadCount == 2)
  }

  @Test("A movement archived by another writer leaves the next search")
  func archivingInvalidates() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    let made = try seeder.createCustomExercise(named: "Hip adduction", now: now)
    #expect(try seeder.search("adduction").map(\.id) == [made.id])

    // Not through the seeder: the cache has to notice a write it did not make.
    try database.write { db in
      try Exercise.where { $0.id.eq(made.id.rawValue) }.update { $0.isArchived = #bind(true) }
        .execute(db)
    }

    #expect(try seeder.search("adduction").isEmpty)
    #expect(try seeder.selectableExercises().isEmpty)
    #expect(seeder.cacheLoadCount == 2)
  }

  @Test("A corrected catalogue name is in the next search")
  func reseedingChangedCatalogueInvalidates() throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    try seeder.seed([legPress], now: now)
    #expect(try seeder.search("plate loaded").isEmpty)

    let renamed = CatalogExercise(
      id: legPress.id, slug: legPress.slug, name: "Leg Press Plate Loaded",
      modality: legPress.modality, primaryMuscle: legPress.primaryMuscle,
      contributions: legPress.contributions)
    try seeder.seed([renamed], now: now)

    #expect(try seeder.search("plate loaded").map(\.name) == ["Leg Press Plate Loaded"])
    #expect(seeder.cacheLoadCount == 2)
  }

  @Test("A workout import changes the table, so the next search reads it again, and still hides it")
  func importInvalidatesButStaysHidden() async throws {
    let database = try migratedDatabase()
    let seeder = CatalogSeeder(database: database)
    let own = try seeder.createCustomExercise(named: "Pendulum squat", now: now)
    #expect(try seeder.search("bench").isEmpty)
    #expect(seeder.cacheLoadCount == 1)

    try await importCSV(database, strongCSV(days: ["2026-09-01"]))

    #expect(try seeder.search("bench").isEmpty)
    #expect(try seeder.selectableExercises().map(\.id) == [own.id])
    #expect(seeder.cacheLoadCount == 2)
    // The Library still lists what the picker hides: it is not served from this cache.
    #expect(try seeder.libraryExercises().contains { $0.isImported })
  }

  @Test("Each seeder notices a write another seeder made")
  func eachSeederNoticesTheOthersWrites() throws {
    let database = try migratedDatabase()
    let reader = CatalogSeeder(database: database)
    let writer = CatalogSeeder(database: database)
    #expect(try reader.search("adduction").isEmpty)

    let made = try writer.createCustomExercise(named: "Hip adduction", now: now)

    #expect(try reader.search("adduction").map(\.id) == [made.id])
  }

  // MARK: - Concurrency

  /// Counts successes from inside `concurrentPerform`, whose closure cannot capture a `Mutex`.
  private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var total: Int { lock.lock(); defer { lock.unlock() }; return count }
  }

  @Test("Searches racing creations settle on exactly what is stored")
  func racingReadsAndWritesLeaveNothingStale() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("hardset-catalog-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let pool = try DatabasePool(
      path: directory.appendingPathComponent("catalog.sqlite").path, configuration: configuration)
    try HardsetMigrations.migrator().migrate(pool)
    let seeder = CatalogSeeder(database: pool)
    let created = Tally()
    let stamp = now

    DispatchQueue.concurrentPerform(iterations: 48) { index in
      if index % 3 == 0 {
        if (try? seeder.createCustomExercise(named: "Movement \(index)", now: stamp)) != nil {
          created.add()
        }
      } else {
        _ = try? seeder.search("movement")
      }
    }

    let stored = try CatalogSeeder(database: pool).selectableExercises()
    #expect(created.total == 16)
    #expect(stored.count == created.total)
    #expect(try seeder.selectableExercises() == stored)
    #expect(try seeder.search("movement").count == stored.count)
  }
}
