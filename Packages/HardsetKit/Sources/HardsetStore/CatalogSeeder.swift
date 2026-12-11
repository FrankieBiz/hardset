import Foundation
import GRDB
import HardsetCore
import SQLiteData
import Synchronization

/// Writes the curated catalogue into the database, and answers queries against it.
///
/// Seeding is **idempotent by primary key**, which is the whole reason `CatalogExercise` carries
/// a fixed UUID literal. Two devices that both seed offline write identical rows and converge on
/// sync; there is no uniqueness constraint to lean on, because SQLiteData forbids `UNIQUE` on
/// anything but the primary key for synchronized tables.
///
/// It is also **non-destructive**. A user who renames or archives a curated movement keeps that
/// change: seeding refreshes only the fields the catalogue owns, and never resurrects something
/// the user archived. Re-running it on every launch is therefore safe and is the intended usage.
public nonisolated struct CatalogSeeder: Sendable {
  private let database: any DatabaseWriter
  /// The decoded picker list, shared by every copy of this value and kept until the `exercises`
  /// table changes. See `SelectableCatalogCache`.
  private let selectableCache = SelectableCatalogCache()

  public init(database: any DatabaseWriter) {
    self.database = database
  }

  /// How many times `selectableExercises` has actually read the table. A search served from the
  /// cache does not count, which is what the cache tests assert.
  var cacheLoadCount: Int { selectableCache.loadCount }

  /// Inserts anything missing and refreshes catalogue-owned fields on what exists.
  ///
  /// Returns the number of rows newly inserted, so a caller can tell a first launch from a
  /// subsequent one without guessing.
  @discardableResult
  public func seed(_ catalogue: [CatalogExercise] = ExerciseCatalog.v1, now: Date = Date()) throws
    -> Int
  {
    try database.write { db in try Self.seed(catalogue, now: now, in: db) }
  }

  /// The same atomic, idempotent seed while the caller suspends for database work.
  @discardableResult
  public func loadCatalog(_ catalogue: [CatalogExercise] = ExerciseCatalog.v1, now: Date = Date())
    async throws -> Int
  {
    try Task.checkCancellation()
    return try await database.write { db in try Self.seed(catalogue, now: now, in: db) }
  }

  private static func seed(_ catalogue: [CatalogExercise], now: Date, in db: Database) throws -> Int {
    var inserted = 0
    for entry in catalogue {
      guard let uuid = entry.uuid else {
        // A malformed literal is a programmer error, caught by `ExerciseCatalogTests`. Skipping is
        // still better than trapping in a user's launch path.
        continue
      }
      let existing = try Exercise.where { $0.id.eq(uuid) }.fetchOne(db)
      // The object grammar, always. The previous reader was a bare `[String]` decode, which
      // throws on the whole array for one non-string element and therefore returns []. A build
      // shipped with that reader would see every object-grammar row as "no muscles at all",
      // silently zeroing every indirect credit, permanently, for those installs.
      let attributionJSON = MuscleColumn.encode(entry.contributions)

      if let existing {
        // An UPDATE fires row triggers even when its values are identical. Skip it
        // when the catalogue-owned fields and merged name already match.
        // Only adopt a corrected name if the user kept the previous curated name.
        // An empty curatedName has unknown provenance: preserve nonempty user names.
        // Notes, archive state and creation time always remain user-owned.
        let userRenamedIt = existing.name != existing.curatedName
        let mergedName = userRenamedIt ? existing.name : entry.name
        guard existing.name != mergedName
          || existing.curatedName != entry.name
          || existing.catalogSlug != entry.slug
          || !existing.isCurated
          || existing.modality != entry.modality.rawValue
          || existing.primaryMuscle != entry.primaryMuscle.rawValue
          || existing.secondaryMusclesJSON != attributionJSON
        else { continue }

        try Exercise
          .where { $0.id.eq(uuid) }
          .update {
            if !userRenamedIt { $0.name = #bind(entry.name) }
            $0.curatedName = #bind(entry.name)
            $0.catalogSlug = #bind(entry.slug)
            $0.isCurated = #bind(true)
            $0.modality = #bind(entry.modality.rawValue)
            $0.primaryMuscle = #bind(entry.primaryMuscle.rawValue)
            $0.secondaryMusclesJSON = #bind(attributionJSON)
          }
          .execute(db)
      } else {
        try Exercise.insert {
          Exercise.Draft(
            id: uuid,
            name: entry.name,
            curatedName: entry.name,
            catalogSlug: entry.slug,
            isCurated: true,
            modality: entry.modality.rawValue,
            primaryMuscle: entry.primaryMuscle.rawValue,
            secondaryMusclesJSON: attributionJSON,
            notes: "",
            isArchived: false,
            createdAt: now
          )
        }
        .execute(db)
        inserted += 1
      }
    }
    return inserted
  }

  // MARK: - Custom movements

  /// Saves a movement the catalogue does not ship, so a lifter at an unlisted machine can log it.
  ///
  /// The name is trimmed and its inner whitespace collapsed; a blank name throws
  /// `CatalogSeederError.blankName`. A live movement whose name matches ignoring case and
  /// diacritics is returned instead of a duplicate, preferring a curated one, so a retap or a
  /// typed catalogue name cannot split history across two identities.
  ///
  /// Nothing is inferred from the name. The row is uncurated with an unknown modality and the
  /// "unknown" primary muscle, so volume reports it as not attributed rather than inventing
  /// muscles; attribution is a later, explicit choice.
  public func createCustomExercise(named name: String, now: Date = Date()) throws -> CatalogEntry {
    try createCustomExercise(named: name, attribution: nil, now: now)
  }

  /// Saves a movement with the muscles and equipment the lifter chose, stored as their own
  /// attribution so volume counts its sets from the first one.
  ///
  /// A live movement of the same name is returned unchanged, whatever `attribution` says: choosing
  /// an existing movement must never rewrite what the lifter already told it. Retagging one is
  /// `updateCustomExercise`. With no attribution this is the unattributed movement it always was.
  /// An editor the lifter has just filled in uses `createNewCustomExercise`, which refuses a taken
  /// name rather than discarding what they typed.
  public func createCustomExercise(
    named name: String, attribution: CustomAttribution?, now: Date = Date()
  ) throws -> CatalogEntry {
    try insertCustomExercise(named: name, attribution: attribution, refusesTakenName: false, now: now)
  }

  /// Saves a movement the lifter has just named and tagged, refusing a name that is taken.
  ///
  /// `createCustomExercise` returns the existing movement for a taken name, which is right for a
  /// retap but wrong for an editor the lifter has just filled in: they would be handed a movement
  /// carrying none of the muscles they chose, with no sign their choice was discarded. This throws
  /// `CatalogSeederError.duplicateName` instead, the same refusal `updateCustomExercise` gives, and
  /// writes nothing, so the existing movement is never touched. Matching is the same: a live,
  /// non-imported movement whose name is equal ignoring case, diacritics and spacing.
  public func createNewCustomExercise(
    named name: String, attribution: CustomAttribution?, now: Date = Date()
  ) throws -> CatalogEntry {
    try insertCustomExercise(named: name, attribution: attribution, refusesTakenName: true, now: now)
  }

  private func insertCustomExercise(
    named name: String, attribution: CustomAttribution?, refusesTakenName: Bool, now: Date
  ) throws -> CatalogEntry {
    let cleaned = Self.normalized(name)
    guard !cleaned.isEmpty else { throw CatalogSeederError.blankName }
    return try database.write { db in
      let existing = try Exercise
        .where { !$0.isArchived }
        .order { ($0.isCurated.desc(), $0.createdAt, $0.id) }
        .fetchAll(db)
        .first { !Self.isImported($0) && Self.isSameName($0.name, cleaned) }
      if let existing {
        if refusesTakenName { throw CatalogSeederError.duplicateName }
        return CatalogEntry(row: existing)
      }

      let id = UUID()
      try Exercise.insert {
        Exercise.Draft(
          id: id, name: cleaned,
          modality: attribution?.modality?.rawValue ?? "unknown",
          primaryMuscle: attribution?.primary.rawValue ?? "unknown",
          secondaryMusclesJSON: attribution.map { MuscleColumn.encode($0.contributions) } ?? "[]",
          createdAt: now)
      }.execute(db)
      guard let inserted = try Exercise.where({ $0.id.eq(id) }).fetchOne(db) else {
        throw CatalogSeederError.notSaved
      }
      return CatalogEntry(row: inserted)
    }
  }

  /// Retags a movement the lifter made: its name, muscles and, when one is given, equipment.
  ///
  /// A curated movement is the catalogue's finding and is never retagged. The new name may not be
  /// another live movement's, ignoring case and diacritics, though its own name in another case is
  /// fine. Sets already logged on it are counted from the next read, since volume reads the movement.
  ///
  /// A movement a workout import created is retagged the same way, with one difference: it keeps
  /// the name it was imported under, because the next import of the same app's export finds it by
  /// that name and would otherwise start a second movement beside it. Naming it anything but what
  /// it already is throws `importedNotRenamable` and writes nothing. Equipment is saved only when
  /// `attribution` carries one, so a lifter who names a body part for an imported lift has not
  /// declared its equipment, and it stays unknown until they do.
  @discardableResult
  public func updateCustomExercise(
    _ id: ExerciseID, name: String, attribution: CustomAttribution
  ) throws -> CatalogEntry {
    let cleaned = Self.normalized(name)
    guard !cleaned.isEmpty else { throw CatalogSeederError.blankName }
    return try database.write { db in
      guard let row = try Exercise.where({ $0.id.eq(id.rawValue) }).fetchOne(db) else {
        throw CatalogSeederError.notFound
      }
      guard !row.isCurated else { throw CatalogSeederError.curatedNotEditable }
      let keepsName = Self.isImported(row)
      if keepsName {
        guard Self.isSameName(row.name, cleaned) else { throw CatalogSeederError.importedNotRenamable }
      } else {
        let others = try Exercise.where { !$0.isArchived && $0.id.neq(id.rawValue) }.fetchAll(db)
        if others.contains(where: { !Self.isImported($0) && Self.isSameName($0.name, cleaned) }) {
          throw CatalogSeederError.duplicateName
        }
      }
      let storedName = keepsName ? row.name : cleaned
      try Exercise.where { $0.id.eq(id.rawValue) }
        .update {
          $0.name = #bind(storedName)
          $0.modality = #bind(attribution.modality?.rawValue ?? row.modality)
          $0.primaryMuscle = #bind(attribution.primary.rawValue)
          $0.secondaryMusclesJSON = #bind(MuscleColumn.encode(attribution.contributions))
        }
        .execute(db)
      guard let updated = try Exercise.where({ $0.id.eq(id.rawValue) }).fetchOne(db) else {
        throw CatalogSeederError.notSaved
      }
      return CatalogEntry(row: updated)
    }
  }

  // MARK: - Queries

  /// Selectable movements, newest user-created first, then curated alphabetically.
  ///
  /// Archived rows are excluded — that is what archiving is for — and the sort puts a movement
  /// the user just created where they will look for it: at the top of their own group, newest
  /// first, rather than filed alphabetically among movements they did not write.
  ///
  /// Movements created by a CSV import are excluded too. They carry no attribution and no
  /// verified equipment, and the import promises they stay separate from machine-level history;
  /// offered beside the catalogue's own entry, a lifter could log today's sets against the copy
  /// and earn no volume for them. Their history stays visible in History and progress screens,
  /// which read sets directly, and the Library lists them through `libraryExercises` so they can
  /// be given a body part and equipment.
  ///
  /// The decoded list is kept between calls, because the picker searches on every pause in typing
  /// and each search used to read and decode every row. It is dropped by any committed write to the
  /// `exercises` table, whoever made it: this seeder, another store, an import or a sync, so the
  /// list is never older than the database. A write that is rolled back, or to another table,
  /// leaves it alone.
  public func selectableExercises() throws -> [CatalogEntry] {
    try selectableCache.entries(in: database) { db in
      try Exercise
        .where { !$0.isArchived }
        .where { !$0.notes.like(Self.importedNotesPattern) }
        .order { ($0.isCurated, $0.createdAt.desc(), $0.name) }
        .fetchAll(db)
        .map(CatalogEntry.init(row:))
    }
  }

  /// Every movement the Library lists: what `selectableExercises` offers, and the movements a
  /// workout import created, which it does not.
  ///
  /// The two lists differ on purpose. A picker is for logging today's sets, and offering an
  /// imported copy beside the catalogue's own entry would let a lifter log against it and earn no
  /// volume. The Library is where a movement is described, and an imported one has no body part
  /// until its owner gives it one, which is nowhere else to be done: Progress and Volume both say
  /// so. An imported movement stays out of the picker and the recent list however it is tagged.
  public func libraryExercises() throws -> [CatalogEntry] {
    try database.read { db in
      try Exercise
        .where { !$0.isArchived }
        .order { ($0.isCurated, $0.createdAt.desc(), $0.name) }
        .fetchAll(db)
        .map(CatalogEntry.init(row:))
    }
  }

  /// Working sets and imported sets per movement, with the newest native set at or before `asOf`.
  ///
  /// Warm-ups are excluded in SQL; a set belongs to the movement its `exerciseID` names, not to a
  /// race or a machine. Imported sets are the ones whose session notes begin "Imported from ", the
  /// same predicate `LoggerStore.readPriorPerformance` uses to keep them out of a baseline. They
  /// are counted apart and never added to the native count, and they carry no "last done": imported
  /// history is not the lifter's live baseline. A movement with no logged sets has no entry.
  public func libraryUsage(asOf now: Date) throws -> [ExerciseID: LibraryUsage] {
    try database.read { db in
      // The native read counts every working set, including a future-dated one, and takes the
      // newest at or before `now` separately so timing never claims a date that has not happened
      // (D31). Grouped in SQL rather than fetched and counted in Swift.
      let native: [(UUID, Int, Date?)] = try LoggedSet
        .where { !$0.isWarmup }
        .where {
          #sql(
            "NOT EXISTS (SELECT 1 FROM sessions WHERE sessions.id = \($0.sessionID) AND sessions.notes LIKE 'Imported from %')",
            as: Bool.self)
        }
        .group { $0.exerciseID }
        .select {
          (
            $0.exerciseID, $0.exerciseID.count(),
            $0.completedAt.max(filter: $0.completedAt <= now)
          )
        }
        .fetchAll(db)
      let imported: [(UUID, Int)] = try LoggedSet
        .where { !$0.isWarmup }
        .where {
          #sql(
            "EXISTS (SELECT 1 FROM sessions WHERE sessions.id = \($0.sessionID) AND sessions.notes LIKE 'Imported from %')",
            as: Bool.self)
        }
        .group { $0.exerciseID }
        .select { ($0.exerciseID, $0.exerciseID.count()) }
        .fetchAll(db)

      var usage: [ExerciseID: LibraryUsage] = [:]
      for (id, workingSets, lastDoneAt) in native {
        usage[ExerciseID(rawValue: id)] = LibraryUsage(
          workingSets: workingSets, importedSets: 0, lastDoneAt: lastDoneAt)
      }
      for (id, importedSets) in imported {
        let key = ExerciseID(rawValue: id)
        if let existing = usage[key] {
          usage[key] = LibraryUsage(
            workingSets: existing.workingSets, importedSets: importedSets,
            lastDoneAt: existing.lastDoneAt)
        } else {
          usage[key] = LibraryUsage(
            workingSets: 0, importedSets: importedSets, lastDoneAt: nil)
        }
      }
      return usage
    }
  }

  /// Movements most recently logged, newest first, each once, at most `limit` of them.
  ///
  /// Only movements the picker would offer: archived and imported ones are skipped. Read from
  /// what was saved rather than stored as a preference, so there is nothing to go stale.
  public func recent(limit: Int) throws -> [CatalogEntry] {
    guard limit > 0 else { return [] }
    return try database.read { db -> [CatalogEntry] in
      let query = LoggedSet
      .where { #sql("NOT EXISTS (SELECT 1 FROM sessions WHERE sessions.id = \($0.sessionID) AND sessions.notes LIKE 'Imported from %')", as: Bool.self) }
        .group { $0.exerciseID }
        .select { ($0.exerciseID, $0.completedAt.max()) }
      let grouped: [(UUID, Date?)] = try query.fetchAll(db)
      var latest: [(id: UUID, at: Date)] = []
      for (id, at) in grouped {
        if let at { latest.append((id: id, at: at)) }
      }
      latest.sort { $0.at != $1.at ? $0.at > $1.at : $0.id.uuidString < $1.id.uuidString }
      guard !latest.isEmpty else { return [] }
      let ids = latest.map(\.id)
      let rows: [Exercise] = try Exercise
        .where { $0.id.in(ids) }
        .where { !$0.isArchived }
        .fetchAll(db)
      var byID: [UUID: Exercise] = [:]
      for row in rows where !Self.isImported(row) { byID[row.id] = row }
      var entries: [CatalogEntry] = []
      for item in latest {
        guard entries.count < limit else { break }
        if let row = byID[item.id] { entries.append(CatalogEntry(row: row)) }
      }
      return entries
    }
  }

  /// Movements matching the names lifters type, best first, by `CatalogSearch`: case,
  /// diacritics, hyphens, spacing and plurals are folded, curated aliases and abbreviations
  /// ("rdl", "ohp", "db") are recognised, and a literal substring of the name still matches.
  ///
  /// An empty query returns everything rather than nothing, so clearing the search box restores
  /// the list instead of emptying it.
  public func search(_ query: String) throws -> [CatalogEntry] {
    CatalogSearch.rank(try selectableExercises(), query: query)
  }

  // MARK: - Imported movements

  /// The notes prefix `DataTransferStore.importWorkouts` writes on every movement it creates.
  static let importedNotesPrefix = "Imported • "
  /// The same marker as a `LIKE` pattern. The prefix holds no `%` or `_`, so it matches literally.
  private static let importedNotesPattern = importedNotesPrefix + "%"

  static func isImported(_ row: Exercise) -> Bool {
    row.notes.hasPrefix(importedNotesPrefix)
  }

  /// Trimmed, with each run of inner whitespace collapsed to one space.
  static func normalized(_ name: String) -> String {
    name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// Equal ignoring case, diacritics and spacing. `cleaned` is already normalized.
  static func isSameName(_ stored: String, _ cleaned: String) -> Bool {
    normalized(stored).compare(cleaned, options: [.caseInsensitive, .diacriticInsensitive])
      == .orderedSame
  }
}

/// The decoded list `selectableExercises` returns, held until the `exercises` table changes.
///
/// It is its own transaction observer, so nothing that writes an exercise has to remember to tell
/// it. The custom-movement methods on `CatalogSeeder`, a workout import, an archive from another
/// store and a CloudKit merge all go through the same database writer, and every committed change to
/// the table drops the list. That is deliberately broader than listing the call sites: a new writer
/// added later is covered without anyone editing this file.
///
/// Three rules keep it honest:
/// - It observes only `exercises`. A logged set or a gym does not cost the picker a re-read.
/// - A change counts when the transaction commits, not when the row is touched, so a rolled-back
///   write is never shown and never evicts a correct list.
/// - A read stores its result only if no change committed while it ran. A search that started on
///   the old rows cannot put them back after the write that replaced them.
///
/// The observer is registered on first use, not at construction: a seeder is built while a view is
/// being made, and registering waits for the database writer.
nonisolated final class SelectableCatalogCache: TransactionObserver, Sendable {
  private struct State {
    var entries: [CatalogEntry]?
    /// Bumped by every commit that changed the table, so a read can tell it was overtaken.
    var generation = 0
    /// A change to the table is waiting on its transaction's outcome.
    var hasPendingChange = false
    var loadCount = 0
  }

  /// Taken by the observer callbacks, which run on the database writer's queue. Nothing that waits
  /// on the database is ever done while holding it.
  private let state = Mutex(State())
  /// Taken only to register, which does wait on the writer. Kept apart from `state` so a commit
  /// being observed can never wait on a registration that is waiting on that commit.
  private let registration = Mutex(false)

  init() {}

  var loadCount: Int { state.withLock { $0.loadCount } }

  /// The cached list, or `read`'s answer when there is none, which is then kept.
  ///
  /// Must not be called from inside a write on `database`: registering the observer is itself a
  /// write access and the database is not re-entrant. Searches are made from the screens, outside
  /// any transaction.
  func entries(
    in database: any DatabaseWriter, read: (Database) throws -> [CatalogEntry]
  ) throws -> [CatalogEntry] {
    if let cached = state.withLock({ $0.entries }) { return cached }
    observe(database)
    // After registering, so a commit from here on bumps the generation; before reading, so a
    // commit during the read makes this result unfit to keep.
    let generation = state.withLock { $0.generation }
    let loaded = try database.read(read)
    state.withLock { state in
      state.loadCount += 1
      if state.generation == generation { state.entries = loaded }
    }
    return loaded
  }

  private func observe(_ database: any DatabaseWriter) {
    registration.withLock { isRegistered in
      guard !isRegistered else { return }
      // `observerLifetime` is the default: the database holds this weakly, so a seeder that goes
      // away takes its observer with it instead of leaving one on the writer for good.
      database.add(transactionObserver: self)
      isRegistered = true
    }
  }

  // MARK: TransactionObserver

  func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
    eventKind.tableName == "exercises"
  }

  func databaseDidChange(with event: DatabaseEvent) {
    state.withLock { $0.hasPendingChange = true }
  }

  /// A change made without a row event, which GRDB reports when told of changes it could not see.
  func databaseDidChange() {
    state.withLock { $0.hasPendingChange = true }
  }

  func databaseDidCommit(_ db: Database) {
    state.withLock { state in
      guard state.hasPendingChange else { return }
      state.hasPendingChange = false
      state.generation &+= 1
      state.entries = nil
    }
  }

  func databaseDidRollback(_ db: Database) {
    state.withLock { $0.hasPendingChange = false }
  }
}

