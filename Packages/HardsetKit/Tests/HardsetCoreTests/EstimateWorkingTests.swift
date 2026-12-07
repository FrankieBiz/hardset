import Foundation
import Testing

@testable import HardsetCore

@Suite("Worked from: an estimated one-rep max")
struct EstimateWorkingTests {
  let epoch = Date(timeIntervalSince1970: 1_700_000_000)  // 14 Nov 2023, 22:13:20 UTC
  let exercise = ExerciseID()
  let hammer = MachineID()
  let cybex = MachineID()
  let format = WorkedFromFormat(
    unit: .kilograms, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)

  private func at(_ minutes: Int, day: Int = 0) -> Date {
    epoch.addingTimeInterval(Double(day) * 86_400 + Double(minutes) * 60)
  }

  private func sample(
    _ session: SessionID, _ kg: Double, _ reps: Int, minute: Int, day: Int = 0,
    machine: MachineID? = nil, imported: Bool = false
  ) -> ProgressionSample {
    ProgressionSample(
      sessionID: session, machineID: machine, weightKg: kg, reps: reps,
      completedAt: at(minute, day: day), isImported: imported)
  }

  private func label(_ key: ProgressionKey) -> String {
    if key.isImported { return "Imported · machine not recorded" }
    switch key.machineID {
    case hammer: return "Hammer Strength"
    case cybex: return "Cybex"
    default: return "Free weight"
    }
  }

  private func derive(
    _ key: ProgressionKey, _ session: SessionID, _ samples: [ProgressionSample],
    warmups: [ProgressionSample] = [], estimates: Bool = true, addedLoad: Bool = false
  ) -> EstimateWorking? {
    EstimateWorking.derive(
      key: key, sessionID: session, samples: samples, warmups: warmups,
      estimatesOneRepMax: estimates, assumesAddedLoad: addedLoad, label: label)
  }

  // MARK: - Which sets, what credit, what was left out

