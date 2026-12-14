import Foundation

/// Whether the optional effort field is offered in the logger.
///
/// Reps in reserve is a report the lifter may not want to make, so it is off until they ask for it
/// in Settings. The choice is a device preference, not training data: turning it off hides the
/// field on this phone and leaves every recorded value untouched, and turning it on again offers
/// the same field back reading from the same `loggedSets.rpe` column.
///
/// Kept as `UserDefaults` beside the other display choices so nothing about it is synchronized, and
/// its key is exposed for the SwiftUI views that bind the one stored value.
@MainActor
public struct EffortPreferences {
  /// The one key the Settings toggle, the live logger and any future effort field read.
  public nonisolated static let showsRIRKey = "hardset.effort.showsRIR"

  private let defaults: UserDefaults

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// Whether the RIR field is drawn. Off on a fresh install, and never inferred.
  public var showsRIR: Bool {
    get { defaults.bool(forKey: Self.showsRIRKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.showsRIRKey) }
  }
}
