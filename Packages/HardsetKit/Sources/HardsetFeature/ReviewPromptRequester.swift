import Foundation
import HardsetCore
import StoreKit
#if canImport(UIKit)
  import UIKit
#endif

/// The impure half of the review prompt: reads the version stored beside the app, asks StoreKit to
/// present the system request, and records the version when it does.
///
/// `ReviewPromptPolicy` decides whether asking is allowed. This type only supplies the current
/// values and, on iOS, the active window scene the system request needs. A test run never asks;
/// unit tests are detected by XCTest's own environment and UI tests set the explicit switch.
@MainActor
struct ReviewPromptRequester {
  /// Where the last version that asked is stored.
  static let lastRequestedVersionKey = "hardset.review.lastRequestedVersion"

  private let defaults: UserDefaults
  private let version: String
  private let isUITesting: Bool

  init(
    defaults: UserDefaults = .standard,
    bundle: Bundle = .main,
    isUITesting: Bool = ReviewPromptRequester.detectUITesting()
  ) {
    self.defaults = defaults
    self.version =
      bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    self.isUITesting = isUITesting
  }

  /// Asks only when the policy allows it.
  ///
  /// - Returns: Whether the system request was made. The version is stored before asking: StoreKit
  ///   can decline to show a prompt for its own reasons, and "at most once per version" is about
  ///   asking, not about whether iOS chose to display anything.
  @discardableResult
  func requestIfAppropriate(
    finishedWorkoutCount: Int,
    isSessionActive: Bool,
    isPresentingSheet: Bool
  ) -> Bool {
    let lastRequestedVersion = defaults.string(forKey: Self.lastRequestedVersionKey)
    guard
      ReviewPromptPolicy.shouldRequest(
        finishedWorkoutCount: finishedWorkoutCount,
        currentVersion: version,
        lastRequestedVersion: lastRequestedVersion,
        isSessionActive: isSessionActive,
        isPresentingSheet: isPresentingSheet,
        isUITesting: isUITesting
      )
    else { return false }

    defaults.set(version, forKey: Self.lastRequestedVersionKey)
    Self.presentSystemPrompt()
    return true
  }

  /// A unit test runs inside a hosted app, and a UI test launches the app itself; neither should
  /// meet a review prompt. The second switch is set by the UI test launch helper.
  static func detectUITesting() -> Bool {
    let environment = ProcessInfo.processInfo.environment
    return environment["XCTestConfigurationFilePath"] != nil
      || environment["HARDSET_DISABLE_REVIEW_PROMPT"] == "1"
  }

  private static func presentSystemPrompt() {
    #if canImport(UIKit)
      if let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive })
      {
        AppStore.requestReview(in: scene)
      } else {
        // The one case AppStore.requestReview cannot serve. It is only reached when no scene is
        // active, so it cannot interrupt a workout either.
        SKStoreReviewController.requestReview()
      }
    #endif
  }
}