public nonisolated enum CatalogSeederError: Error, Equatable, Sendable {
  /// A custom movement needs a name with something other than whitespace in it.
  case blankName
  /// The insert completed but the row could not be read back. Nothing is returned to log
  /// against, because an entry the database does not hold would fail at the first set.
  case notSaved
  /// A curated movement is the catalogue's finding, and its muscles are not the lifter's to change.
  case curatedNotEditable
  /// Another live movement already has this name.
  case duplicateName
  /// No movement has this id.
  case notFound
  /// An imported movement keeps the name it was imported under, because a later import finds it
  /// by that name. Its muscles and equipment can still be set.
  case importedNotRenamable
}

/// Maps a stored row into the shared `CatalogEntry` value.
///
/// The value itself lives in `HardsetCore` so the picker can render it without `HardsetUI`
/// depending on storage; this is the only place that knows about columns.
extension CatalogEntry {
  nonisolated init(row: Exercise) {
    let decoded = MuscleColumn.decodeContributions(row.secondaryMusclesJSON)
    self.init(
      id: ExerciseID(rawValue: row.id),
      name: row.name,
      slug: row.catalogSlug,
      isCurated: row.isCurated,
      modality: ExerciseModality(rawValue: row.modality),
      primaryMuscle: MuscleColumn.decodePrimary(row.primaryMuscle),
      contributions: decoded.contributions,
      // Carried, not dropped. The decoder is only safe because its failures travel with the value.
      unreadableEntryCount: decoded.unreadableEntryCount,
      isImported: CatalogSeeder.isImported(row)
    )
  }
}
