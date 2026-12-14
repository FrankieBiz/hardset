import Foundation
import GRDB
import HardsetCore
import SQLiteData
import Testing

@testable import HardsetStore

/// Reps in reserve shares the existing `loggedSets.rpe` column. These hold the three promises the
/// feature makes: a report is stored when the field is offered, nothing is stored when it is off,
/// and a recovered workout reads the report back for display.
@Suite("Reps in reserve is stored only while the field is offered")
@MainActor
struct RIRPersistenceTests {
  let start = Date(timeIntervalSince1970: 8_000_000)

  private func migratedDatabase() throws -> any DatabaseWriter {
    var configuration = Configuration()
    configuration.foreignKeysEnabled = true
    let queue = try DatabaseQueue(configuration: configuration)
    try HardsetMigrations.migrator().migrate(queue)
    return queue
  }

  private func seedExercise(_ database: any DatabaseWriter) throws -> ExerciseID {
    let id = ExerciseID()
    try database.write { db in
      try Exercise.insert { Exercise.Draft(id: id.rawValue, name: "Leg Press") }.execute(db)
    }
    return id
  }

  private func makeCoordinator(
    store: LoggerStore, exercise: ExerciseID, showsRIR: @escaping () -> Bool
  ) throws -> SessionCoordinator {
    try SessionCoordinator.start(
      store: store,
      plan: [
        PlannedExercise(exerciseID: exercise, exerciseName: "Leg Press", plannedSets: 1)
      ],
      now: { self.start },
      showsRIR: showsRIR
    )
  }

  @Test("An offered report is written to rpe and comes back after a resume")
  func storesAndRecoversRIR() throws {
    let database = try migratedDatabase()
    let exercise = try seedExercise(database)
    let store = LoggerStore(database: database)
    let coordinator = try makeCoordinator(
      store: store, exercise: exercise, showsRIR: { true })

    let exerciseState = coordinator.exercises[0]
    coordinator.exercises[0].slots[0].draft = SetEntryDraft(weightKg: 100, reps: 8, rir: .two)
    #expect(coordinator.logSet(slotID: exerciseState.slots[0].id, inExercise: exerciseState.id))

    let saved = try #require(try store.sets(in: coordinator.sessionID).first)
    #expect(saved.rpe == 2)

    let resumed = try #require(
      try SessionCoordinator.resume(
        store: store, now: { self.start.addingTimeInterval(600) }, showsRIR: { true }))
    #expect(resumed.exercises.first?.slots.first?.draft.rir == .two)
    #expect(resumed.exercises.first?.slots.first?.draft.rir?.label == "RIR 2")
  }

  @Test("The open-ended report is stored as four")
  func storesTheOpenEndedValue() throws {
    let database = try migratedDatabase()
    let exercise = try seedExercise(database)
    let store = LoggerStore(database: database)
    let coordinator = try makeCoordinator(
      store: store, exercise: exercise, showsRIR: { true })

    let exerciseState = coordinator.exercises[0]
    coordinator.exercises[0].slots[0].draft = SetEntryDraft(
      weightKg: 60, reps: 12, rir: .fourOrMore)
    #expect(coordinator.logSet(slotID: exerciseState.slots[0].id, inExercise: exerciseState.id))

    let saved = try #require(try store.sets(in: coordinator.sessionID).first)
    #expect(saved.rpe == 4)
  }

  @Test("With the field off, an RIR carried in a draft is not written")
  func offWritesNothing() throws {
    let database = try migratedDatabase()
    let exercise = try seedExercise(database)
    let store = LoggerStore(database: database)
    let coordinator = try makeCoordinator(
      store: store, exercise: exercise, showsRIR: { false })

    let exerciseState = coordinator.exercises[0]
    coordinator.exercises[0].slots[0].draft = SetEntryDraft(weightKg: 100, reps: 8, rir: .one)
    #expect(coordinator.logSet(slotID: exerciseState.slots[0].id, inExercise: exerciseState.id))

    let saved = try #require(try store.sets(in: coordinator.sessionID).first)
    #expect(saved.rpe == nil)
  }

  @Test("A fresh install leaves the field off, and the device choice persists")
  func preferenceDefaultsOff() throws {
    let name = "hardset.tests.effort.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }

    let preferences = EffortPreferences(defaults: defaults)
    #expect(!preferences.showsRIR)
    preferences.showsRIR = true
    #expect(EffortPreferences(defaults: defaults).showsRIR)
    preferences.showsRIR = false
    #expect(!EffortPreferences(defaults: defaults).showsRIR)
  }
}
