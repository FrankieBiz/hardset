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
  /// What a request did. A deferred ask is the only one worth trying again: the policy may change
  /// its mind later, but a declined one, already counted or already asked, will not.
  enum Outcome: Equatable {
    /// The policy allowed it and the system request was made.
    case asked
    /// The policy said not now; asking again would change nothing.
    case declined
    /// A sheet was on screen at the moment of asking, so nothing was asked or recorded.
    case deferredByPresentation
  }

  /// Where the last version that asked is stored.
  static let lastRequestedVersionKey = "hardset.review.lastRequestedVersion"

  private let defaults: UserDefaults
  private let version: String
  private let isUITesting: Bool
  /// Whether any sheet is on screen, including one a screen below the root presented. Read from
  /// the window because the root view only knows about the sheets it attached itself; History,
  /// Volume, Progress and Settings each present sheets of their own.
  private let hasPresentedSheet: @MainActor () -> Bool
  /// Performs the system request. Injectable so a test can observe the ask without opening one.
  private let presentPrompt: @MainActor () -> Void

  init(
    defaults: UserDefaults = .standard,
    bundle: Bundle = .main,
    version: String? = nil,
    isUITesting: Bool = ReviewPromptRequester.detectUITesting(),
    isPresentingSheetOnScreen: @escaping @MainActor () -> Bool =
      ReviewPromptRequester.isPresentingSheetOnScreen,
    presentPrompt: @escaping @MainActor () -> Void = ReviewPromptRequester.presentSystemPrompt
  ) {
    self.defaults = defaults
    self.version =
      version
      ?? (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    self.isUITesting = isUITesting
    self.hasPresentedSheet = isPresentingSheetOnScreen
    self.presentPrompt = presentPrompt
  }

  /// Asks only when the policy allows it and nothing is presenting.
  ///
  /// The version is stored before asking: StoreKit can decline to show a prompt for its own
  /// reasons, and "at most once per version" is about asking, not about whether iOS chose to
  /// display anything. It is not stored when a sheet was up, because nothing was asked yet.
  ///
  /// - Parameter isPresentingSheet: The sheets the caller attached itself. A child screen can
  ///   attach one of its own after the caller checks, so the window is consulted too.
  @discardableResult
  func requestIfAppropriate(
    finishedWorkoutCount: Int,
    isSessionActive: Bool,
    isPresentingSheet: Bool
  ) -> Outcome {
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
    else { return .declined }

    // A screen below the caller can open its own sheet while the workout count is read. That
    // presentation is invisible to the caller's own flags, so the window has the last word.
    guard !hasPresentedSheet() else { return .deferredByPresentation }

    defaults.set(version, forKey: Self.lastRequestedVersionKey)
    presentPrompt()
    return .asked
  }

  /// A unit test runs inside a hosted app, and a UI test launches the app itself; neither should
  /// meet a review prompt. The second switch is set by the UI test launch helper.
  static func detectUITesting() -> Bool {
    let environment = ProcessInfo.processInfo.environment
    return environment["XCTestConfigurationFilePath"] != nil
      || environment["HARDSET_DISABLE_REVIEW_PROMPT"] == "1"
  }

  /// Whether the active scene's window is presenting a sheet that is staying, which is how a
  /// SwiftUI sheet appears regardless of which screen attached it. A sheet on a child screen is
  /// still a presented view controller, so this sees Settings' licences as readily as the root
  /// receipt.
  ///
  /// A sheet the user just closed is also a presented controller until its dismissal animation
  /// ends. That one is leaving, and the root flips its own flag at the start of the dismissal, so
  /// counting it would suppress every ask after a receipt. Only a sheet that is not on its way out
  /// holds the prompt back.
  static func isPresentingSheetOnScreen() -> Bool {
    #if canImport(UIKit)
      guard
        let scene = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .first(where: { $0.activationState == .foregroundActive }),
        let presented = scene.keyWindow?.rootViewController?.presentedViewController
      else { return false }
      return !presented.isBeingDismissed
    #else
      return false
    #endif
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
