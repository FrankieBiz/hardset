import Foundation
import Testing

@testable import HardsetCore

@Suite("Movement trends, records per session and stalls")
struct ProgressTrendTests {
  let epoch = Date(timeIntervalSince1970: 1_700_000_000)
  let exercise = ExerciseID()

  private func day(_ n: Int) -> Date { epoch.addingTimeInterval(Double(n) * 86_400) }

  private func s(day dayNumber: Int, session: Int, kg: Double, reps: Int) -> ProgressionSample {
    ProgressionSample(
      sessionID: SessionID(rawValue: sessionUUID(session)),
      machineID: nil,
      weightKg: kg,
      reps: reps,
      completedAt: day(dayNumber).addingTimeInterval(Double(session))
    )
  }

  private func sessionUUID(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
  }

  private func key() -> ProgressionKey { ProgressionKey(exerciseID: exercise) }

  @Test(arguments: [(4, 10, 35), (11, 30, 49)])
  func sixWeekBandUsesLocalDays(month: Int, day: Int, boundary: Int) throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let latestDate = try #require(calendar.date(from: DateComponents(
      year: 2026, month: month, day: day, hour: 12)))
    let boundaryDate = try #require(calendar.date(byAdding: .day, value: -boundary, to: latestDate))
    #expect(latestDate.timeIntervalSince(boundaryDate) != Double(boundary) * 86_400)
    let baseline = ProgressionSample(
      sessionID: SessionID(), machineID: nil, weightKg: 50, reps: 5, completedAt: boundaryDate)
    let latest = ProgressionSample(
      sessionID: SessionID(), machineID: nil, weightKg: 55, reps: 5, completedAt: latestDate)
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: [baseline, latest], incrementKg: nil, estimatesOneRepMax: false,
      assumesAddedLoad: true, calendar: calendar)
    #expect(abs((trend?.sixWeekChange ?? 0) - 0.1) < 1e-9)
  }

  @Test func chartSamplingKeepsTheEndpointsExtremaAndEveryPlottableRecord() {
    let points = (0..<500).map { n in
      let estimate: Double? = switch n {
      case 17: 2
      case 301: 200
      case 498, 499: nil
      default: Double(40 + n % 30)
      }
      return ProgressionPoint(
        sessionID: SessionID(), machineID: nil, date: day(n), heaviestLoadKg: 5,
        bestEstimatedOneRepMaxKg: estimate, workingSets: 1)
    }
    let records = Set([78, 191, 333, 499].map { points[$0].sessionID })
    let sampled = ProgressTrendAnalyzer.chartPoints(points, records: records, value: \.bestEstimatedOneRepMaxKg)
    #expect(sampled.count <= 140)
    #expect(sampled.first == points.first)
    #expect(sampled.last == points[497])
    #expect(sampled.map(\.date) == sampled.map(\.date).sorted())
    for index in [17, 78, 191, 301, 333] { #expect(sampled.contains(points[index])) }
    #expect(!sampled.contains(points[499]))

    let everyPointIsARecord = ProgressTrendAnalyzer.chartPoints(
      points, records: Set(points.map(\.sessionID))) { $0.heaviestLoadKg }
    #expect(everyPointIsARecord == points)
  }

  @Test func estimatedMaxChangeOverSixWeeks() {
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: [s(day: 0, session: 0, kg: 40, reps: 10), s(day: 42, session: 1, kg: 45, reps: 10)],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.metric == .estimatedMax)
    #expect(abs((trend?.sixWeekChange ?? 0) - 0.125) < 1e-9)
  }

  @Test func noSessionInWindowMeansNoChange() {
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: [s(day: 0, session: 0, kg: 40, reps: 10), s(day: 20, session: 1, kg: 42.5, reps: 10)],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.sixWeekChange == nil)
  }

  @Test("The comparison band is inclusive at both ends and nothing outside it is borrowed")
  func comparisonBandEdges() {
    // Exact whole days, with no per-session offset, so the edges are tested at the edge.
    func sample(session: Int, day dayNumber: Int, kg: Double) -> ProgressionSample {
      ProgressionSample(
        sessionID: SessionID(rawValue: sessionUUID(session)), machineID: nil, weightKg: kg, reps: 10,
        completedAt: day(dayNumber))
    }
    func change(daysBack: Int) -> Double? {
      ProgressTrendAnalyzer.trend(
        key: key(),
        samples: [sample(session: 0, day: 0, kg: 40), sample(session: 1, day: daysBack, kg: 45)],
        incrementKg: 2.5, estimatesOneRepMax: true
      )?.sixWeekChange
    }
    #expect(change(daysBack: ProgressTrendAnalyzer.comparisonBandDays.lowerBound) != nil)
    #expect(change(daysBack: ProgressTrendAnalyzer.comparisonBandDays.upperBound) != nil)
    #expect(change(daysBack: ProgressTrendAnalyzer.comparisonBandDays.lowerBound - 1) == nil)
    #expect(change(daysBack: ProgressTrendAnalyzer.comparisonBandDays.upperBound + 1) == nil)
  }

  @Test("A trend carries when its first session was, so a missing change can say what history exists")
  func trendCarriesItsFirstDate() {
    let trend = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [
        s(day: 3, session: 0, kg: 40, reps: 10), s(day: 10, session: 1, kg: 42.5, reps: 10),
        s(day: 24, session: 2, kg: 45, reps: 10),
      ],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.firstDate == day(3).addingTimeInterval(0))
    #expect(trend?.latestDate == day(24).addingTimeInterval(2))
    #expect(trend?.sixWeekChange == nil)
    #expect(trend?.sessionCount == 3)
  }

  @Test func highRepWorkTrendsOnHeaviestLoad() {
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: [s(day: 0, session: 0, kg: 40, reps: 15), s(day: 7, session: 1, kg: 42.5, reps: 15)],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.metric == .heaviestLoad)
  }

  @Test func bodyweightTrendsOnReps() {
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: [s(day: 0, session: 0, kg: 0, reps: 10), s(day: 7, session: 1, kg: 0, reps: 12)],
      incrementKg: nil, estimatesOneRepMax: false
    )
    #expect(trend?.metric == .repsAtTopLoad)
    #expect(trend?.sparkline == [10, 12])
  }

  @Test func sparklineKeepsTwelveNewest() {
    let samples = (0..<15).map { index in
      s(day: index * 7, session: index, kg: 40 + Double(index), reps: 10)
    }
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.sparkline.count == 12)
    #expect(abs((trend?.sparkline.last ?? 0) - 72) < 1e-9)
  }

  @Test func flatFourSessionsStall() {
    let samples = (0..<4).map { index in
      s(day: index * 7, session: index, kg: 40, reps: 10)
    }
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.stalledSessions == 3)
  }

  @Test func aLongFlatHistoryReportsTheThreeSessionsThatDecideIt() {
    // Only the last three sessions decide a stall, so the label never claims a longer run than
    // the sessions that were actually checked.
    let samples = (0..<10).map { index in
      s(day: index * 7, session: index, kg: 40, reps: 10)
    }
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.stalledSessions == ProgressTrendAnalyzer.stallRun)
  }

  @Test func aRecordFourSessionsBackDoesNotHideAStall() {
    var samples = (0..<6).map { index in
      s(day: index * 7, session: index, kg: 40, reps: 10)
    }
    samples.append(s(day: 42, session: 6, kg: 42.5, reps: 10))
    samples.append(contentsOf: (7..<10).map { index in
      s(day: index * 7, session: index, kg: 42.5, reps: 10)
    })
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.stalledSessions == ProgressTrendAnalyzer.stallRun)
  }

  @Test func aRecordInTheLastThreeIsNotAStall() {
    var samples = (0..<3).map { index in
      s(day: index * 7, session: index, kg: 40, reps: 10)
    }
    samples.append(s(day: 21, session: 3, kg: 42.5, reps: 10))
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.stalledSessions == nil)
  }

  @Test func threeSessionsCannotStall() {
    let samples = (0..<3).map { index in
      s(day: index * 7, session: index, kg: 40, reps: 10)
    }
    let trend = ProgressTrendAnalyzer.trend(
      key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(trend?.stalledSessions == nil)
  }

  @Test func firstSessionIsNeverARecord() {
    let records = ProgressTrendAnalyzer.recordSessionIDs(
      samples: [s(day: 0, session: 0, kg: 40, reps: 10)],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(records.isEmpty)
  }

  @Test func recordSessionsFound() {
    let samples = [
      s(day: 0, session: 0, kg: 40, reps: 10),
      s(day: 7, session: 1, kg: 40, reps: 11),
      s(day: 14, session: 2, kg: 40, reps: 11),
    ]
    let records = ProgressTrendAnalyzer.recordSessionIDs(
      samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
    )
    #expect(records == [SessionID(rawValue: sessionUUID(1))])
  }

  @Test func trendOfALongHistoryStaysFast() {
    // The progress board computes a trend for every movement on open. A lifter's busiest movement
    // is 400 sessions of five sets, so the record replay must not grow with the square of that.
    var samples: [ProgressionSample] = []
    for session in 0..<400 {
      for position in 0..<5 {
        samples.append(
          ProgressionSample(
            sessionID: SessionID(rawValue: sessionUUID(session)),
            machineID: nil,
            weightKg: 40 + Double(session / 40) * 2.5,
            reps: 8 + (session + position) % 5,
            completedAt: day(session * 2).addingTimeInterval(Double(position))
          )
        )
      }
    }
    #expect(samples.count == 2_000)

    var trend: MovementTrend?
    let elapsed = ContinuousClock().measure {
      trend = ProgressTrendAnalyzer.trend(
        key: key(), samples: samples, incrementKg: 2.5, estimatesOneRepMax: true
      )
    }

    #expect(trend?.sessionCount == 400)
    #expect(elapsed < .milliseconds(50), "trend over 2,000 sets took \(elapsed)")
  }

  @Test func bodyweightRepsAreOnlyComparedAtTheSameAddedLoad() {
    // Pull-ups with +20 kg for 5 six weeks ago, then bodyweight for 10: not 100% better, because the
    // two numbers are reps at different loads.
    let dropped = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 20, reps: 5), s(day: 42, session: 1, kg: 0, reps: 10)],
      incrementKg: nil, estimatesOneRepMax: false
    )
    // Adding load: 12 reps at bodyweight, then 6 at +10 kg, is not 50% worse.
    let added = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 0, reps: 12), s(day: 42, session: 1, kg: 10, reps: 6)],
      incrementKg: nil, estimatesOneRepMax: false
    )
    // The same load both times is a fair comparison.
    let same = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 0, reps: 8), s(day: 42, session: 1, kg: 0, reps: 10)],
      incrementKg: nil, estimatesOneRepMax: false
    )
    // A load within tolerance is the same load.
    let noisy = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 10, reps: 8), s(day: 42, session: 1, kg: 10.004, reps: 10)],
      incrementKg: nil, estimatesOneRepMax: false
    )

    #expect(dropped?.sixWeekChange == nil)
    #expect(added?.sixWeekChange == nil)
    #expect(abs((same?.sixWeekChange ?? 0) - 0.25) < 1e-9)
    #expect(abs((noisy?.sixWeekChange ?? 0) - 0.25) < 1e-9)
  }

  @Test func estimatedMaxTrendCarriesTheCertaintyOfItsLatestEstimate() {
    // A single is a measurement and so high; five and ten reps are a formula and so moderate;
    // twelve is low: certainty follows the set behind the estimate, and a formula is never high.
    func certainty(reps: Int) -> Certainty? {
      ProgressTrendAnalyzer.trend(
        key: key(),
        samples: [s(day: 0, session: 0, kg: 40, reps: reps), s(day: 7, session: 1, kg: 42.5, reps: reps)],
        incrementKg: 2.5, estimatesOneRepMax: true
      )?.certainty
    }

    #expect(certainty(reps: 1) == .high)
    #expect(certainty(reps: 5) == .moderate)
    #expect(certainty(reps: 10) == .moderate)
    #expect(certainty(reps: 12) == .low)
  }

  @Test func theCertaintyBelongsToTheSetThatMadeTheEstimate() {
    // Ten reps at 40 estimates 53.3; three reps at 45 estimates 49.5, so the ten-rep set is best.
    let trend = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [
        s(day: 0, session: 0, kg: 40, reps: 8),
        s(day: 7, session: 1, kg: 40, reps: 10),
        s(day: 7, session: 1, kg: 45, reps: 3),
      ],
      incrementKg: 2.5, estimatesOneRepMax: true
    )

    #expect(trend?.metric == .estimatedMax)
    #expect(trend?.certainty == .moderate)
  }

  @Test("Six-week change and scorecard both report the weaker estimate", arguments: [true, false])
  func changeCarriesWeakerCertainty(priorIsLow: Bool) throws {
    let prior = s(day: 0, session: 0, kg: 40, reps: priorIsLow ? 12 : 5)
    let current = s(day: 42, session: 1, kg: 60, reps: priorIsLow ? 5 : 12)
    let trend = try #require(ProgressTrendAnalyzer.trend(key: key(), samples: [prior, current],
      incrementKg: 2.5, estimatesOneRepMax: true))
    let scorecard = WorkoutScorecard.make([ScorecardInput(key: key(), exerciseName: "Press",
      currentSets: [PriorSetRecord(weightKg: current.weightKg, reps: current.reps, completedAt: current.completedAt)],
      previousSets: [PriorSetRecord(weightKg: prior.weightKg, reps: prior.reps, completedAt: prior.completedAt)],
      repRange: nil, setRecord: false)])
    #expect(trend.certainty == .low)
    #expect(trend.certainty == scorecard.biggestGain?.certainty)
  }

  @Test("Equal estimates select the same supported baseline regardless of set order", arguments: [false, true])
  func equalEstimateCertaintyAgrees(reversed: Bool) throws {
    let low = s(day: 0, session: 0, kg: 40, reps: 12)
    let supported = s(day: 0, session: 0, kg: 48, reps: 5)
    let prior = reversed ? [supported, low] : [low, supported]
    let current = s(day: 42, session: 1, kg: 72, reps: 5)
    let trend = try #require(ProgressTrendAnalyzer.trend(key: key(), samples: prior + [current],
      incrementKg: 2.5, estimatesOneRepMax: true))
    func record(_ sample: ProgressionSample) -> PriorSetRecord {
      PriorSetRecord(weightKg: sample.weightKg, reps: sample.reps, completedAt: sample.completedAt)
    }
    let card = WorkoutScorecard.make([ScorecardInput(key: key(), exerciseName: "Press",
      currentSets: [record(current)], previousSets: prior.map(record))])
    #expect(trend.certainty == .moderate)
    #expect(card.biggestGain?.certainty == trend.certainty)
  }

  @Test func onlyAnEstimateHasACertainty() {
    let heaviest = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 40, reps: 15), s(day: 7, session: 1, kg: 42.5, reps: 15)],
      incrementKg: 2.5, estimatesOneRepMax: true
    )
    let bodyweight = ProgressTrendAnalyzer.trend(
      key: key(),
      samples: [s(day: 0, session: 0, kg: 0, reps: 10), s(day: 7, session: 1, kg: 0, reps: 12)],
      incrementKg: nil, estimatesOneRepMax: false
    )

    #expect(heaviest?.metric == .heaviestLoad)
    #expect(heaviest?.certainty == nil)
    #expect(bodyweight?.certainty == nil)
  }

  @Test func mostImprovedOrdersByChange() {
    let changes: [Double?] = [0.05, 0.2, nil, -0.1, 0.1]
    let trends = changes.enumerated().map { index, change in
      MovementTrend(
        key: ProgressionKey(exerciseID: index == 0 ? exercise : ExerciseID()),
        metric: .estimatedMax,
        sparkline: [1],
        sixWeekChange: change,
        sessionCount: 2,
        stalledSessions: nil,
        latestDate: day(index)
      )
    }
    #expect(ProgressTrendAnalyzer.mostImproved(trends).compactMap(\.sixWeekChange) == [0.2, 0.1, 0.05])
  }
  @Test("Incremental replay preserves the full detector at tolerance edges and arbitrary rep counts",
    arguments: [true, false])
  func replayMatchesFullHistory(estimates: Bool) {
    let loads = [0.0, 40, 40.009, 40.01, 40.011, 42.5, 50, 100, 105, 1001]
    let reps = [1, 5, 8, 12, 13, 20, 999]
    let samples = (0..<350).map { index in
      s(day: index / 5, session: index / 5, kg: loads[(index * 7) % loads.count],
        reps: reps[(index * 11) % reps.count])
    }
    var index = RecordReplayIndex(samples: samples)
    var full: [PriorSetRecord] = []
    for sample in samples {
      let candidate = PersonalRecordDetector.Candidate(weightKg: sample.weightKg, reps: sample.reps)
      let expected = PersonalRecordDetector.records(for: candidate, history: full,
        increment: 5, estimatesOneRepMax: estimates)
      let actual = PersonalRecordDetector.records(for: candidate, history: index.comparisons(for: sample),
        increment: 5, estimatesOneRepMax: estimates)
      #expect(actual == expected)
      index.append(sample)
      full.append(PriorSetRecord(weightKg: sample.weightKg, reps: sample.reps, completedAt: sample.completedAt))
    }
  }

  @Test("Most improved ranks the better-supported gain first, and a stalled one after its peers")
  func mostImprovedRanksByConfidenceBeforePercentage() {
    func trend(_ change: Double, _ certainty: Certainty?, stalled: Int? = nil) -> MovementTrend {
      MovementTrend(
        key: ProgressionKey(exerciseID: ExerciseID()), metric: .estimatedMax, sparkline: [1, 2],
        sixWeekChange: change, sessionCount: 6, stalledSessions: stalled, latestDate: day(42),
        certainty: certainty)
    }
    // The card the review found on top: the biggest percentage, Low, and Stalled on one card.
    let lowAndStalled = trend(0.12, .low, stalled: 3)
    let moderate = trend(0.08, .moderate)
    let high = trend(0.03, .high)
    let moderateStalled = trend(0.09, .moderate, stalled: 3)
    let lowSteady = trend(0.05, .low)

    let ranked = ProgressTrendAnalyzer.mostImproved(
      [lowAndStalled, lowSteady, moderateStalled, moderate, high], limit: 5)
    #expect(ranked == [high, moderate, moderateStalled, lowSteady, lowAndStalled])
    // The strip of three never leads with, or even contains, the Low and Stalled one here.
    let top = ProgressTrendAnalyzer.mostImproved([lowAndStalled, moderate, high, lowSteady])
    #expect(top.first?.certainty != .low)
    #expect(!top.contains(lowAndStalled))
  }

  @Test("When every gain is equally sure, the bigger one is first and a stalled one follows")
  func equalConfidenceFallsBackToSizeThenStall() {
    func trend(_ change: Double, stalled: Int? = nil) -> MovementTrend {
      MovementTrend(
        key: ProgressionKey(exerciseID: ExerciseID()), metric: .estimatedMax, sparkline: [1, 2],
        sixWeekChange: change, sessionCount: 6, stalledSessions: stalled, latestDate: day(42),
        certainty: .moderate)
    }
    let big = trend(0.2, stalled: 3)
    let mid = trend(0.1)
    let small = trend(0.05)
    #expect(ProgressTrendAnalyzer.mostImproved([big, small, mid], limit: 3) == [mid, small, big])
  }

  @Test("Most improved compares only estimated maxima, never load or rep percentages")
  func mostImprovedDoesNotMixMetrics() {
    let trends = [TrendMetric.estimatedMax, .heaviestLoad, .repsAtTopLoad].enumerated().map { index, metric in
      MovementTrend(key: ProgressionKey(exerciseID: ExerciseID()), metric: metric, sparkline: [1, 2],
        sixWeekChange: Double(index + 1) * 0.1, sessionCount: 2, stalledSessions: nil, latestDate: day(42))
    }
    #expect(ProgressTrendAnalyzer.mostImproved(trends).map(\.metric) == [.estimatedMax])
  }

  @Test("Most improved ranks added-load changes separately from estimated-max changes")
  func addedLoadRankingsNeverCompeteWithEstimates() throws {
    func row(_ name: String, unknown: Bool, before: Double, after: Double) throws -> ProgressBoard.Entry {
      let trend = try #require(ProgressTrendAnalyzer.trend(
        key: ProgressionKey(exerciseID: ExerciseID()),
        samples: [s(day: 0, session: 0, kg: before, reps: 5), s(day: 42, session: 1, kg: after, reps: 5)],
        incrementKg: nil, estimatesOneRepMax: !unknown, assumesAddedLoad: unknown))
      return .init(row: .init(trend: trend, exerciseName: name), bodyPart: nil)
    }
    let board = ProgressBoard.make(try [
      row("Bench", unknown: false, before: 100, after: 110),
      row("Dip", unknown: true, before: 20, after: 30),
      row("Pull-up", unknown: true, before: 10, after: 12.5),
    ])
    #expect(board.mostImproved.map(\.exerciseName) == ["Bench"])
    #expect(board.mostImprovedAddedLoad.map(\.exerciseName) == ["Dip", "Pull-up"])
    #expect(board.mostImproved.allSatisfy { $0.trend.metric == .estimatedMax })
    #expect(board.mostImprovedAddedLoad.allSatisfy { $0.trend.metric == .addedLoad && $0.trend.certainty == .low })
  }

  @Test("Unknown unloaded work uses reps and cannot turn a changed top weight into a rep gain")
  func unknownUnloadedRepsRespectLoad() {
    let unloaded = ProgressTrendAnalyzer.trend(key: key(),
      samples: [s(day: 0, session: 0, kg: 0, reps: 8), s(day: 42, session: 1, kg: 0, reps: 13)],
      incrementKg: nil, estimatesOneRepMax: true, assumesAddedLoad: true)
    #expect(unloaded?.metric == .repsAtTopLoad)
    #expect(unloaded?.sparkline == [8, 13])
    #expect(unloaded?.sixWeekChange == 0.625)
    #expect(unloaded?.certainty == .low)
    let changed = ProgressTrendAnalyzer.trend(key: key(),
      samples: [s(day: 0, session: 0, kg: 10, reps: 8), s(day: 42, session: 1, kg: 0, reps: 13)],
      incrementKg: nil, estimatesOneRepMax: false, assumesAddedLoad: true)
    #expect(changed?.sixWeekChange == nil)
  }

}