  @Test("A known session names the set that is the figure, the set below it, and the set it left out")
  func knownSession() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(session, 100, 8, minute: 5, machine: hammer),
          sample(session, 60, 15, minute: 10, machine: hammer),
        ]))

    #expect(working.figureKg == StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 8).value)
    #expect(working.certainty == .moderate)
    #expect(working.entries.map(\.standing) == [.counted, .figure, .excluded(.aboveRepLimit(reps: 15))])
    #expect(working.entries.map(\.reps) == [5, 8, 15])
    #expect(working.entries[2].estimateKg == nil)

    let account = working.account(format: format)
    #expect(account.title == "Estimated one-rep max")
    #expect(account.figure == "126.5 kg")
    #expect(account.figureCaption == "Moderate confidence · Hammer Strength · Nov 14, 2023")
    #expect(account.ruleHeading == "Formula")
    #expect(account.rule.contains("weight × (1 + reps ÷ 30)"))
    #expect(account.rule.contains("Sets above 12 reps are not estimated."))
    #expect(account.rule.contains("nearest 0.5 kg"))
    // A formula is never high: only a single, which is measured, is. The words come from the engine.
    #expect(account.rule.contains("Confidence follows the set: 1 rep is high, 2 to 10 reps is moderate, 11 to 12 reps is low."))
    // A machine's figure is on that machine's scale; the machine's type is not recorded, so it says
    // what the number is without naming a kind.
    #expect(account.rule.hasSuffix("On this machine's scale: each load is taken as labelled on the machine, not measured at the handle."))

    let fed = try #require(account.sections.first { $0.id == "fed" })
    #expect(fed.lines.map(\.headline) == ["100 kg × 5", "100 kg × 8"])
    #expect(fed.lines.map(\.standing) == [.counted, .produced])
    #expect(fed.lines[0].detail == "100 × (1 + 5 ÷ 30) → 116.5 kg. Below the figure.")
    #expect(fed.lines[1].detail == "100 × (1 + 8 ÷ 30) → 126.5 kg. This set is the figure.")
    #expect(fed.lines[1].context == "Nov 14, 2023 · Hammer Strength")

    let left = try #require(account.sections.first { $0.id == "left" })
    #expect(left.lines.count == 1)
    #expect(left.lines[0].headline == "60 kg × 15")
    #expect(left.lines[0].standing == .excluded)
    #expect(left.lines[0].detail == "Left out: 15 reps is above 12, where no one-rep max is estimated.")
  }

  @Test("A set from the same session on another machine is listed as left out, with the machine")
  func otherMachineInSameSession() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(session, 140, 3, minute: 20, machine: cybex),
        ]))

    #expect(working.entries.count == 2)
    #expect(working.entries[1].standing == .excluded(.otherSeries(label: "Cybex", isImported: false)))
    #expect(working.entries[1].seriesLabel == "Cybex")
    // The heavier set on the other machine did not move the figure.
    #expect(working.figureKg == StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 5).value)
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(
      left.lines[0].detail
        == "Left out: logged on Cybex. Each machine has its own line, so this set does not feed this one.")
  }

  @Test("Sets in other sessions on other equipment, or imported, are counted and named, never mixed in")
  func otherSeriesAreCounted() throws {
    let session = SessionID()
    let earlier = SessionID()
    let imported = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(earlier, 120, 5, minute: 0, day: -7, machine: cybex),
          sample(earlier, 120, 4, minute: 5, day: -7, machine: cybex),
          sample(imported, 130, 5, minute: 0, day: -30, imported: true),
        ]))

    #expect(working.setsOnOtherSeries == 3)
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(left.lines.map(\.headline) == ["3 sets on other equipment"])
    #expect(left.lines[0].standing == .excluded)
  }

  @Test("Warm-ups in the session are listed as left out, even the heaviest one")
  func warmupsAreListed() throws {
    let session = SessionID()
    let other = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [sample(session, 100, 5, minute: 10, machine: hammer)],
        warmups: [
          sample(session, 150, 3, minute: 0, machine: hammer),
          sample(other, 60, 10, minute: 0, day: -3, machine: hammer),
        ]))

    #expect(working.entries.map(\.standing) == [.excluded(.warmup), .figure])
    // The warm-up from another session is not this session's to list.
    #expect(working.entries.count == 2)
    #expect(working.figureKg == StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 5).value)
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(left.lines[0].detail == "Left out: a warm-up. Warm-ups are never counted.")
  }

  @Test("A session with nothing left out says so, and still states what is never mixed in")
  func nothingLeftOut() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(derive(key, session, [sample(session, 100, 5, minute: 0, machine: hammer)]))
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(left.lines.isEmpty)
    #expect(left.note?.hasPrefix("Nothing in this session was left out.") == true)
    #expect(left.note?.contains("Warm-ups, other machines and imported history") == true)
  }

  @Test("A single is taken as measured, not estimated, and keeps high certainty")
  func measuredSingle() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(derive(key, session, [sample(session, 140, 1, minute: 0, machine: hammer)]))

    #expect(working.figureKg == 140)
    #expect(working.certainty == .high)
    #expect(working.entries[0].isMeasuredSingle)
    let account = working.account(format: format)
    #expect(account.figure == "140 kg")
    #expect(
      account.sections[0].lines[0].detail == "A single is taken as measured: 140 kg. This set is the figure.")
  }

  @Test("Two sets that estimate the same share the figure, and the account says so")
  func tiedSets() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 80, 6, minute: 0, machine: hammer),
          sample(session, 80, 6, minute: 5, machine: hammer),
        ]))
    #expect(working.figureSetCount == 2)
    let fed = try #require(working.account(format: format).sections.first { $0.id == "fed" })
    #expect(fed.note == "2 sets share the highest estimate.")
    #expect(fed.lines.allSatisfy { $0.detail.hasSuffix("This set ties for the figure.") })
  }

  @Test("A session of high-rep sets has no figure, and every set is listed as left out with why")
  func noEstimate() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 50, 15, minute: 0, machine: hammer),
          sample(session, 50, 20, minute: 5, machine: hammer),
        ]))
    #expect(working.figureKg == nil)
    #expect(working.certainty == .unevaluated)
    let account = working.account(format: format)
    #expect(account.figure == "No estimate")
    #expect(account.sections.map(\.id) == ["left"])
    #expect(account.sections[0].lines.count == 2)
    #expect(account.spoken.contains("no estimate"))
    #expect(account.spoken.contains("No set in this session could be estimated."))
  }

  @Test("A load of zero, or one no lift reaches, is left out as a load and not blamed on the reps")
  func implausibleLoads() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 0, 8, minute: 0, machine: hammer),
          sample(session, 1_500, 5, minute: 5, machine: hammer),
          sample(session, 100, 5, minute: 10, machine: hammer),
        ]))
    #expect(working.entries.map(\.standing) == [.excluded(.implausibleLoad), .excluded(.implausibleLoad), .figure])
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(left.lines[0].detail == "Left out: a load of zero, or above 1000 kg, is not estimated.")
  }

  @Test("A movement that is not estimated lists every set as left out and says which kind of movement")
  func movementNotEstimated() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: nil)
    let sets = [sample(session, 20, 8, minute: 0)]

    let bodyweight = try #require(derive(key, session, sets, estimates: false))
    #expect(bodyweight.figureKg == nil)
    #expect(bodyweight.entries[0].standing == .excluded(.movementNotEstimated(assumesAddedLoad: false)))
    #expect(
      bodyweight.account(format: format).sections[0].lines[0].detail
        == "Left out: body mass is not recorded with each set, so a one-rep max is not estimated for bodyweight movements.")

    let unknown = try #require(derive(key, session, sets, estimates: false, addedLoad: true))
    #expect(unknown.entries[0].standing == .excluded(.movementNotEstimated(assumesAddedLoad: true)))
    #expect(
      unknown.account(format: format).sections[0].lines[0].detail
        == "Left out: equipment not set, so no max is estimated. Set it in Library, on the Train tab.")
  }

  @Test("A formula's figure is never high, and the words that say so are the estimator's own ladder")
  func confidenceIsTheCappedLadder() throws {
    let ladder = EstimateWorking.confidenceLadder()
    #expect(ladder == "Confidence follows the set: 1 rep is high, 2 to 10 reps is moderate, 11 to 12 reps is low.")
    for reps in 1...StrengthMath.maximumEstimableReps {
      let session = SessionID()
      let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
      let working = try #require(derive(key, session, [sample(session, 100, reps, minute: 0, machine: hammer)]))
      // Only a measured single is high; nothing a formula produced is.
      #expect((working.certainty == .high) == (reps == 1), "\(reps) reps")
      // The account's confidence is what the estimator says for that set, not a second ladder.
      #expect(working.certainty == StrengthMath.estimatedOneRepMax(weightKg: 100, reps: reps).certainty)
      // And the ladder text, read back, places this rep count at that level.
      let phrases = ladder.dropFirst("Confidence follows the set: ".count).dropLast().components(separatedBy: ", ")
      let level = try #require(phrases.first { phrase in
        let numbers = phrase.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard let low = numbers.first, let high = numbers.last else { return false }
        return (low...high).contains(reps)
      })
      #expect(level.hasSuffix("is \(working.certainty.rawValue)"), "\(reps) reps")
    }
  }

  @Test("An imported set in the same session is left out as imported history, never as a machine")
  func importedSetsAreNamedAsImported() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(session, 90, 5, minute: 5, imported: true),
        ]))
    #expect(
      working.entries[1].standing == .excluded(.otherSeries(label: "Imported · machine not recorded", isImported: true)))
    let left = try #require(working.account(format: format).sections.first { $0.id == "left" })
    #expect(
      left.lines[0].detail
        == "Left out: imported history. It is a line of its own and is never joined to a machine's, so this set does not feed this one.")
  }

  @Test("Imported history has a working of its own, from its own sets, and a movement still unset is explained")
  func importedSeriesHasItsOwnWorking() throws {
    let session = SessionID()
    let logged = SessionID()
    let imported = ProgressionKey(exerciseID: exercise, machineID: nil, isImported: true)
    let samples = [
      sample(session, 110, 5, minute: 0, imported: true),
      // Logged on another machine the same day: a different series, listed as left out.
      sample(logged, 100, 5, minute: 30, machine: hammer),
    ]
    let working = try #require(derive(imported, session, samples))
    #expect(working.seriesLabel == "Imported · machine not recorded")
    #expect(working.figureKg == StrengthMath.estimatedOneRepMax(weightKg: 110, reps: 5).value)
    #expect(working.setsOnOtherSeries == 1)
    #expect(working.account(format: format).figureCaption.contains("Imported · machine not recorded"))

    // Declared nothing yet: no estimate, and the way to end that is the one Progress gives.
    let unset = try #require(derive(imported, session, samples, estimates: false, addedLoad: true))
    #expect(unset.figureKg == nil)
    #expect(
      unset.account(format: format).sections[0].lines[0].detail
        == "Left out: equipment not set, so no max is estimated. Set it in Library, on the Train tab.")
  }

  @Test("A session the series does not have has no working")
  func unknownSession() {
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    #expect(derive(key, SessionID(), [sample(SessionID(), 100, 5, minute: 0, machine: hammer)]) == nil)
  }

  // MARK: - The same calculation as the chart

  /// The point of the design: the figure in the account is the point on the chart, set for set.
  @Test("Every point the analyser draws has a working with the same figure and the same certainty")
  func parityWithTheChart() throws {
    var generator = SplitMix(seed: 7)
    let machines: [MachineID?] = [hammer, cybex, nil]
    let sessions = (0..<14).map { _ in SessionID() }
    var samples: [ProgressionSample] = []
    for (index, session) in sessions.enumerated() {
      let machine = machines[index % 3]
      for setIndex in 0..<Int.random(in: 2...5, using: &generator) {
        samples.append(
          sample(
            session, Double(Int.random(in: 8...60, using: &generator)) * 2.5,
            Int.random(in: 1...20, using: &generator), minute: setIndex * 4, day: index * 3,
            machine: machine, imported: index == 13))
      }
    }

    let series = ProgressionAnalyzer.series(from: samples, exerciseID: exercise)
    #expect(!series.isEmpty)
    var compared = 0
    for one in series {
      for point in one.points {
        let working = try #require(derive(one.key, point.sessionID, samples))
        #expect(working.figureKg == point.bestEstimatedOneRepMaxKg)
        #expect(working.date == point.date)
        if point.bestEstimatedOneRepMaxKg != nil {
          #expect(working.certainty == point.bestEstimateCertainty)
          #expect(working.figureSetCount >= 1)
        } else {
          #expect(working.figureSetCount == 0)
        }
        compared += 1
      }
    }
    #expect(compared == series.reduce(0) { $0 + $1.points.count })
  }

  @Test("The working behind a legend's latest figure is the latest session that has an estimate")
  func latestMatchesTheLegend() throws {
    let older = SessionID()
    let newest = SessionID()
    let noEstimate = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let samples = [
      sample(older, 100, 5, minute: 0, day: -14, machine: hammer),
      sample(newest, 105, 5, minute: 0, day: -7, machine: hammer),
      // A later session with only high-rep work draws no point, so it is not the latest figure.
      sample(noEstimate, 50, 20, minute: 0, machine: hammer),
    ]
    let working = try #require(
      EstimateWorking.deriveLatest(
        key: key, samples: samples, estimatesOneRepMax: true, label: label))
    #expect(working.sessionID == newest)

    let series = ProgressionAnalyzer.series(from: samples, exerciseID: exercise)
    let lastWithEstimate = series[0].points.last { $0.bestEstimatedOneRepMaxKg != nil }
    #expect(working.sessionID == lastWithEstimate?.sessionID)
    #expect(working.figureKg == lastWithEstimate?.bestEstimatedOneRepMaxKg)
  }

  // MARK: - Words

  @Test("Pounds are shown in pounds and the estimate rounds to a pound")
  func pounds() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(derive(key, session, [sample(session, 100, 5, minute: 0, machine: hammer)]))
    let lb = WorkedFromFormat(
      unit: .pounds, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
    let account = working.account(format: lb)
    #expect(account.figure == "257 lb")
    #expect(account.rule.contains("nearest 1 lb"))
    #expect(account.sections[0].lines[0].headline == "220.5 lb × 5")
  }

  @Test("The day is the day in the lifter's own time zone")
  func dayInTheLiftersTimeZone() {
    let late = Date(timeIntervalSince1970: 1_700_000_000)  // 22:13 UTC on 14 Nov
    let auckland = WorkedFromFormat(
      unit: .kilograms, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "Pacific/Auckland")!)
    #expect(format.day(late) == "Nov 14, 2023")
    #expect(auckland.day(late) == "Nov 15, 2023")
  }

  @Test("What is read aloud is sentences: no multiplication sign, no arrow, no table")
  func spokenIsProse() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(session, 100, 8, minute: 5, machine: hammer),
          sample(session, 60, 15, minute: 10, machine: hammer),
        ],
        warmups: [sample(session, 40, 10, minute: -5, machine: hammer)]))
    let account = working.account(format: format)

    #expect(
      account.spoken
        == "Estimated one-rep max, 126.5 kilograms, Moderate confidence, Hammer Strength, Nov 14, 2023. "
        + "It comes from 100 kilograms for 8 reps. 2 sets counted, 2 left out. "
        + "Seven published formulas give 120 to 127.5 kilograms. "
        + "That is how far the formulas disagree, not the error of this estimate.")
    let spoken = account.sections.flatMap(\.lines).map(\.spoken)
    for text in spoken + [account.spoken] {
      #expect(!text.contains("×") && !text.contains("÷") && !text.contains("→"))
    }
    #expect(
      spoken.contains(
        "100 kilograms for 8 reps on Nov 14, 2023, Hammer Strength. "
          + "100 times one plus 8 over 30 comes to 126.5 kilograms. This set is the figure."))
  }

  @Test("The rounding the account states is the rounding the figure gets")
  func roundingIsStatedTruthfully() {
    #expect(StrengthMath.displayRounded(116.67, in: .kilograms) == 116.5)
    #expect(StrengthMath.displayRounded(116.67, in: .pounds) == 257)
    #expect(StrengthMath.epleyRepsDivisor == 30)
    #expect(
      StrengthMath.estimatedOneRepMax(weightKg: 90, reps: 6).value == 90 * (1 + 6 / StrengthMath.epleyRepsDivisor))
  }

  // MARK: - Other formulas, and the machine's scale

  private func working(
    _ kg: Double, _ reps: Int, machine: MachineID? = nil, loadType: MachineLoadType = .unknown
  ) throws -> EstimateWorking {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: machine)
    return try #require(
      EstimateWorking.derive(
        key: key, sessionID: session, samples: [sample(session, kg, reps, minute: 0, machine: machine)],
        estimatesOneRepMax: true, loadType: loadType, label: label))
  }

  @Test("An estimated max says how far seven published formulas disagree, and that it is not the error")
  func otherFormulasLine() throws {
    let account = try working(100, 5, machine: hammer).account(format: format)
    let section = try #require(account.sections.first { $0.id == "other-formulas" })
    #expect(section.heading == "Other formulas")
    #expect(section.lines.isEmpty)
    let note = try #require(section.note)
    // 100 kg for 5 reps: 112.5 to 119.01 kg across the seven, shown to the nearest 0.5 kg.
    #expect(note.hasPrefix("Seven published formulas give 112.5–119 kg."))
    #expect(note.contains("disagreement between formulas, not the estimate's error"))
    #expect(note.contains("Epley, Brzycki, Lander, Lombardi, Mayhew, O'Conner and Wathan"))
    #expect(account.spoken.contains("Seven published formulas give 112.5 to 119 kilograms."))
    // It sits after the sections that were always there, so none of them moves.
    #expect(account.sections.map(\.id) == ["fed", "left", "other-formulas"])
  }

  @Test("The line is the figure set's own load and reps through StrengthMath.formulaRange")
  func otherFormulasLineIsComputed() throws {
    for reps in [3, 5, 8, 10, 12] {
      let account = try working(100, reps).account(format: format)
      let range = try #require(StrengthMath.formulaRange(weightKg: 100, reps: reps))
      let low = LoadText.estimate(range.lowerBound, in: .kilograms, locale: format.locale)
      let high = LoadText.estimate(range.upperBound, in: .kilograms, locale: format.locale)
      let note = try #require(account.sections.first { $0.id == "other-formulas" }?.note)
      #expect(note.hasPrefix("Seven published formulas give \(low)–\(high) kg."), "\(reps) reps")
    }
  }

  @Test("In pounds the range is in pounds, rounded as every estimate is")
  func otherFormulasLineInPounds() throws {
    let pounds = WorkedFromFormat(
      unit: .pounds, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
    let note = try #require(
      try working(100, 5).account(format: pounds).sections.first { $0.id == "other-formulas" }?.note)
    // 112.5 kg is 248.0 lb and 119.01 kg is 262.4 lb.
    #expect(note.hasPrefix("Seven published formulas give 248–262 lb."))
  }

  @Test("The line is about the set that is the figure, not the set with the most reps")
  func otherFormulasLineFollowsTheFigureSet() throws {
    let session = SessionID()
    let key = ProgressionKey(exerciseID: exercise, machineID: hammer)
    let working = try #require(
      derive(
        key, session,
        [
          sample(session, 100, 5, minute: 0, machine: hammer),
          sample(session, 60, 12, minute: 5, machine: hammer),
        ]))
    // 100 x 5 estimates 116.7 kg and 60 x 12 estimates 84 kg, so the five-rep set is the figure.
    let note = try #require(working.account(format: format).sections.first { $0.id == "other-formulas" }?.note)
    #expect(note.hasPrefix("Seven published formulas give 112.5–119 kg."))
  }

  @Test("No line for a measured single, no estimate, or an estimate with nothing to compare")
  func noOtherFormulasLine() throws {
    let single = try working(100, 1).account(format: format)
    #expect(single.sections.contains { $0.id == "other-formulas" } == false)
    #expect(single.spoken.contains("published formulas") == false)

    let tooLong = try working(60, 15).account(format: format)
    #expect(tooLong.figure == "No estimate")
    #expect(tooLong.sections.contains { $0.id == "other-formulas" } == false)
  }

  @Test("The line does not change the figure or its confidence")
  func otherFormulasLeavesTheFigureAlone() throws {
    let account = try working(100, 5, machine: hammer).account(format: format)
    #expect(account.figure == "116.5 kg")
    #expect(account.figureCaption.hasPrefix("Moderate confidence"))
  }

  @Test("A machine's estimate says it is on that machine's scale, in the load type's own words")
  func machineScaleWording() throws {
    let types: [(MachineLoadType, String)] = [
      (.unknown, "On this machine's scale: each load is taken as labelled on the machine, not measured at the handle."),
      (.selectorized, "On this machine's scale: each load is taken as labelled on the machine's weight stack, not measured at the handle."),
      (.cable, "On this machine's scale: each load is taken as labelled on the machine's weight stack, not measured at the handle."),
      (.plateLoaded, "On this machine's scale: each load is taken as the plates you added, not measured at the handle."),
      (.smith, "On this machine's scale: each load is taken as the plates you added, not measured at the handle."),
    ]
    for (type, sentence) in types {
      let account = try working(100, 5, machine: hammer, loadType: type).account(format: format)
      #expect(account.rule.hasSuffix(sentence), "\(type)")
    }
  }

  @Test("The default load type is unknown, and it still says what the number is")
  func machineScaleDefaultsToUnknown() throws {
    let account = try working(100, 5, machine: hammer).account(format: format)
    #expect(account.rule.contains("labelled on the machine"))
    #expect(account.rule.contains("not measured at the handle"))
  }

  @Test("A series with no machine, or imported history, names no machine's scale")
  func noMachineNoScale() throws {
    #expect(try working(100, 5).account(format: format).rule.contains("scale") == false)
    let imported = ProgressionKey(exerciseID: exercise, machineID: nil, isImported: true)
    let session = SessionID()
    let history = try #require(
      EstimateWorking.derive(
        key: imported, sessionID: session, samples: [sample(session, 100, 5, minute: 0, imported: true)],
        estimatesOneRepMax: true, loadType: .plateLoaded, label: label))
    #expect(history.machineLoadType == nil)
    #expect(history.account(format: format).rule.contains("scale") == false)
  }

  @Test("The load type changes words only: the figure, certainty and sets are identical for every type")
  func loadTypeNeverChangesTheArithmetic() throws {
    let baseline = try working(100, 5, machine: hammer, loadType: .unknown)
    for type in MachineLoadType.allCases {
      let other = try working(100, 5, machine: hammer, loadType: type)
      #expect(other.figureKg == baseline.figureKg)
      #expect(other.certainty == baseline.certainty)
      #expect(other.entries.map(\.estimateKg) == baseline.entries.map(\.estimateKg))
    }
  }
}

/// A seeded generator, so the parity test sees the same sets on every run and every platform.
struct SplitMix: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
