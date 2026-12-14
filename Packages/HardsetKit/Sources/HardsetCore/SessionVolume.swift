import Foundation

/// What the session actually contains, counted from written sets only.
///
/// This is the number the whole product is judged on, so it lives here and is tested rather
/// than being computed inline in a view. Three rules, each of which is a way the figure could
/// be quietly inflated:
///
/// 1. **Only logged sets count.** A row the user typed into but never logged is not training.
/// 2. **Warm-ups are excluded from working-set counts and volume.** They are real work but they
///    are not the prescription, and counting them makes every session look bigger than it was.
/// 3. **An unresolvable draft contributes nothing** rather than being coerced to zero — a row
///    cannot be logged without a resolvable draft anyway, so this is belt-and-braces against a
///    future path that bypasses `LoggerStore`.
public struct SessionVolume: Hashable, Sendable {
  /// Logged, non-warm-up sets.
  public let workingSets: Int
  /// Logged warm-up sets, reported separately rather than folded in.
  public let warmupSets: Int
  /// Σ (weight × reps) over logged working sets, in canonical kilograms.
  public let volumeKg: Double
  /// Σ reps over logged working sets.
  public let reps: Int

  public init(workingSets: Int, warmupSets: Int, volumeKg: Double, reps: Int) {
    self.workingSets = workingSets
    self.warmupSets = warmupSets
    self.volumeKg = volumeKg
    self.reps = reps
  }

  public init(exercises: [ExerciseLogState]) {
    var workingSets = 0
    var warmupSets = 0
    var volumeKg = 0.0
    var reps = 0

    for exercise in exercises {
      for slot in exercise.slots where slot.isLogged {
        guard let resolved = slot.draft.resolved() else { continue }
        if slot.isWarmup {
          warmupSets += 1
        } else {
          workingSets += 1
          volumeKg += resolved.weightKg * Double(resolved.reps)
          reps += resolved.reps
        }
      }
    }

    self.init(workingSets: workingSets, warmupSets: warmupSets, volumeKg: volumeKg, reps: reps)
  }

  public var isEmpty: Bool { workingSets == 0 && warmupSets == 0 }
}

extension SessionVolume {
  /// "1 working set · 8 reps": the counts as the last workout's record says them, singular
  /// included. Sets and reps are one stop, so they never read as two competing lines.
  public var countsLine: String {
    let sets = workingSets == 1 ? "1 working set" : "\(workingSets.formatted()) working sets"
    let reps = reps == 1 ? "1 rep" : "\(reps.formatted()) reps"
    return "\(sets) · \(reps)"
  }

  /// "1 working set · 8 reps · Sum of weight × reps.": the record's one dim line, the counts
  /// followed by what the volume adds up. `loadTypes` are the machines the working sets were on, so
  /// the derivation says what the logged labels are; with none it says only what the sum is.
  public func recordLine(loadTypes: Set<MachineLoadType> = []) -> String {
    "\(countsLine) · \(MachineLoadType.volumeCaption(for: loadTypes))"
  }
}

extension Duration {
  /// A finished workout's length as a lifter says it: "2 min" under an hour, "1 h 44 min" from an
  /// hour up, and `nil` under a minute.
  ///
  /// `clockString` is for countdowns. Beside a clock glyph "1:44" reads as an hour and forty-four
  /// minutes when it is a minute and forty-four seconds, so a length is never drawn as a clock face.
  /// It is rounded to the nearest minute, and under a minute there is no length worth drawing (an
  /// accidental start and finish), so nothing is drawn. Callers draw nothing for `nil`.
  public var workoutLengthText: String? {
    guard let (hours, minutes) = workoutLengthParts else { return nil }
    if hours == 0 { return "\(minutes) min" }
    return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
  }

  /// The same length spelled for VoiceOver: "2 minutes", "1 hour 44 minutes".
  public var workoutLengthSpoken: String? {
    guard let (hours, minutes) = workoutLengthParts else { return nil }
    let hourWords = hours == 1 ? "1 hour" : "\(hours) hours"
    let minuteWords = minutes == 1 ? "1 minute" : "\(minutes) minutes"
    if hours == 0 { return minuteWords }
    return minutes == 0 ? hourWords : "\(hourWords) \(minuteWords)"
  }

  private var workoutLengthParts: (hours: Int, minutes: Int)? {
    let seconds = seconds
    guard seconds >= 60 else { return nil }
    let wholeMinutes = Int((seconds / 60).rounded())
    return (wholeMinutes / 60, wholeMinutes % 60)
  }

  /// `m:ss`, or `h:mm:ss` past an hour. Used for rest countdowns and session length.
  ///
  /// Negative durations render as `0:00` rather than as a minus sign: a rest timer that has
  /// elapsed is finished, not owed.
  public var clockString: String {
    let total = max(0, Int(seconds.rounded()))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
  }
}
