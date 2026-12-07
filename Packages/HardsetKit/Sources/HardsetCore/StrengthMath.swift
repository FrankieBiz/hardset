import Foundation

/// One-rep-max estimation that refuses to answer outside the range it was validated on.
///
/// The reference app applied raw Epley to anything with `reps <= 30`, so 60 kg x 25 reps
/// reported a 110 kg e1RM -- arithmetically faithful to the formula and physiologically
/// nonsense. Epley was fitted on low-rep sets; past roughly a dozen reps the estimate is
/// dominated by conditioning rather than maximal strength. Beyond that bound this returns
/// `.unevaluated` instead of a confident number.
public enum StrengthMath {
  /// Highest rep count still eligible for an estimate. Above this, the honest answer is
  /// that a set this long does not predict a one-rep max.
  public static let maximumEstimableReps = 12

  /// Highest rep count that still earns Moderate. Past it a formula's estimate is Low, and past
  /// `maximumEstimableReps` there is none.
  public static let maximumModerateReps = 10

  /// Sanity ceiling. Above this the input is a data-entry error, not a lift.
  public static let implausibleWeightKg: Double = 1_000

  /// The 30 in Epley's weight x (1 + reps / 30). Named so the working shown to a lifter states the
  /// same constant the arithmetic applies, rather than a second copy of it.
  public static let epleyRepsDivisor: Double = 30

  public static let measuredSource = EvidenceSource(
    id: "one-rep-max.measured",
    title: "Measured single",
    methodology:
      "A completed single at this load is reported directly. No estimation is involved.",
    citation: nil,
    validRange: "Exactly 1 repetition."
  )

  public static let epleySource = EvidenceSource(
    id: "one-rep-max.epley",
    title: "Epley one-rep-max estimate",
    methodology:
      "Estimated from a completed set with the Epley formula, weight x (1 + reps / 30). This is "
      + "a plan-structure heuristic for comparing loads over time, not a measurement of maximal "
      + "strength. The choice of formula is not where the error is: from 2 to 12 repetitions, "
      + "Epley's figure sits within about 1.5% of the median of seven common published equations "
      + "(computed from their published coefficients; the seven together span about 6% to 13%). "
      + "The error that matters is between people and between exercises, and it grows with "
      + "repetitions. In one study of 70 adults the standard error of a one-rep max predicted from "
      + "a 5-repetition max was 2.98 kg on the chest press and 16.16 kg on the leg press "
      + "(Reynolds et al., 2006); accuracy was better under 10 repetitions to fatigue "
      + "(Mayhew et al., 2008); and repetitions at a given percentage of a one-rep max differ "
      + "between people and between exercises (Nuzzo et al., 2024). Every equation of this kind "
      + "also assumes the set was taken to failure, so a set stopped short understates the true "
      + "max. A formula's figure is therefore never reported with high "
      + "confidence: it is moderate up to 10 repetitions, low at 11 and 12, and no estimate is "
      + "produced above 12. The 10-repetition boundary is supported by that research; low at 11 "
      + "and 12 and nothing above is Hardset's own extrapolation, not a cited cut. "
      + "Only a measured single is high.",
    citation:
      "Epley, B. (1985). Poundage Chart. Boyd Epley Workout. Reynolds, J. M., Gordon, T. J. & "
      + "Robergs, R. A. (2006). J Strength Cond Res 20(3):584. Mayhew, J. L. et al. (2008). "
      + "J Strength Cond Res 22(5):1570. Nuzzo, J. L. et al. (2024). Sports Med 54(2):303.",
    validRange: "2-12 repetitions, sub-maximal to maximal effort."
  )

