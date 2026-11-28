import Foundation
import Testing

@testable import HardsetCore

/// The reference app applied raw Epley to anything with `reps <= 30` and had no tests at all.
/// These are the tests it lacked.
@Suite("One-rep-max estimation refuses to guess")
struct StrengthMathTests {
  /// The exact case from the reference app: 60 kg x 25 reps reported a 110 kg e1RM.
  /// Arithmetically faithful to Epley, physiologically nonsense.
  @Test("The reference app's 60 kg x 25 reps case is unevaluated, not 110 kg")
  func theRegression() {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 60, reps: 25)
    #expect(claim.certainty == .unevaluated)
    #expect(claim.value == nil)

    // Confirm the arithmetic that produced the bad number, so this test documents what was
    // being refused rather than merely asserting nil.
    let rawEpley = 60.0 * (1 + 25.0 / 30.0)
    #expect(abs(rawEpley - 110.0) < 0.001)
  }

  @Test("A single at the load is reported as measured, not estimated")
  func singleIsMeasured() throws {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 1)
    #expect(claim.value == 100)
    #expect(claim.certainty == .high)
    #expect(claim.source.id == "one-rep-max.measured")
  }

  @Test(
    "A formula is moderate at best, then degrades as reps rise, then stops entirely",
    arguments: [
      (2, Certainty.moderate), (3, .moderate), (6, .moderate),
      (7, .moderate), (10, .moderate),
      (11, .low), (12, .low),
      (13, .unevaluated), (20, .unevaluated), (30, .unevaluated),
    ]
  )
  func certaintyByReps(reps: Int, expected: Certainty) {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: reps)
    #expect(claim.certainty == expected)
    #expect(claim.isEvaluated == (expected != .unevaluated))
  }

  /// The error that matters is between people and between exercises (Reynolds 2006; Nuzzo 2024),
  /// and no choice of formula removes it, so the app may not be more sure of a formula's figure than
  /// it is of a measured weekly set count, which never exceeds Moderate either.
  @Test("No formula-derived estimate is ever High, at any rep count or load")
  func aFormulaIsNeverHigh() {
    for kg in [2.5, 20, 60, 100, 250, 600] {
      for reps in 2...StrengthMath.maximumEstimableReps {
        let claim = StrengthMath.estimatedOneRepMax(weightKg: kg, reps: reps)
        #expect(claim.certainty != .high, "\(kg) kg for \(reps) reps")
        #expect(claim.source.id == StrengthMath.epleySource.id, "\(kg) kg for \(reps) reps")
      }
    }
  }

  @Test("A 3-rep estimate is Moderate and names its formula")
  func threeRepsIsModerateAndNamesTheFormula() throws {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 3)
    #expect(claim.certainty == .moderate)
    #expect(claim.certainty != .high)
    let value = try #require(claim.value)
    #expect(abs(value - 110) < 0.001)
    #expect(claim.source.title.contains("Epley"))
    #expect(claim.source.methodology.contains("Epley formula"))
    #expect(claim.source.methodology.contains("(1 + reps / 30)"))
  }

  @Test("The derivation says a formula is never high and only a measured single is")
  func derivationStatesTheCap() {
    let methodology = StrengthMath.epleySource.methodology
    #expect(methodology.contains("never reported with high confidence"))
    #expect(methodology.contains("Only a measured single is high"))
    #expect(StrengthMath.measuredSource.methodology.contains("No estimation is involved"))
  }

  @Test("Moderate holds exactly up to the stated ceiling and Low starts the rep after")
  func moderateCeiling() {
    let ceiling = StrengthMath.maximumModerateReps
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 100, reps: ceiling).certainty == .moderate)
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 100, reps: ceiling + 1).certainty == .low)
    #expect(ceiling < StrengthMath.maximumEstimableReps)
  }

  @Test("Nonsense input is unevaluated rather than defaulted")
  func nonsenseInput() {
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 0, reps: 5).value == nil)
    #expect(StrengthMath.estimatedOneRepMax(weightKg: -20, reps: 5).value == nil)
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 0).value == nil)
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 100, reps: -3).value == nil)
    #expect(StrengthMath.estimatedOneRepMax(weightKg: 5_000, reps: 5).value == nil)
  }

  @Test("Epley is applied correctly inside its valid range")
  func epleyWithinRange() throws {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 5)
    let value = try #require(claim.value)
    #expect(abs(value - 100 * (1 + 5.0 / 30.0)) < 0.001)
  }

  /// A load shown to 10 g precision reads as a measurement, which is exactly the impression
  /// App Review guideline 1.4.1 penalises.
  @Test("Displayed loads are never rendered at two-decimal precision")
  func displayRounding() {
    let kg = StrengthMath.displayRounded(116.6666666, in: .kilograms)
    #expect(kg == 116.5)
    #expect(kg * 2 == (kg * 2).rounded(), "kg must land on a 0.5 boundary")

    let lb = StrengthMath.displayRounded(116.6666666, in: .pounds)
    #expect(lb == lb.rounded(), "lb must land on a whole number")
    #expect(lb == 257, "116.6666666 kg is 257.2 lb and must display as 257")
  }

  @Test("Every estimate carries a methodology and a stated valid range for 1.4.1 disclosure")
  func evidenceIsDisclosable() {
    let claim = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: 5)
    #expect(!claim.source.methodology.isEmpty)
    #expect(claim.source.validRange != nil)
    #expect(claim.source.citation != nil)
    // Framed as a heuristic, never as a health measurement.
    #expect(claim.source.methodology.contains("heuristic"))
  }

  // MARK: - What the methodology says

  @Test("The methodology cites what the studies show and not an uncited accuracy claim")
  func methodologyIsTheVerifiedClaim() {
    let methodology = StrengthMath.epleySource.methodology
    #expect(!methodology.contains("overestimating from 5"))
    #expect(!methodology.contains("most accurate near"))
    #expect(methodology.contains("2.98 kg on the chest press and 16.16 kg on the leg press"))
    #expect(methodology.contains("taken to failure"))
    #expect(methodology.contains("Reynolds"))
    #expect(methodology.contains("Nuzzo"))
    #expect(StrengthMath.epleySource.citation?.contains("Reynolds") == true)
  }

  @Test("It says which rep boundary is supported and which is Hardset's own extrapolation")
  func methodologySeparatesCitedFromExtrapolated() {
    let methodology = StrengthMath.epleySource.methodology
    #expect(methodology.contains("The 10-repetition boundary is supported by that research"))
    #expect(methodology.contains("low at 11 and 12 and nothing above is Hardset's own extrapolation"))
    #expect(methodology.contains("not a cited cut"))
  }

  // MARK: - The seven formulas

  /// 100 kg, so the bounds read as the multipliers. The extremes are the lowest and highest of the
  /// seven published equations at each rep count, worked here from their own coefficients.
  @Test(
    "The seven published formulas' range at 3, 5, 8, 10 and 12 reps",
    arguments: [
      (3, 105.8824, 113.9903), (5, 112.5000, 119.0107), (8, 120.0000, 127.6714),
      (10, 125.0000, 134.7467), (12, 128.2089, 144.4143),
    ]
  )
  func formulaRange(reps: Int, low: Double, high: Double) throws {
    let range = try #require(StrengthMath.formulaRange(weightKg: 100, reps: reps))
    #expect(abs(range.lowerBound - low) < 0.001, "\(reps) reps, low \(range.lowerBound)")
    #expect(abs(range.upperBound - high) < 0.001, "\(reps) reps, high \(range.upperBound)")
  }

  @Test("Brzycki is the low end and Mayhew the high end at 3 reps, computed from their coefficients")
  func rangeEndsAreNamedFormulas() throws {
    let range = try #require(StrengthMath.formulaRange(weightKg: 100, reps: 3))
    #expect(abs(range.lowerBound - 100 * 36.0 / 34.0) < 1e-9)
    #expect(abs(range.upperBound - 10_000 / (52.2 + 41.9 * exp(-0.055 * 3))) < 1e-9)
  }

  @Test("Epley's own figure is inside the range, and the range does not move the estimate")
  func rangeContainsTheEstimateAndLeavesItAlone() throws {
    for reps in 2...StrengthMath.maximumEstimableReps {
      let range = try #require(StrengthMath.formulaRange(weightKg: 80, reps: reps))
      let estimate = try #require(StrengthMath.estimatedOneRepMax(weightKg: 80, reps: reps).value)
      #expect(range.contains(estimate), "\(reps) reps")
      #expect(abs(estimate - 80 * (1 + Double(reps) / 30)) < 1e-9, "\(reps) reps")
    }
  }

  @Test("The range scales with the load and is exactly the multiplier times the weight")
  func rangeScalesWithLoad() throws {
    let hundred = try #require(StrengthMath.formulaRange(weightKg: 100, reps: 8))
    let sixty = try #require(StrengthMath.formulaRange(weightKg: 60, reps: 8))
    #expect(abs(sixty.lowerBound - hundred.lowerBound * 0.6) < 1e-9)
    #expect(abs(sixty.upperBound - hundred.upperBound * 0.6) < 1e-9)
  }

  @Test("No range for a measured single, a set past the ceiling, or a load the estimator refuses")
  func rangeIsNilWhereTheEstimateIsNotAFormulas() {
    #expect(StrengthMath.formulaRange(weightKg: 100, reps: 1) == nil)
    #expect(StrengthMath.formulaRange(weightKg: 100, reps: 0) == nil)
    #expect(StrengthMath.formulaRange(weightKg: 100, reps: 13) == nil)
    #expect(StrengthMath.formulaRange(weightKg: 100, reps: 25) == nil)
    #expect(StrengthMath.formulaRange(weightKg: 0, reps: 5) == nil)
    #expect(StrengthMath.formulaRange(weightKg: -20, reps: 5) == nil)
    #expect(StrengthMath.formulaRange(weightKg: 5_000, reps: 5) == nil)
    // Exactly where the estimator answers, the range answers.
    for reps in 1...30 {
      let estimated = StrengthMath.estimatedOneRepMax(weightKg: 100, reps: reps).certainty != .unevaluated
      let ranged = StrengthMath.formulaRange(weightKg: 100, reps: reps) != nil
      #expect(ranged == (estimated && reps >= 2), "\(reps) reps")
    }
  }

  @Test("Seven formulas are named, Epley first")
  func sevenFormulas() {
    #expect(StrengthMath.publishedFormulaNames.count == 7)
    #expect(
      StrengthMath.publishedFormulaNames
        == ["Epley", "Brzycki", "Lander", "Lombardi", "Mayhew", "O'Conner", "Wathan"])
  }
}
