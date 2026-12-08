#if canImport(UIKit)
  import Foundation
  import GRDB
  import HardsetStore
  import HardsetCore
  import HardsetUI
  import SwiftUI
  import Testing
  import UIKit

  /// Renders the Progress tab's board and the movement chart's new marks for review from images.
  /// Like the other render suites it is inert unless `HARDSET_SNAPSHOT_DIR` is set, and it asserts
  /// nothing about pixels: what it protects is that every state draws at all, for a person to read.
  @MainActor
  @Suite("Progress board renders for review", .serialized)
  struct ProgressBoardSnapshotTests {
    private static let phone = CGSize(width: 402, height: 874)
    private static let tall = CGSize(width: 402, height: 1400)
    private static let day = Date(timeIntervalSince1970: 1_793_000_000)

    private static func row(
      _ name: String, machine: String?, metric: TrendMetric, change: Double?, stalled: Int? = nil,
      certainty: Certainty? = nil, sparkline: [Double] = [50, 52, 51, 55, 57, 60]
    ) -> ProgressBoard.Row {
      ProgressBoard.Row(
        trend: MovementTrend(
          key: ProgressionKey(exerciseID: ExerciseID(), machineID: machine == nil ? nil : MachineID()),
          metric: metric, sparkline: sparkline, sixWeekChange: change, sessionCount: 6,
          stalledSessions: stalled, latestDate: day, certainty: certainty),
        exerciseName: name, machineName: machine)
    }

    /// A row built the way the app builds one: from the sets, through `ProgressTrendAnalyzer`, so its
    /// metric, change, certainty, stall flag and whether its figure is a measured single are derived
    /// and cannot contradict one another. A hand-built row once drew "Estimated max" beside "High
    /// confidence", which no set can produce: only a measured single is High, and it is a "Max".
    /// Each tuple is days before the latest session, load in kilograms and reps.
    private static func derivedRow(
      _ name: String, machine: String?, sets: [(daysBack: Int, kg: Double, reps: Int)],
      incrementKg: Double? = 2.5, estimatesOneRepMax: Bool = true
    ) -> ProgressBoard.Row {
      let machineID = machine == nil ? nil : MachineID()
      let key = ProgressionKey(exerciseID: ExerciseID(), machineID: machineID)
      let samples = sets.map {
        ProgressionSample(
          sessionID: SessionID(), machineID: machineID, weightKg: $0.kg, reps: $0.reps,
          completedAt: day.addingTimeInterval(-Double($0.daysBack) * 86_400))
      }
      let trend = ProgressTrendAnalyzer.trend(
        key: key, samples: samples, incrementKg: incrementKg, estimatesOneRepMax: estimatesOneRepMax)!
      return ProgressBoard.Row(trend: trend, exerciseName: name, machineName: machine)
    }

    /// Three body parts and one movement with none, an estimate with its badge, a measured single
    /// that says "Max" with its High confidence, a heaviest-load row, a stalled row, a row with no
    /// six-week window and a bodyweight row measured in reps. Every row is derived from sets.
    private static var board: ProgressBoard {
      // Five-rep sets: a formula's figure, so Moderate and "Estimated max".
      let press = derivedRow("Chest press", machine: "Hammer Strength Chest Press", sets: [
        (42, 100, 5), (35, 98, 5), (28, 100, 5), (21, 102, 5), (14, 104, 5), (0, 108, 5),
      ])
      // Singles: measured, so High and "Max". The latest beats the earlier best by a plate step.
      let fly = derivedRow("Cable fly", machine: nil, sets: [
        (42, 40, 1), (35, 38, 1), (28, 39, 1), (21, 39, 1), (14, 39.5, 1), (0, 42, 1),
      ], incrementKg: 1)
      // Twelve-rep sets: Low, and the last three sessions set no record.
      let row2 = derivedRow("Lever row", machine: "Nautilus Lever Row", sets: [
        (42, 50, 12), (35, 49, 12), (28, 56, 12), (21, 52, 12), (14, 54, 12), (0, 56, 12),
      ])
      // Fifteen reps are above the estimating limit, and no session sits in the six-week band.
      let squat = derivedRow("Back squat", machine: nil, sets: [
        (25, 100, 15), (20, 100, 15), (15, 102.5, 15), (10, 102.5, 15), (5, 105, 15), (0, 105, 15),
      ])
      let pullup = derivedRow("Pull-up", machine: nil, sets: [
        (42, 0, 10), (35, 0, 9), (28, 0, 10), (21, 0, 11), (14, 0, 11), (0, 0, 12),
      ], estimatesOneRepMax: false)
      let mystery = derivedRow("Pendulum squat", machine: nil, sets: [
        (42, 100, 15), (35, 100, 15), (28, 100, 15), (21, 100, 15), (14, 100, 15), (0, 97, 15),
      ])
      // Through `make`, so the fixture's Most improved order is the analyser's order. Hand-ordering
      // it once put the Low-confidence stalled row above a Moderate one and made the render
      // contradict the rule C6 fixed.
      return ProgressBoard.make([
        .init(row: press, bodyPart: .chest),
        .init(row: fly, bodyPart: .chest),
        .init(row: row2, bodyPart: .back),
        .init(row: pullup, bodyPart: .back),
        .init(row: squat, bodyPart: .quads),
        .init(row: mystery, bodyPart: nil),
      ])
    }

    private static func screen(
      _ board: ProgressBoard, failure: ProgressBoardView.WorkingFailure? = nil
    ) -> some View {
      let count = board.sections.reduce(0) { $0 + $1.rows.count }
      let subtitle: String? = count == 0 ? nil : count == 1 ? "1 movement" : "\(count) movements"
      return NavigationStack {
        ProgressBoardView(
          board: board, title: "Progress", subtitle: subtitle, onShowSettings: {},
          onShowLibrary: {},
          onShowChangeWorking: { _ in }, workingFailure: failure,
          onSelect: { _ in }
        )
        .hardsetTabRoot()
      }
      .tint(Tokens.Color.plateBlue)
      .background(Tokens.Color.canvas.ignoresSafeArea())
    }

    @Test func boardInEveryAppearance() async throws {
      try await Snapshot.capture("kit-progressboard-dark", size: Self.tall) { Self.screen(Self.board) }
      try await Snapshot.capture("kit-progressboard-light", size: Self.tall, style: .light) {
        Self.screen(Self.board)
      }
      try await Snapshot.capture("kit-progressboard-dark-contrast", size: Self.tall, contrast: .high) {
        Self.screen(Self.board)
      }
    }

    /// A request for a row's working that failed, said under that row's own control. The first row
    /// of the first section is the one asked about, so the line sits under its certainty phrase
    /// and control.
    @Test func boardWithAFailedWorking() async throws {
      let board = Self.board
      let press = try #require(board.sections.first?.rows.first)
      let failure = ProgressBoardView.WorkingFailure(
        key: press.id, message: "Could not read this movement's sets. Your logged sets are safe.")
      try await Snapshot.capture("kit-progressboard-working-failed-dark", size: Self.tall) {
        Self.screen(board, failure: failure)
      }
    }

    @Test func emptyBoard() async throws {
      try await Snapshot.capture("kit-progressboard-empty-dark", size: Self.phone) {
        Self.screen(ProgressBoard.empty)
      }
    }

    @Test func boardAtAccessibilitySize() async throws {
      try await Snapshot.capture(
        "kit-progressboard-dark-ax3", size: CGSize(width: 402, height: 4000),
        typeSize: .accessibility3
      ) { Self.screen(Self.board) }
      // The largest size: the lead card's figure and every name stay whole.
      try await Snapshot.capture(
        "kit-progressboard-dark-ax5", size: CGSize(width: 402, height: 6000),
        typeSize: .accessibility5
      ) { Self.screen(Self.board) }
    }

    @Test func matchedImportedHistory() async throws {
      let database = try DatabaseQueue()
      try HardsetMigrations.migrator().migrate(database)
      let movement = try CatalogSeeder(database: database).createCustomExercise(named: "Chest Press")
      let csv = "Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps\n"
        + "2026-09-20 10:00:00,Push,1h,Chest Press,1,40,8\n"
        + "2026-11-01 10:00:00,Push,1h,chest press,1,45,8\n"
      let preview = try WorkoutCSVImport.preview(csv, strongUnit: .kilograms)
      _ = try await DataTransferStore(database: database).importWorkouts(preview)
      let board = try await ProgressBoardStore(database: database).loadBoard()
      let history = try await ProgressionStore(database: database).loadHistory(for: movement.id)
      for light in [false, true] {
        let style: UIUserInterfaceStyle = light ? .light : .dark
        let suffix = light ? "light" : "dark"
        try await Snapshot.capture("kit-progressboard-imported-" + suffix, size: Self.tall, style: style) {
          Self.screen(board)
        }
        try await Snapshot.capture("kit-progresschart-imported-" + suffix, size: Self.tall, style: style) {
          NavigationStack {
            ScrollView {
              ProgressionChartView(series: history.series.map {
                .init(label: history.label(for: $0.key), points: $0.points,
                  recordSessionIDs: history.recordSessionIDs[$0.key] ?? [],
                  bestAtWeight: history.bestAtWeight[$0.key] ?? [])
              }, unit: .kilograms, estimatesOneRepMax: history.estimatesOneRepMax,
                assumesAddedLoad: history.assumesAddedLoad, onExplain: {})
              .padding(Tokens.Spacing.loose)
            }
            .background(Tokens.Color.canvas)
            .hardsetNavigationTitle("Chest Press")
          }
          .tint(Tokens.Color.plateBlue)
        }
      }
      try await Snapshot.capture("kit-progresschart-imported-ax3", size: CGSize(width: 402, height: 3000),
        typeSize: .accessibility3) {
        NavigationStack {
          ScrollView {
            ProgressionChartView(series: history.series.map {
              .init(label: history.label(for: $0.key), points: $0.points,
                recordSessionIDs: history.recordSessionIDs[$0.key] ?? [],
                bestAtWeight: history.bestAtWeight[$0.key] ?? [])
            }, unit: .kilograms, estimatesOneRepMax: history.estimatesOneRepMax,
                assumesAddedLoad: history.assumesAddedLoad, onExplain: {})
            .padding(Tokens.Spacing.loose)
          }
          .background(Tokens.Color.canvas)
          .hardsetNavigationTitle("Chest Press")
        }
        .tint(Tokens.Color.plateBlue)
      }
    }

    @Test func changeWithWeakerPriorEstimate() async throws {
      let key = ProgressionKey(exerciseID: ExerciseID(), machineID: MachineID())
      let samples = [
        ProgressionSample(sessionID: SessionID(), machineID: key.machineID, weightKg: 40, reps: 12,
          completedAt: Self.day.addingTimeInterval(-42 * 86_400)),
        ProgressionSample(sessionID: SessionID(), machineID: key.machineID, weightKg: 60, reps: 5,
          completedAt: Self.day),
      ]
      let trend = try #require(ProgressTrendAnalyzer.trend(key: key, samples: samples,
        incrementKg: 2.5, estimatesOneRepMax: true))
      let board = ProgressBoard.make([.init(row: .init(trend: trend, exerciseName: "Chest press",
        machineName: "Hammer Strength"), bodyPart: .chest)])
      try await Snapshot.capture("kit-progressboard-weaker-certainty-dark", size: Self.tall) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-weaker-certainty-light", size: Self.tall, style: .light) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-weaker-certainty-ax3", size: CGSize(width: 402, height: 2400),
        typeSize: .accessibility3) { Self.screen(board) }
    }

    @Test func mixedMetricsNeverShareARanking() async throws {
      let rows = [
        // Singles, so the figure is measured: High, and named "Max", through the analyser.
        Self.derivedRow("Chest press", machine: "Hammer Strength", sets: [
          (42, 100, 1), (28, 102.5, 1), (14, 105, 1), (0, 108, 1),
        ]),
        Self.row("High-rep squat", machine: nil, metric: .heaviestLoad, change: 0.9),
        Self.row("Pull-up", machine: nil, metric: .repsAtTopLoad, change: 0.99),
      ]
      let board = ProgressBoard.make(rows.map { .init(row: $0, bodyPart: .chest) })
      try await Snapshot.capture("kit-progressboard-mixed-metrics-dark", size: Self.tall) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-mixed-metrics-light", size: Self.tall, style: .light) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-mixed-metrics-ax3", size: CGSize(width: 402, height: 3000),
        typeSize: .accessibility3) { Self.screen(board) }
    }

    @Test func machineMovementWithoutMachineIdentity() async throws {
      let database = try DatabaseQueue()
      try HardsetMigrations.migrator().migrate(database)
      let catalog = CatalogSeeder(database: database)
      try catalog.seed(now: Self.day)
      let lift = try #require(try catalog.selectableExercises().first { $0.modality == .machine })
      let logger = LoggerStore(database: database)
      let session = try logger.startSession(at: Self.day)
      try logger.logSet(sessionID: session, exerciseID: lift.id,
        draft: .init(weightKg: 40, reps: 8), at: Self.day)
      try logger.finishSession(session, at: Self.day.addingTimeInterval(3600))
      let board = try await ProgressBoardStore(database: database).loadBoard()
      let history = try await ProgressionStore(database: database).loadHistory(for: lift.id)
      try await Snapshot.capture("kit-progressboard-no-machine-dark", size: Self.phone) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-no-machine-light", size: Self.phone, style: .light) { Self.screen(board) }
      try await Snapshot.capture("kit-progressboard-no-machine-ax3", size: CGSize(width: 402, height: 2400),
        typeSize: .accessibility3) { Self.screen(board) }
      for accessible in [false, true] {
        let suffix = accessible ? "ax3" : "dark"
        try await Snapshot.capture("kit-progresschart-no-machine-" + suffix,
          size: CGSize(width: 402, height: accessible ? 2400 : 1400),
          typeSize: accessible ? .accessibility3 : .large) {
          NavigationStack {
            ScrollView {
              ProgressionChartView(series: history.series.map {
                .init(label: history.label(for: $0.key), points: $0.points)
              }, unit: .kilograms, estimatesOneRepMax: history.estimatesOneRepMax,
                assumesAddedLoad: history.assumesAddedLoad, onExplain: {})
              .padding(Tokens.Spacing.loose)
            }
            .background(Tokens.Color.canvas)
            .hardsetNavigationTitle(lift.name)
          }
          .tint(Tokens.Color.plateBlue)
        }
      }
    }

    // MARK: - Chart marks

    private static func point(
      _ session: SessionID, _ week: Int, _ load: Double, _ estimate: Double
    ) -> ProgressionPoint {
      ProgressionPoint(
        sessionID: session, machineID: nil, date: day.addingTimeInterval(Double(week) * 604_800),
        heaviestLoadKg: load, bestEstimatedOneRepMaxKg: estimate, workingSets: 3,
        bestEstimateCertainty: .moderate)
    }

    /// One machine over five weeks: the second and fourth sessions set records and wear a star, and
    /// the table beneath lists the best reps at each weight used.
    private static func chart() -> some View {
      let sessions = (0..<5).map { _ in SessionID() }
      let points = [
        point(sessions[0], 0, 40, 53.3), point(sessions[1], 1, 40, 56), point(sessions[2], 2, 40, 56),
        point(sessions[3], 3, 42.5, 59.5), point(sessions[4], 4, 42.5, 59.5),
      ]
      let ledger = [
        BestAtWeight(weightKg: 42.5, reps: 10, achievedAt: day.addingTimeInterval(3 * 604_800)),
        BestAtWeight(weightKg: 40, reps: 12, achievedAt: day.addingTimeInterval(604_800)),
      ]
      return NavigationStack {
        ScrollView {
          ProgressionChartView(
            series: [
              .init(
                label: "Hammer Strength", points: points,
                recordSessionIDs: [sessions[1], sessions[3]], bestAtWeight: ledger)
            ],
            unit: .kilograms, onExplain: {}
          )
          .padding(Tokens.Spacing.loose)
        }
        .background(Tokens.Color.canvas)
        .hardsetNavigationTitle("Chest press")
      }
      .tint(Tokens.Color.plateBlue)
    }

    @Test func chartWithRecordMarksAndBestAtEachWeight() async throws {
      try await Snapshot.capture("kit-progresschart-records-dark", size: Self.tall) { Self.chart() }
      try await Snapshot.capture("kit-progresschart-records-light", size: Self.tall, style: .light) {
        Self.chart()
      }
      try await Snapshot.capture(
        "kit-progresschart-records-dark-ax3", size: CGSize(width: 402, height: 3200),
        typeSize: .accessibility3
      ) { Self.chart() }
    }

    /// Two machines, each with its own ladder: the inverse table under the chart. The points and
    /// the rungs are built from the same samples through the shipping derivation, so the render is
    /// the ladder the app draws rather than hand-written rows.
    private static func repLadderChart() -> some View {
      let exercise = ExerciseID()
      let hammer = MachineID()
      let cybex = MachineID()
      func session(_ machine: MachineID, _ week: Int, _ sets: [(Double, Int)])
        -> [ProgressionSample]
      {
        let id = SessionID()
        let date = Self.day.addingTimeInterval(Double(week) * 604_800)
        return sets.enumerated().map { index, set in
          ProgressionSample(
            sessionID: id, machineID: machine, weightKg: set.0, reps: set.1,
            completedAt: date.addingTimeInterval(Double(index) * 300))
        }
      }
      let samples =
        session(hammer, 0, [(40, 8), (40, 10)])
        + session(hammer, 1, [(42.5, 8), (42.5, 12)])
        + session(cybex, 0, [(30, 10), (32.5, 10)])
        + session(cybex, 1, [(32.5, 12)])
      let hammerKey = ProgressionKey(exerciseID: exercise, machineID: hammer)
      let cybexKey = ProgressionKey(exerciseID: exercise, machineID: cybex)
      let series = ProgressionAnalyzer.series(from: samples, exerciseID: exercise)
      let hammerLadder = RepLadder.ladder(for: hammerKey, from: samples)
      let cybexLadder = RepLadder.ladder(for: cybexKey, from: samples)
      return NavigationStack {
        ScrollView {
          ProgressionChartView(
            series: [
              .init(
                label: "Hammer Strength",
                points: series.first { $0.key == hammerKey }?.points ?? [],
                repLadderRungs: hammerLadder.rungs, key: hammerKey),
              .init(
                label: "Cybex", points: series.first { $0.key == cybexKey }?.points ?? [],
                repLadderRungs: cybexLadder.rungs, key: cybexKey),
            ],
            unit: .kilograms, onExplain: {}, onShowRepLadderWorking: { _, _ in }
          )
          .padding(Tokens.Spacing.loose)
        }
        .background(Tokens.Color.canvas)
        .hardsetNavigationTitle("Chest press")
      }
      .tint(Tokens.Color.plateBlue)
    }

    @Test func repLadderForTwoMachines() async throws {
      try await Snapshot.capture("kit-progresschart-repladder-dark", size: Self.tall) {
        Self.repLadderChart()
      }
      try await Snapshot.capture("kit-progresschart-repladder-light", size: Self.tall, style: .light) {
        Self.repLadderChart()
      }
      try await Snapshot.capture(
        "kit-progresschart-repladder-dark-ax3", size: CGSize(width: 402, height: 3200),
        typeSize: .accessibility3
      ) { Self.repLadderChart() }
    }
  }
#endif
