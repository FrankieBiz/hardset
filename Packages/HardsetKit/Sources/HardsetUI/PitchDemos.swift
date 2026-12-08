import HardsetCore
import SwiftUI

// MARK: - Page anatomy

/// The anatomy every pitch page shares so the three read as one set: a headline, a line or two of
/// plain copy, and one live element that is the real component with real behaviour, never a picture.
public struct PitchPage<Element: View>: View {
  private let title: String
  private let copy: String
  private let element: Element

  public init(title: String, copy: String, @ViewBuilder element: () -> Element) {
    self.title = title
    self.copy = copy
    self.element = element()
  }

  public var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.section) {
        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          Text(title)
            .hardsetText(.title)
            .foregroundStyle(Tokens.Color.chalk)
            .accessibilityAddTraits(.isHeader)
          Text(copy)
            .hardsetText(.label)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)
        }
        element
      }
      .padding(Tokens.Spacing.loose)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
  }
}

// MARK: - Pitch 1: one tap per set

/// "One tap per set." A real set row for "Chest press", filled in from last time's 60 kg for 10.
/// Tapping its check logs the set: the stamp and the one `clank` haptic the row plays when a set is
/// saved (the log moment, `LogMoment`), the figures going to full chalk, and the next row appearing
/// with its own prefill.
public struct PitchSetRowPage: View {
  private let unit: WeightUnit
  private let isFirstLogged: Bool

  /// - Parameter isFirstLogged: Starts with the first set already logged, for a capture.
  public init(unit: WeightUnit, isFirstLogged: Bool = false) {
    self.unit = unit
    self.isFirstLogged = isFirstLogged
  }

  public var body: some View {
    PitchPage(
      title: "One tap per set.",
      copy:
        "Weight and reps are already filled in from last time. If the set went as planned, one tap logs it."
    ) {
      PitchSetRowDemo(unit: unit, isFirstLogged: isFirstLogged)
    }
  }
}

/// The live element of pitch 1. Starts with the first row next up; logging it adds the second.
public struct PitchSetRowDemo: View {
  private let unit: WeightUnit
  @State private var first: SetEntryDraft
  @State private var second: SetEntryDraft
  @State private var firstLogged: Bool
  @State private var secondLogged = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// The set the demo says was done last time. Round in the unit it is read in: 60 kg, or 135 lb
  /// on a pounds phone, rather than a converted 132.28 lb.
  private static func lastTime(in unit: WeightUnit) -> PriorSetRecord {
    PriorSetRecord(
      weightKg: unit == .pounds ? WeightUnit.pounds.toKilograms(135) : 60,
      reps: 10, completedAt: Date().addingTimeInterval(-7 * 86_400))
  }

  private let lastTime: PriorSetRecord

  /// - Parameter isFirstLogged: Starts with the first set already logged, for a capture.
  public init(unit: WeightUnit, isFirstLogged: Bool = false) {
    self.unit = unit
    let last = Self.lastTime(in: unit)
    self.lastTime = last
    _first = State(initialValue: SetEntryDraft(suggestion: last))
    _second = State(initialValue: SetEntryDraft(suggestion: last))
    _firstLogged = State(initialValue: isFirstLogged)
  }

  /// What the demo asks of the lifter, in words above the row, so the filled check reads as
  /// something to tap and not as a set already done. It turns into what happened once they have.
  private var cue: (text: String, systemImage: String) {
    if secondLogged { return ("Both sets logged.", "checkmark.circle") }
    if firstLogged { return ("Logged. The next set is filled in the same way.", "hand.tap") }
    return ("Try it: tap the check at the end of the row.", "hand.tap")
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      Label(cue.text, systemImage: cue.systemImage)
        .hardsetText(.provenance)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
      Text("Chest press")
        .hardsetText(.headline)
        .foregroundStyle(Tokens.Color.chalk)
      SetRowView(
        draft: $first, ordinal: 0, isLogged: firstLogged, isNext: !firstLogged, unit: unit,
        previous: lastTime,
        onLog: {
          withAnimation(Tokens.Motion.adaptive(Tokens.Motion.reveal, reduceMotion: reduceMotion)) {
            firstLogged = true
          }
        })
      if firstLogged {
        SetRowView(
          draft: $second, ordinal: 1, isLogged: secondLogged, isNext: !secondLogged, unit: unit,
          previous: lastTime,
          onLog: { secondLogged = true }
        )
        .transition(.opacity)
      }
    }
  }
}

// MARK: - Pitch 2: honest numbers

/// "Honest numbers." An estimated one-rep max from the same 60 kg set at four rep counts. The
/// figure, the badge and the provenance line all come from the engine's own rule, so the four
/// segments walk high, moderate, low and not evaluated because `StrengthMath` says so, not because
/// the page does. High is reached only by the measured single: a formula's figure is never High.
public struct PitchEstimatePage: View {
  private let unit: WeightUnit
  private let initialReps: Int

  /// - Parameter initialReps: The segment selected first; a capture passes each in turn.
  public init(unit: WeightUnit, initialReps: Int = 3) {
    self.unit = unit
    self.initialReps = initialReps
  }

  public var body: some View {
    PitchPage(
      title: "Honest numbers.",
      copy:
        "Every estimate says how sure it is. When Hardset can't tell, it says so instead of guessing."
    ) {
      PitchEstimateDemo(unit: unit, initialReps: initialReps)
    }
  }
}

