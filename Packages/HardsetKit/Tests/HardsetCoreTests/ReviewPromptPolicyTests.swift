import Testing

@testable import HardsetCore

@Suite("The review prompt waits for three workouts and asks once per version")
struct ReviewPromptPolicyTests {
  private func shouldRequest(
    workouts: Int,
    current: String = "1.0",
    last: String? = nil,
    session: Bool = false,
    sheet: Bool = false,
    uiTesting: Bool = false
  ) -> Bool {
    ReviewPromptPolicy.shouldRequest(
      finishedWorkoutCount: workouts,
      currentVersion: current,
      lastRequestedVersion: last,
      isSessionActive: session,
      isPresentingSheet: sheet,
      isUITesting: uiTesting
    )
  }

  @Test("The first two finished workouts do not ask")
  func waitsForTheThirdWorkout() {
    #expect(!shouldRequest(workouts: 0))
    #expect(!shouldRequest(workouts: 1))
    #expect(!shouldRequest(workouts: 2))
  }

  @Test("The third finished workout asks")
  func thirdWorkoutAsks() {
    #expect(shouldRequest(workouts: 3))
  }

  @Test("A fourth workout does not ask again in the same version")
  func oncePerVersion() {
    #expect(shouldRequest(workouts: 3, last: nil))
    #expect(!shouldRequest(workouts: 4, last: "1.0"))
  }

  @Test("A new version can ask once, and only once")
  func newVersionAsksOnce() {
    #expect(shouldRequest(workouts: 4, current: "1.1", last: "1.0"))
    #expect(!shouldRequest(workouts: 4, current: "1.1", last: "1.1"))
  }

  @Test("A count beyond the third still cannot ask twice in one version")
  func laterWorkoutsStayQuiet() {
    #expect(!shouldRequest(workouts: 40, last: "1.0"))
  }

  @Test("A live session suppresses the prompt")
  func sessionWins() {
    #expect(!shouldRequest(workouts: 3, session: true))
  }

  @Test("An open sheet suppresses the prompt")
  func sheetWins() {
    #expect(!shouldRequest(workouts: 3, sheet: true))
  }

  @Test("A test run never asks")
  func testsNeverAsk() {
    #expect(!shouldRequest(workouts: 3, uiTesting: true))
  }

  @Test("A missing version cannot be recorded, so it never asks")
  func versionIsRequired() {
    #expect(!shouldRequest(workouts: 3, current: ""))
  }
}
