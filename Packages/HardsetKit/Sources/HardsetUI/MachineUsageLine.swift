import Foundation
import HardsetCore
import SwiftUI

/// One machine's logged history in the words the gym list uses.
///
/// Kept as its own view rather than composed inside `GymManagementScreen` so the exact shipped
/// string can be rendered for review at the size and colours it ships in. A nil usage means the
/// machine has no working sets at all, which reads as `MachineUsageCopy.neverUsed`; no date, count
/// or load is invented for it.
public struct MachineUsageLine: View {
  private let usage: MachineUsage?
  private let unit: WeightUnit

  public init(usage: MachineUsage?, unit: WeightUnit) {
    self.usage = usage
    self.unit = unit
  }

  /// Two lines: when and how often, then the heaviest load on a line of its own. As one long line
  /// it wrapped wherever the width fell, and the heaviest load, the figure a lifter looks for, ended
  /// up as the stray words at its end. Both lines are the caption role in `chalkDim`, a `tight` step
  /// apart; a machine with no heaviest load on record draws only the first.
  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
      Text(Self.historyText(usage: usage))
      if let heaviest = Self.heaviestText(usage: usage, unit: unit) {
        Text(heaviest)
          .monospacedDigit()
      }
    }
    .font(Tokens.Text.caption)
    .foregroundStyle(Tokens.Color.chalkDim)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    // Read as the one sentence the gym list speaks, so VoiceOver hears the same words either way.
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.text(usage: usage, unit: unit))
  }

  /// The first line: the summary without its heaviest load, or the never-used sentence.
  static func historyText(usage: MachineUsage?) -> String {
    guard let usage, !usage.isNeverUsed else { return MachineUsageCopy.neverUsed }
    return MachineUsageCopy.summary(
      lastUsed: usage.lastUsedAt?.formatted(.dateTime.day().month(.abbreviated)),
      sessions: usage.sessionCount,
      workingSets: usage.workingSetCount,
      heaviest: nil
    )
  }

  /// The second line, "Heaviest 80 kg", or `nil` when there is none to state.
  static func heaviestText(usage: MachineUsage?, unit: WeightUnit) -> String? {
    guard let usage, !usage.isNeverUsed, let heaviest = usage.heaviestLoadKg else { return nil }
    return "Heaviest \(load(heaviest, in: unit))"
  }

  /// The same line as a string, for a row that already draws its own caption.
  ///
  /// The gym list hands this to `ManagedRow`, whose detail line is the same caption style, so the
  /// words and the formatting live here once and are never re-typed by a screen.
  public static func text(usage: MachineUsage?, unit: WeightUnit) -> String {
    guard let usage, !usage.isNeverUsed else { return MachineUsageCopy.neverUsed }
    return MachineUsageCopy.summary(
      lastUsed: usage.lastUsedAt?.formatted(.dateTime.day().month(.abbreviated)),
      sessions: usage.sessionCount,
      workingSets: usage.workingSetCount,
      heaviest: usage.heaviestLoadKg.map { load($0, in: unit) }
    )
  }

  /// An integer load reads without a decimal point; a half reads as `.5`. The value is the
  /// log's own load rounded the way every displayed estimate is, then written in the chosen unit.
  private static func load(_ kilograms: Double, in unit: WeightUnit) -> String {
    let display = StrengthMath.displayRounded(kilograms, in: unit)
    let number = display.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    return "\(number) \(unit.abbreviation)"
  }
}