public struct PitchEstimateDemo: View {
  /// The reps shown, chosen so the engine's rule reaches every level: high at one (a measured
  /// single, the only High), moderate at three, low at twelve (low is only eleven and twelve), and
  /// not evaluated at fifteen.
  public static let repOptions = [1, 3, 12, 15]
  /// The weight of the set every segment shows, in kilograms.
  public static let weightKg = 60.0
  /// The load a pounds phone is shown. Chosen round in pounds (135 lb) rather than converted from
  /// 60 kg, which read "132.28 lb" on a page whose point is that the numbers are honest.
  public static let poundsWeightKg = WeightUnit.pounds.toKilograms(135)

  /// The set's load in `unit`: 60 kg, or the round 135 lb on a pounds phone.
  public static func weightKg(in unit: WeightUnit) -> Double {
    unit == .pounds ? poundsWeightKg : weightKg
  }

  private let unit: WeightUnit
  @State private var reps: Int

  public init(unit: WeightUnit, initialReps: Int = 3) {
    self.unit = unit
    _reps = State(initialValue: initialReps)
  }

  private var claim: Claim<Double> {
    StrengthMath.estimatedOneRepMax(weightKg: Self.weightKg(in: unit), reps: reps)
  }

  /// "1 rep", "3 reps".
  private static func repsLabel(_ reps: Int) -> String {
    reps == 1 ? "1 rep" : "\(reps) reps"
  }

  public var body: some View {
    let claim = claim
    let loadKg = Self.weightKg(in: unit)
    // A single is the observation itself, so it says "measured"; every other rep count is the
    // formula's estimate.
    let kind = claim.source.id == StrengthMath.measuredSource.id ? "measured" : "estimated"
    let setReps = Self.repsLabel(reps)
    VStack(alignment: .leading, spacing: Tokens.Spacing.loose) {
      Text("\(LoadText.entered(loadKg, in: unit)) \(unit.abbreviation) for \(setReps)")
        .hardsetText(.provenance)
        .foregroundStyle(Tokens.Color.chalkDim)
      if let value = claim.value {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.tight) {
          Text(LoadText.estimate(value, in: unit))
            .hardsetText(.readout)
            .foregroundStyle(Tokens.Color.chalk)
            .contentTransition(.numericText())
          Text("\(unit.abbreviation), \(kind) one-rep max")
            .hardsetText(.unit)
            .foregroundStyle(Tokens.Color.chalkDim)
        }
      } else {
        // No figure, and in its place the rule that withholds it, from the engine's own constant.
        // Not `UnevaluatedReadout`: its "Not evaluated" heading and its range sentence repeated the
        // badge under it and the source line under the segments, so the page said each twice.
        Text(HonestyCopy.repsCeilingLine())
          .hardsetText(.title)
          .monospacedDigit()
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
      CertaintyBadge(
        level: CertaintyLevel(claim.certainty), methodology: claim.source.methodology,
        citation: claim.source.citation)
      // A word above the segments says they are there to be tried; a segmented control alone read
      // as a setting the page had already made.
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        Text("Try another rep count")
          .hardsetText(.sectionHeader)
          .foregroundStyle(Tokens.Color.chalk)
        HardsetSegmentedControl(
          selection: $reps,
          segments: Self.repOptions.map { HardsetSegment(Self.repsLabel($0), value: $0) },
          // Four equal columns at an accessibility size left "rep" and an orphaned "s".
          accessibilityColumns: 2)
      }
      Text("\(claim.source.title). \(claim.source.validRange ?? "")")
        .hardsetText(.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: - Pitch 3: rest that keeps time

/// "Rest that keeps time." The real rest bar counting down from 90 seconds, with the four controls
/// live and each giving the selection haptic, over an in-memory timer that never touches the
/// lifter's own rest.
public struct PitchRestPage: View {
  private let timer: DemoRestTimer

  /// - Parameter timer: Defaults to a fresh 90 second rest; a capture passes a paused one.
  public init(timer: DemoRestTimer = DemoRestTimer()) {
    self.timer = timer
  }

  public var body: some View {
    PitchPage(
      title: "Rest that keeps time.",
      copy:
        "Choose a rest once for each movement. Logging a working set starts it, and it runs as an alarm, so it ends on time with the phone in your pocket."
    ) {
      VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
        Label("Try it: add 15 seconds, pause or skip.", systemImage: "hand.tap")
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
        PitchRestDemo(timer: timer)
      }
    }
  }
}

public struct PitchRestDemo: View {
  @State private var timer: DemoRestTimer

  /// - Parameter timer: Defaults to a fresh 90 second rest; a capture passes a paused one.
  public init(timer: DemoRestTimer = DemoRestTimer()) {
    _timer = State(initialValue: timer)
  }

  public var body: some View {
    RestBarView(
      state: timer.state,
      onAdjust: { timer.adjust(by: $0) },
      onPauseResume: { timer.pauseOrResume() },
      onSkip: { timer.skip() }
    )
    .sensoryFeedback(Tokens.Haptic.selection, trigger: timer.commands)
    .task {
      // A slow tick so a rest that runs out starts again: the demo is never left on an empty bar.
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .seconds(1))
        } catch {
          return
        }
        timer.restartIfElapsed()
      }
    }
  }
}
