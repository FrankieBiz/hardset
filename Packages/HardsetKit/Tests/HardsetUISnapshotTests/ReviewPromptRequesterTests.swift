#if canImport(UIKit)
  import Foundation
  @testable import HardsetFeature
  import Testing

  /// The requester is the last place a sheet can be seen: the root view tracks only the sheets it
  /// attaches, while History, Volume, Progress and Settings each present their own. These tests
  /// pin the window check that closes that gap.
  @MainActor
  @Suite("The review request waits for sheets opened below the root")
  struct ReviewPromptRequesterTests {
    private func makeDefaults() -> UserDefaults {
      let name = "ReviewPromptRequesterTests.\(UUID().uuidString)"
      let defaults = UserDefaults(suiteName: name)!
      defaults.removePersistentDomain(forName: name)
      return defaults
    }

    private func makeRequester(
      defaults: UserDefaults,
      sheetOnScreen: Bool,
      present: @escaping @MainActor () -> Void = {}
    ) -> ReviewPromptRequester {
      ReviewPromptRequester(
        defaults: defaults,
        version: "1.0",
        isUITesting: false,
        isPresentingSheetOnScreen: { sheetOnScreen },
        presentPrompt: present
      )
    }

    @Test("A sheet a child screen opened defers the ask and records nothing")
    func childSheetDefers() {
      let defaults = makeDefaults()
      var didPresent = false
      let requester = makeRequester(defaults: defaults, sheetOnScreen: true) {
        didPresent = true
      }

      let outcome = requester.requestIfAppropriate(
        finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: false)

      #expect(outcome == .deferredByPresentation)
      #expect(!didPresent)
      #expect(defaults.string(forKey: ReviewPromptRequester.lastRequestedVersionKey) == nil)
    }

    @Test("With no sheet up, the ask is made and recorded once")
    func asksAndRecordsOnce() {
      let defaults = makeDefaults()
      var presentations = 0
      let requester = makeRequester(defaults: defaults, sheetOnScreen: false) {
        presentations += 1
      }

      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: false) == .asked)
      #expect(presentations == 1)
      #expect(defaults.string(forKey: ReviewPromptRequester.lastRequestedVersionKey) == "1.0")

      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 4, isSessionActive: false, isPresentingSheet: false) == .declined)
      #expect(presentations == 1)
    }

    @Test("A sheet the root attached declines without asking the window")
    func rootSheetDeclines() {
      let defaults = makeDefaults()
      var checkedWindow = false
      let requester = ReviewPromptRequester(
        defaults: defaults,
        version: "1.0",
        isUITesting: false,
        isPresentingSheetOnScreen: {
          checkedWindow = true
          return false
        },
        presentPrompt: {}
      )

      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: true) == .declined)
      #expect(!checkedWindow)
    }

    @Test("A test run never asks")
    func testingDeclines() {
      let defaults = makeDefaults()
      var didPresent = false
      let requester = ReviewPromptRequester(
        defaults: defaults,
        version: "1.0",
        isUITesting: true,
        isPresentingSheetOnScreen: { false },
        presentPrompt: { didPresent = true }
      )

      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: false) == .declined)
      #expect(!didPresent)
    }

    @Test("A deferred ask can still ask once the sheet has gone")
    func deferredAskRetries() {
      let defaults = makeDefaults()
      var sheetUp = true
      let requester = ReviewPromptRequester(
        defaults: defaults,
        version: "1.0",
        isUITesting: false,
        isPresentingSheetOnScreen: { sheetUp },
        presentPrompt: {}
      )

      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: false)
          == .deferredByPresentation)
      #expect(defaults.string(forKey: ReviewPromptRequester.lastRequestedVersionKey) == nil)

      sheetUp = false
      #expect(
        requester.requestIfAppropriate(
          finishedWorkoutCount: 3, isSessionActive: false, isPresentingSheet: false) == .asked)
      #expect(defaults.string(forKey: ReviewPromptRequester.lastRequestedVersionKey) == "1.0")
    }
  }
#endif
