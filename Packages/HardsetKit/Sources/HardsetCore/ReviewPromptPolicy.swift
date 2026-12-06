import Foundation

/// Whether Hardset should ask for an App Store rating at this moment.
///
/// The rule is pure and lives here rather than in the view that presents the system prompt, so it
/// can be tested without a session, a sheet or StoreKit. The third finished workout is the first
/// that can ask; the stored version makes that one request per app version; and a live session, an
/// open sheet or a test run always wins over asking. `ReviewPromptRequester` in HardsetFeature
/// supplies the current values and performs the system request.
public enum ReviewPromptPolicy {
  /// The first finish that can ask. Earlier finishes never do.
  public static let minimumFinishedWorkouts = 3

  /// - Parameters:
  ///   - finishedWorkoutCount: Every finished workout that counts as a workout, from history.
  ///   - currentVersion: The app's marketing version, the one the lifter can see.
  ///   - lastRequestedVersion: The version stored when the prompt was last requested, if any.
  ///   - isSessionActive: A workout is open, so the lifter is mid-session.
  ///   - isPresentingSheet: A sheet is in front of the app.
  ///   - isUITesting: A unit test or UI test is driving the app.
  public static func shouldRequest(
    finishedWorkoutCount: Int,
    currentVersion: String,
    lastRequestedVersion: String?,
    isSessionActive: Bool,
    isPresentingSheet: Bool,
    isUITesting: Bool
  ) -> Bool {
    guard !isUITesting, !isSessionActive, !isPresentingSheet else { return false }
    // No version to record would let the prompt repeat on every launch.
    guard !currentVersion.isEmpty else { return false }
    guard finishedWorkoutCount >= minimumFinishedWorkouts else { return false }
    return lastRequestedVersion != currentVersion
  }
}