  /// Estimated one-rep max in kilograms, with certainty attached.
  ///
  /// Returns `.unevaluated` for non-positive input, implausible loads, and any set longer
  /// than `maximumEstimableReps`. There is no neutral fallback value.
  ///
  /// Certainty is decided here, beside the figure, and nowhere else: every surface that states how
  /// sure an estimate is reads `Claim.certainty` from this result. A formula's figure is capped at
  /// Moderate, because the error that matters is between people and between exercises and no choice
  /// of formula removes it (see `epleySource`); a measured single is the only High. The figure stays
  /// a point because `Claim<Double>` carries one value and every chart, record and trend reads it as
  /// one, and a drawn band would imply a calibrated interval nothing supports; the cap is what keeps
  /// that point from claiming more than it knows. How far the published formulas disagree is shown
  /// separately by `formulaRange(weightKg:reps:)`, and is not the estimate's error.
  ///
  /// The rep boundaries are not all equally supported. Moderate up to 10 repetitions is directly
  /// supported by the validation studies cited in `epleySource`; Low at 11 and 12 and nothing above
  /// is Hardset's own extrapolation from them, not a cited cut.
  public static func estimatedOneRepMax(weightKg: Double, reps: Int) -> Claim<Double> {
    guard weightKg > 0, weightKg <= implausibleWeightKg, reps >= 1 else {
      return .unevaluated(source: epleySource)
    }

    // A single at this load is not an estimate -- it is the observation itself.
    if reps == 1 {
      return Claim(weightKg, certainty: .high, source: measuredSource)
    }

    guard reps <= maximumEstimableReps else {
      return .unevaluated(source: epleySource)
    }

    let estimate = weightKg * (1.0 + Double(reps) / epleyRepsDivisor)

    // A formula is never High. Past the Moderate band, certainty keeps falling with the distance
    // from the low-rep region the equation was fitted on.
    let certainty: Certainty = reps <= maximumModerateReps ? .moderate : .low

    return Claim(estimate, certainty: certainty, source: epleySource)
  }

  /// The reps at which a one-rep max is first estimated from a set; a single is measured instead.
  static let minimumEstimableReps = 2

  /// The seven common reps-to-one-rep-max equations, as a multiplier on the load lifted, for a set
  /// of `reps` repetitions to failure. Epley's divisor is the constant the estimate itself applies.
  /// The others are the published coefficient forms: Brzycki (1993), Lander (1985), Lombardi
  /// (1989), Mayhew (1992), O'Conner (1989) and Wathan (1994).
  static func publishedMultipliers(reps: Double) -> [(name: String, multiplier: Double)] {
    [
      ("Epley", 1 + reps / epleyRepsDivisor),
      ("Brzycki", 36 / (37 - reps)),
      ("Lander", 100 / (101.3 - 2.67123 * reps)),
      ("Lombardi", pow(reps, 0.10)),
      ("Mayhew", 100 / (52.2 + 41.9 * exp(-0.055 * reps))),
      ("O'Conner", 1 + 0.025 * reps),
      ("Wathan", 100 / (48.8 + 53.8 * exp(-0.075 * reps))),
    ]
  }

  /// The seven formulas `formulaRange(weightKg:reps:)` runs, by name.
  public static var publishedFormulaNames: [String] {
    publishedMultipliers(reps: 2).map(\.name)
  }

  /// The lowest and highest one-rep max, in kilograms, that seven published equations give for the
  /// same load and reps: how far the formulas disagree with one another.
  ///
  /// This is disagreement between models and is not the estimate's error, which is between people
  /// and between exercises and is larger (see `epleySource`). It does not change the estimate, it
  /// is not a band around it, and it implies no coverage. `nil` where the estimate itself is not
  /// made from a formula: a single, which is measured, any set above `maximumEstimableReps`, and a
  /// load the estimator refuses.
  public static func formulaRange(weightKg: Double, reps: Int) -> ClosedRange<Double>? {
    guard weightKg > 0, weightKg <= implausibleWeightKg,
      reps >= minimumEstimableReps, reps <= maximumEstimableReps
    else { return nil }
    let estimates = publishedMultipliers(reps: Double(reps)).map { weightKg * $0.multiplier }
    guard let low = estimates.min(), let high = estimates.max() else { return nil }
    return low...high
  }

  /// Display rounding. Never two decimals: a load estimate implying 10 g precision reads
  /// as a measurement, which is exactly the impression guideline 1.4.1 penalises.
  /// Kilograms round to the nearest 0.5; pounds to the nearest 1.
  ///
  /// Conversion goes through `WeightUnit` rather than a local factor. This function used to
  /// carry its own `2.2046226218`, which is both a second definition of the pound and a
  /// slightly different one from the defined 1/0.45359237 — exactly the divergence the
  /// single-source-of-truth rule exists to prevent.
  public static func displayRounded(_ kg: Double, in unit: WeightUnit) -> Double {
    let displayed = unit.fromKilograms(kg)
    switch unit {
    case .pounds: return displayed.rounded()
    case .kilograms: return (displayed * 2).rounded() / 2
    }
  }
  /// One selection rule for chart points, Progress changes and receipt gains. Equal-valued
  /// estimates keep the better-supported claim, so set order cannot change the displayed trust.
  static func bestSupportedEstimate(_ estimates: [Claim<Double>]) -> Claim<Double>? {
    estimates.filter { $0.value != nil }.max {
      if $0.value != $1.value { return ($0.value ?? 0) < ($1.value ?? 0) }
      return $0.certainty < $1.certainty
    }
  }

}
