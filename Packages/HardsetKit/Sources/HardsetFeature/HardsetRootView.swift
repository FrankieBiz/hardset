import HardsetCore
import HardsetStore
import HardsetUI
import SQLiteData
import SwiftUI

#if os(iOS)
  import UIKit
#endif

/// Everything the app needs, constructed once.
///
/// Assembled here rather than in the app target because the app target cannot be compiled from a
/// sandboxed command line, so anything that lives there is unverifiable. This builds and previews
/// on the host.
@MainActor
public struct HardsetEnvironment {
  public let logger: LoggerStore
  public let catalog: CatalogSeeder
  public let volume: VolumeStore
  /// All-history muscle figures for the paid sheet. A separate reader because it is a different
  /// window of time, reading the same sets and attribution the volume screen reads.
  public let muscleHistory: MuscleHistoryStore
  public let history: HistoryStore
  public let progression: ProgressionStore
  public let receipts: ReceiptStore
  public let transfer: DataTransferStore
  public let gyms: GymStore
  public let templates: TemplateStore
  public let progressBoard: ProgressBoardStore
  /// Whether this launch replicates to iCloud. Shown in Settings, so a local-only build says
  /// plainly where the lifter's workouts live instead of leaving them to assume a backup.
  public let sync: SyncStatus?

  /// - Parameter sync: `nil` in previews and tests, where no launch decided it; Settings then
  ///   omits the section rather than claiming either state.
  public init(database: any DatabaseWriter, sync: SyncStatus? = nil) {
    self.sync = sync
    self.logger = LoggerStore(database: database)
    self.catalog = CatalogSeeder(database: database)
    self.volume = VolumeStore(database: database)
    self.muscleHistory = MuscleHistoryStore(database: database)
    self.history = HistoryStore(database: database)
    self.progression = ProgressionStore(database: database)
    self.gyms = GymStore(database: database)
    self.templates = TemplateStore(database: database)
    self.progressBoard = ProgressBoardStore(database: database)
    self.receipts = ReceiptStore(database: database)
    self.transfer = DataTransferStore(database: database)
  }
}

/// Which finished workout's receipt the start screen has open.
private nonisolated struct LastWorkoutReceipt: Identifiable {
  let id: SessionID
}

/// Which saved workout's history sheet is open. `TemplateID` is not `Identifiable`, so the sheet's
/// item carries it in this wrapper rather than the plain id.
private nonisolated struct WorkoutHistoryTarget: Identifiable {
  let id: TemplateID
}

/// One read of the saved workouts, and how the one up next went the last time it was done.
private nonisolated struct SavedWorkouts: Sendable {
  let templates: [WorkoutTemplate]
  let lastResult: WorkoutCard.LastResult?
  /// Whether "Repeat last workout" has a workout of the lifter's own to repeat. The start screen's
  /// last-workout card counts every finished workout, an imported one included, so it cannot say.
  let canRepeatLast: Bool
}

/// What the workout editor is open on: a saved workout, or nil for a new one, with the rest of the
/// rotation for the split balance.
private nonisolated struct WorkoutEditorTarget: Identifiable {
  let template: WorkoutTemplate?
  let others: [WorkoutTemplate]
  var id: String { template?.id.rawValue.uuidString ?? "new" }
}

/// One figure in the last workout's summary: the number, the unit word beside it, and, for the
/// volume, the caption that says what it adds up.
private nonisolated struct SummaryFigure: Identifiable, Hashable {
  let value: String
  let unit: String
  var label: String = ""
  var id: String { unit }
}

/// A start that failed, named by the control that asked for it.
private nonisolated enum StartFailure: Equatable {
  /// A saved workout's card, by its id and the name on the card.
  case savedWorkout(TemplateID, String)
  case repeatLast
  case empty

  /// Names the action, so a lifter who tapped one of several cards knows which one did not open.
  var message: String {
    switch self {
    case .savedWorkout(_, let name):
      return "Could not start “\(name)”. Nothing has been lost — try its Start again."
    case .repeatLast:
      return "Could not start your last workout again. Nothing has been lost — try again."
    case .empty:
      return "Could not start an empty workout. Nothing has been lost — try again."
    }
  }
}

/// The app's three tabs, plus the workout-in-progress bar.
///
/// A live session is deliberately NOT a full-screen modal. It lives in the tab bar's bottom
/// accessory, so a lifter mid-workout can still open their history or check the week's volume
/// without abandoning the session — which is what a modal would force. That slot is what
/// `tabViewBottomAccessory` exists for, and the tab bar minimises on scroll so the set grid keeps
/// the screen. Tapping the accessory returns to the workout, as a now-playing bar returns to what
/// is playing; on the Train tab it is hidden, because the session screen already shows the same
/// sets and rest.
@MainActor
public struct HardsetRootView: View {
  @State private var model: WorkoutRootModel
  /// Held here rather than left to the tab view, so the workout accessory can bring the lifter
  /// back to Train from whichever tab they are reading.
  @State private var selectedTab: RootTab = .train
  /// What failed to start, and which control asked. The banner names it at the top of the screen,
  /// where a tap on a card further down cannot put the failure below the fold.
  @State private var startFailure: StartFailure?
  /// Counts failed starts. `startFailure` holds the same value across a retry that fails again, so
  /// it cannot tell VoiceOver a second failure happened; this changes on every one.
  @State private var startFailureEvents = 0
  @State private var isChoosingGym = false
  @State private var isAddingGym = false
  @State private var isShowingSettings = false
  /// The receipt of the last workout, open from the start screen's card.
  @State private var receiptSelection: LastWorkoutReceipt?
  /// Set when the open receipt changed saved data, so the start screen re-reads once it closes.
  @State private var receiptChanged = false
  /// The working behind the last workout's volume, the start screen's monument, while its sheet is
  /// up, and why it could not be read when it could not.
  @State private var volumeWorking: WorkedFromPresentation?
  @State private var volumeWorkingError: String?
  /// Counts failed reads of that working, for the reason `startFailureEvents` gives.
  @State private var volumeWorkingFailures = 0
  /// The newest finished workout, for the start screen. `nil` when there is none, and then the
  /// start screen shows nothing in its place rather than a placeholder that implies a history.
  @State private var lastWorkoutSnapshot = SnapshotLoader<[SessionSummary]>()
  /// The saved workouts and how the up-next one went last time, for the start screen's cards.
  /// Nothing is drawn before the first read lands. A failed read draws a notice with a retry, never
  /// an empty list, which would claim there are none; the empty start below works without them.
  @State private var savedWorkouts = SnapshotLoader<SavedWorkouts>()
  /// The workout editor, open on a saved workout or on a new one.
  @State private var workoutEditor: WorkoutEditorTarget?
  /// The saved workout whose history sheet is open. Attached to the cards themselves, not to the
  /// actions below them, because a second sheet on one anchor never presents.
  @State private var historyTemplate: WorkoutHistoryTarget?
  @State private var isShowingLibrary = false
  /// The day the start screen's header names. Read when the view is made and again whenever the
  /// app returns to the foreground on a later day; read only while drawing, the header went on
  /// naming yesterday for a lifter who left the app open overnight.
  @State private var today = Date.now
  /// The gym picked on the start screen that no workout has recorded yet, as an ID, `noGymPick`
  /// for "Not recorded", or empty when there is none.
  ///
  /// Scene state rather than a stored preference: iOS restores it after ending the app in the
  /// background between choosing and starting, a force-quit discards it, and it is cleared once a
  /// workout starts and its session records the gym. From then on the learned last-used gym is
  /// the default again, so there is still no setting to go stale.
  @SceneStorage("hardset.pendingGymPick") private var pendingGymPick = ""
  /// Inferred from the device's locale on first launch rather than asked, and stored the moment the
  /// user disagrees. Kilograms remain the canonical storage unit either way — this only decides
  /// what is displayed and what typed numbers are read as.
  @AppStorage("hardset.useImperial") private var useImperial =
    Locale.current.measurementSystem == .us
  /// Why the last gym write failed, in the user's words. A `try?` here hid a real failure behind a
  /// button that appeared to do nothing, which is precisely what this app is not allowed to do.
  @State private var gymError: String?
  /// Counts the failures `gymError` is raised for, wherever they are raised, so the gym picker speaks
  /// each one, a repeat of the same words included, and never the words of one it was not told of.
  @State private var gymFailures = 0
  /// Why the gym just named could not be saved. Shown inside the name sheet, which stays up so the
  /// typed name is still there for the retry; the picker's banner would be hidden behind it.
  @State private var addGymError: String?
  /// Bumped when Settings changed saved data, such as an import, so History and Volume re-read
  /// even when Settings was opened over their own tab and nothing else would prompt them.
  @State private var dataRevision = 0
  /// Set when a finished workout should be considered for the one-per-version review prompt, and
  /// consumed once no session or sheet is in front of the lifter.
  @State private var reviewCheckPending = false
  /// Counts the times the review check was held back by a sheet the root did not attach. Each one
  /// starts the wait for that sheet to close (`retryReviewWhenNothingIsPresented`), because the root
  /// is not told when a screen below it dismisses a sheet of its own.
  @State private var reviewDeferrals = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  private let environment: HardsetEnvironment
  /// The review prompt's system side. The decision it asks is `ReviewPromptPolicy` in Core.
  private let reviewPrompt = ReviewPromptRequester()
  /// Overrides the stored preference. Exists for previews and tests; the app passes `nil` so the
  /// user's own choice wins.
  private let unitOverride: WeightUnit?
  private let hooks: RestTimerHooks

  public init(
    environment: HardsetEnvironment,
    unit: WeightUnit? = nil,
    hooks: RestTimerHooks = .inert,
    restAfterSet: Duration? = nil
  ) {
    RootTabBarTint.apply()
    self.environment = environment
    self.unitOverride = unit
    self.hooks = hooks
    // The model builds every workout the app has, so the rest decision and the end of a rest are
    // wired once, here: a set starts the rest the lifter last chose for its movement, and a workout
    // closing, or the lifter skipping, cancels it.
    _model = State(initialValue: WorkoutRootModel(
      logger: environment.logger, catalog: environment.catalog, gyms: environment.gyms,
      restAfterSet: restAfterSet,
      onStartRest: { duration, metadata in hooks.start(duration, metadata) },
      restPreferences: RestPreferences(),
      onCancelRest: { hooks.cancel() }
    ))
  }

  /// What every screen displays in. One derivation, so no screen can disagree with another.
  private var unit: WeightUnit {
    unitOverride ?? (useImperial ? .pounds : .kilograms)
  }

  private var coordinator: SessionCoordinator? { model.coordinator }

  public var body: some View {
    rootContent
      // One banner per kind of rest-timer problem, each with the action that can actually fix it:
      // Open Settings when alarms are denied, Retry when scheduling failed, Reset when the saved
      // rest could not be read. A single generic "Retry" could never fix a denied permission.
      .safeAreaInset(edge: .top) {
        if let issue = hooks.issue() {
          RestTimerIssueBanner(issue: issue, retry: hooks.retry, reset: hooks.resetRestTimer)
        }
      }
  }

  /// The tabs are drawn whatever the root's readiness. Only Train waits for the catalogue, recovery
  /// and gyms, because only Train offers a new workout; History, Volume, and Settings with its
  /// export read their own data and stay reachable when preparing a workout fails.
  private var rootContent: some View {
    tabs
      .tint(Tokens.Color.plateBlue)
      // Above every tab, so Settings opens from each tab's header alike, and outside anything
      // that changes when a workout starts or finishes, so finishing while it is open cannot pull
      // its anchor out from under it.
      .sheet(isPresented: $isShowingSettings) {
        SettingsSheet(
          useImperial: $useImperial, transfer: environment.transfer,
          sync: environment.sync, gyms: environment.gyms,
          // An import adds finished workouts, so the start screen's last workout may have
          // changed underneath the sheet, which does not make the start screen appear again.
          // A gym renamed or archived in Settings changes the names the start screen and the gym
          // picker show; an archived pick is cleared, and an explicit Not recorded pick stays.
          onDataChanged: {
            dataRevision &+= 1
            Task {
              await refreshLastWorkout()
              await refreshSavedWorkouts()
            }
            rereadGyms()
          }
        ) { isShowingSettings = false }
          .hardsetSheet()
      }
      .task { await prepare() }
      .onChange(of: isPresentingSheet) { _, isPresenting in
        // A receipt opens on a finish. The review prompt waits until it, or any other sheet, has
        // gone, so it never lands on top of something the lifter is reading.
        if !isPresenting { requestReviewIfPossible() }
      }
      // The sheets this view attached tell it when they close, through `isPresentingSheet`. A sheet
      // a screen below it presented, History's or Settings' own, does not, so a check held back by
      // one is retried until the window shows nothing presented, and then goes through the same
      // guards and the same policy as any other.
      .task(id: reviewDeferrals) {
        guard reviewDeferrals > 0 else { return }
        await retryReviewWhenNothingIsPresented()
      }
      // A failed start, or a failed read of the volume's working, is drawn on the start screen, away
      // from where VoiceOver's focus is, and nothing else says it happened. Keyed on the count of
      // failures, so a retry that fails with the same words is spoken again.
      .onChange(of: startFailureEvents) { _, _ in announce(startFailure?.message) }
      .onChange(of: volumeWorkingFailures) { _, _ in announce(volumeWorkingError) }
      .onChange(of: scenePhase) { _, phase in
        guard phase == .active, !Calendar.current.isDate(today, inSameDayAs: .now) else { return }
        today = .now
      }
  }

  /// The selected tab is `plateBlue`, set by the root's `.tint`; the other three are `chalkDim`,
  /// which SwiftUI has no modifier for, so `RootTabBarTint` names both colours on the bar itself.
  private var tabs: some View {
    TabView(selection: $selectedTab) {
      Tab("Train", systemImage: "figure.strengthtraining.traditional", value: RootTab.train) {
        NavigationStack {
          // On the stack rather than the start screen, so the Library opens from the live session
          // too. Progress and Volume send a lifter here mid-workout, and a destination that exists
          // only while the start screen is shown made that tap do nothing.
          trainTab
            .navigationDestination(isPresented: $isShowingLibrary) {
              LibraryScreen(catalog: environment.catalog, onChanged: { dataRevision &+= 1 })
            }
        }
        // On the stack, which outlives the start screen and the live session, so a receipt opened
        // when a workout finishes stays up as the screen under it changes. It is not on the start
        // screen, which carries the gym sheet, and a second sheet on one anchor never presents.
        .sheet(
          item: $receiptSelection,
          onDismiss: {
            guard receiptChanged else { return }
            receiptChanged = false
            dataRevision &+= 1
            Task {
              await refreshLastWorkout()
              await refreshSavedWorkouts()
            }
          }
        ) { selection in
          WorkoutReceiptScreen(
            sessionID: selection.id, store: environment.receipts, unit: unit,
            progression: environment.progression, saveAsWorkout: saveAsWorkoutTools,
            onChanged: { receiptChanged = true }
          )
          .hardsetSheet()
        }
      }
      Tab("Progress", systemImage: "chart.line.uptrend.xyaxis", value: RootTab.progress) {
        NavigationStack {
          // The screen draws its own header; the title stays as the screen's accessible name. A
          // finished workout, a deletion or an import changes it, so it re-reads on `dataRevision`.
          ProgressScreen(
            board: environment.progressBoard, progression: environment.progression, unit: unit,
            onShowSettings: { isShowingSettings = true },
            onShowLibrary: { showLibraryFromAnotherTab() },
            dataRevision: dataRevision
          )
          .navigationTitle("Progress")
          .hardsetTabRoot()
        }
      }
      Tab("Volume", systemImage: "chart.bar.xaxis", value: RootTab.volume) {
        NavigationStack {
          // The screen draws its own header; the title stays as the screen's accessible name.
          // A change saved in Settings re-reads the window on screen, keeping the figures visible
          // and the window the lifter stepped to while the read runs.
          WeeklyVolumeScreen(
            store: environment.volume, historyStore: environment.muscleHistory,
            dataRevision: dataRevision,
            onShowSettings: { isShowingSettings = true },
            onShowLibrary: { showLibraryFromAnotherTab() }
          )
          // Matches the screen's own header: the window is the last 7 days and can step back.
          .navigationTitle("Volume")
          .hardsetTabRoot()
        }
      }
      Tab("History", systemImage: "clock.arrow.circlepath", value: RootTab.history) {
        NavigationStack {
          HistoryScreen(
            store: environment.history, unit: unit, receipts: environment.receipts,
            progression: environment.progression,
            saveAsWorkout: saveAsWorkoutTools,
            // Deleting a workout or a set there can change which workout is the latest, and when a
            // saved workout was last done.
            onHistoryChanged: {
              Task {
                await refreshLastWorkout()
                await refreshSavedWorkouts()
              }
            },
            onShowSettings: { isShowingSettings = true },
            dataRevision: dataRevision
          )
          .navigationTitle("History")
          .hardsetTabRoot()
        }
      }
    }
    #if os(iOS)
      // Always attached and switched with `isEnabled`. The slot is reserved by the modifier, not
      // by its content, so an empty accessory still drew a pill above the tab bar; and adding or
      // removing the modifier itself gave the tab view a new identity, rebuilding every tab's
      // state each time a workout started or finished.
      .tabViewBottomAccessory(isEnabled: isAccessoryShown) { liveSessionAccessory }
      .tabBarMinimizeBehavior(coordinator != nil ? .onScrollDown : .automatic)
    #endif
  }

  /// A workout is open and the lifter is on another tab. On Train the session screen itself shows
  /// the sets and the rest bar, and the accessory would only repeat them above the tab bar.
  private var isAccessoryShown: Bool {
    coordinator != nil && selectedTab != .train
  }

  /// Whether a sheet is over the tabs. The review prompt waits for every one of these to close, so
  /// it can never cover a scorecard, Settings, a picker or a saved-workout editor.
  private var isPresentingSheet: Bool {
    isShowingSettings || receiptSelection != nil || workoutEditor != nil || isShowingLibrary
      || isChoosingGym || isAddingGym || volumeWorking != nil
  }

  /// Counts the finished workouts and asks for a rating when the policy allows it. The count is read
  /// after the receipt closes, so a history read cannot delay the scorecard the lifter just opened.
  private func requestReviewIfPossible() {
    guard reviewCheckPending, !isPresentingSheet, coordinator == nil else { return }
    reviewCheckPending = false
    Task {
      let finishedWorkoutCount: Int
      do {
        finishedWorkoutCount = try await environment.history.loadHistory(limit: 1).totalCount
      } catch {
        return
      }
      // A sheet or a new session can arrive while the count is read. Keep the check pending and
      // let its dismissal, or the next finish, try again.
      guard !isPresentingSheet, coordinator == nil else {
        reviewCheckPending = true
        reviewDeferrals += 1
        return
      }
      switch reviewPrompt.requestIfAppropriate(
        finishedWorkoutCount: finishedWorkoutCount,
        isSessionActive: false,
        isPresentingSheet: false
      ) {
      case .deferredByPresentation:
        // A screen below the root opened its own sheet after the guard above. Nothing was asked,
        // so keep the check, and wait for that sheet to close, rather than losing it.
        reviewCheckPending = true
        reviewDeferrals += 1
      case .asked, .declined:
        break
      }
    }
  }

  /// How often a held-back review check looks for the sheet in front of it to have closed.
  private static let reviewRetryInterval = Duration.seconds(1)

  /// Retries a held-back review check once nothing is presented: not a sheet this view attached, and
  /// not one a screen below it presented, which the window shows and the root's own flags do not.
  ///
  /// It only decides when to ask again. The ask itself is `requestReviewIfPossible`, so a session
  /// that has since opened, a sheet that has just come back and the policy's own rules (the third
  /// finished workout, once per version) are all checked there exactly as for a first attempt. The
  /// wait ends when the check is no longer pending, and with the view.
  private func retryReviewWhenNothingIsPresented() async {
    while reviewCheckPending {
      do { try await Task.sleep(for: Self.reviewRetryInterval) } catch { return }
      guard reviewCheckPending else { return }
      guard !isPresentingSheet, !ReviewPromptRequester.isPresentingSheetOnScreen() else { continue }
      requestReviewIfPossible()
      return
    }
  }

  /// Speaks a failure that is drawn where VoiceOver's focus is not.
  private func announce(_ message: String?) {
    guard let message, !message.isEmpty else { return }
    AccessibilityNotification.Announcement(message).post()
  }

  /// Loads the root, then what the start screen shows from it. Shared by the first appearance and
  /// "Try again", so a load that succeeds only on retry fills in everything a first load does.
  private func prepare() async {
    // Before the load, because a recovered workout rebuilds its targets in the lifter's unit.
    model.weightUnit = unit
    await model.load()
    guard model.isReady else { return }
    restorePendingGymPick()
    await refreshLastWorkout()
    await refreshSavedWorkouts()
  }

  // MARK: - Train

  @ViewBuilder private var trainTab: some View {
    if let coordinator {
      LiveSessionScreen(
        coordinator: coordinator,
        unit: unit,
        hooks: hooks,
        catalog: environment.catalog,
        gyms: environment.gyms,
        progression: environment.progression,
        // A session can belong to a gym archived since it began. It still has machines, so the
        // header says a gym is recorded rather than claiming there is none.
        gymName: gymName(for: coordinator.gymID) ?? (coordinator.gymID == nil ? nil : "Saved gym"),
        onShowSettings: { isShowingSettings = true },
        onFinished: {
          // A finished workout opens its receipt, with the scorecard at the top: how it went against
          // last time is the thing the lifter came to see. Not for a discarded one, which has no
          // receipt, nor for one finished with no sets logged.
          let didFinish = coordinator.isFinished
          let finished = didFinish && coordinator.hasLoggedSets
            ? coordinator.sessionID : nil
          model.clearFinishedWorkout()
          if let finished {
            receiptSelection = LastWorkoutReceipt(id: finished)
            // The prompt waits for the receipt to close, so the scorecard is read first.
            reviewCheckPending = true
          } else if didFinish {
            // A finished workout with no sets has no receipt and nothing to cover the prompt.
            reviewCheckPending = true
            requestReviewIfPossible()
          }
          // A finished workout changes what Progress, History and Volume read, which none of them
          // can see from here.
          dataRevision &+= 1
          // The workout just finished is now the last one, so the start screen says so, and a saved
          // workout it came from has a new last-done day and a new up-next.
          Task {
            await refreshLastWorkout()
            await refreshSavedWorkouts()
          }
        }
      )
      // The live session draws its own header, with the gym and the settings action. The title
      // stays as the screen's accessible name; the stock bar is hidden.
      .navigationTitle("Workout")
      .hardsetTabRoot()
    } else if model.isReady {
      startView
        .navigationTitle("Train")
        .hardsetTabRoot()
    } else if let error = model.lastError {
      preparationFailure(error)
        .navigationTitle("Train")
        .hardsetTabRoot()
    } else {
      VStack(alignment: .leading, spacing: 0) {
        trainHeader
        HardsetLoadingState("Preparing your workout…")
      }
      .background(Tokens.Color.canvas)
      .navigationTitle("Train")
      .hardsetTabRoot()
    }
  }

  /// The start screen's header: the settings action, and the movement library beside it.
  private var startHeader: some View {
    ScreenHeader("Train", subtitle: Self.dayLabel(today)) {
      HStack(spacing: Tokens.Spacing.regular) {
        // The word, not only the glyph. Volume, Progress and the body-part notes all send a lifter
        // to "Library", and an unlabelled icon is not something they can find by that name.
        Button {
          isShowingLibrary = true
        } label: {
          Label("Library", systemImage: "books.vertical")
            .labelStyle(.titleAndIcon)
            .font(Tokens.Text.provenance.weight(.medium))
            .foregroundStyle(Tokens.Color.chalk)
        }
        .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .center))
        .accessibilityHint("Opens every movement, with the body part and equipment each has")

        HeaderIconButton(systemImage: "gearshape", accessibilityLabel: "Settings", style: .bare) {
          isShowingSettings = true
        }
      }
    }
  }

  /// The Train header, with the settings action, shared by the start screen and the states before
  /// it so Settings is reachable while a workout is still being prepared.
  private var trainHeader: some View {
    ScreenHeader("Train", subtitle: Self.dayLabel(today)) {
      HeaderIconButton(systemImage: "gearshape", accessibilityLabel: "Settings", style: .bare) {
        isShowingSettings = true
      }
    }
  }

  /// The catalogue, the open workout or the gyms could not be read, so no new workout is offered.
  ///
  /// Said about the workout only, because that is all that is held back: the other tabs and
  /// Settings keep working. The error itself follows, small and selectable as on the startup
  /// screen, because on a phone with no debugger attached this is the only place to read it.
  private func preparationFailure(_ error: any Error) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.section) {
        trainHeader
        VStack(spacing: Tokens.Spacing.regular) {
          HardsetEmptyState(
            title: "Could not prepare a workout",
            detail: "Your history and exports are still available.",
            systemImage: "exclamationmark.triangle",
            actionTitle: "Try again",
            actionSystemImage: "arrow.clockwise",
            action: { Task { await prepare() } }
          )
          Text(verbatim: String(describing: error))
            .font(Tokens.Text.provenance)
            .foregroundStyle(Tokens.Color.chalkDim)
            .multilineTextAlignment(.center)
            .lineLimit(6)
            .textSelection(.enabled)
            .padding(.horizontal, Tokens.Spacing.section)
            .accessibilityLabel("Error details: \(String(describing: error))")
        }
      }
      .padding(.bottom, Tokens.Spacing.block)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Tokens.Color.canvas)
  }

  /// The start screen: where the lifter is, the one next step, the other ways to start, and what
  /// they did last time.
  ///
  /// Deliberately calm. There is no streak to keep and no prompt to train more, and nothing is
  /// filled in that the lifter has not recorded — with no history, the last-workout section is
  /// absent rather than a placeholder implying one.
  ///
  /// One card, and only one: the up-next saved workout, or the empty start when nothing is saved,
  /// holding the screen's one primary button. Everything after it is type on the canvas, in groups
  /// `block` apart, so the card is the first thing the eye lands on and the only raised surface.
  private var startView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.section) {
        // The gym is the header's own line, as it is on the live session: where the lifter is is
        // context for the title, not a card of its own.
        VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
          startHeader
          gymLine
            .padding(.horizontal, Tokens.Spacing.loose)
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.block) {
          if hasSavedWorkouts {
            savedWorkoutCards
          } else {
            StartWorkoutCard(failure: emptyFailureMessage, onStart: startEmptyWorkout)
          }
          savedWorkoutsFailure
          savedWorkoutActions
          lastWorkoutSection
        }
        .padding(.horizontal, Tokens.Spacing.loose)
      }
      .padding(.bottom, Tokens.Spacing.block)
      .animation(
        Tokens.Motion.adaptive(Tokens.Motion.reveal, reduceMotion: reduceMotion),
        value: startFailure
      )
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Tokens.Color.canvas)
    // A failure belongs to the visit it happened in; reopening the picker starts clean.
    .sheet(isPresented: $isChoosingGym, onDismiss: { gymError = nil }) { gymSheet.hardsetSheet() }
  }

  // MARK: - Saved workouts

  /// Whether a saved workout holds the card. Until the saved workouts have been read, and when the
  /// read failed, the empty start is the card, so there is always one way to start on the screen.
  private var hasSavedWorkouts: Bool {
    savedWorkouts.value?.templates.isEmpty == false
  }

  /// Why the empty "Start workout" failed, when that is what failed.
  private var emptyFailureMessage: String? {
    guard case .empty? = startFailure else { return nil }
    return StartFailure.empty.message
  }

  /// A failed read says so with a retry, because an absent list reads as saved workouts having been
  /// deleted. It follows the empty start's card, which works without them.
  @ViewBuilder private var savedWorkoutsFailure: some View {
    if savedWorkouts.loadFailed, savedWorkouts.value == nil {
      HardsetEmptyState(
        title: "Could not read your saved workouts",
        detail:
          "An empty workout still starts. Your saved workouts will show here once they can be read.",
        systemImage: "exclamationmark.triangle",
        actionTitle: "Try again",
        actionSystemImage: "arrow.clockwise",
        style: .quiet,
        action: { Task { await refreshSavedWorkouts() } }
      )
    }
  }

  /// The saved workouts, the up-next one as the screen's card and the rest as rows, once they have
  /// been read.
  ///
  /// Starting one is one tap on its button, with no confirmation: the workout opens with every
  /// movement, machine and set row ready. The up-next card carries the screen's one primary button;
  /// the empty start then moves down to a row under "More ways to start", so the screen never has
  /// two accent fills competing for the same tap.
  @ViewBuilder private var savedWorkoutCards: some View {
    if let saved = savedWorkouts.value, !saved.templates.isEmpty {
      WorkoutCardsView(
        cards: WorkoutCard.cards(
          templates: saved.templates, now: today, lastResult: saved.lastResult),
        failedStartTemplate: failedSavedWorkout?.id,
        failedStartMessage: failedSavedWorkout?.message,
        onStart: { startSavedWorkout($0) },
        onEdit: { id in
          guard let template = saved.templates.first(where: { $0.id == id }) else { return }
          workoutEditor = WorkoutEditorTarget(
            template: template, others: saved.templates.filter { $0.id != id })
        },
        onHistory: { historyTemplate = WorkoutHistoryTarget(id: $0) }
      )
      // Its own anchor, inside the cards. The editor sheet is already on the actions below, and a
      // second sheet on one anchor never presents.
      .sheet(item: $historyTemplate) { target in
        TemplateHistorySheet(
          templateID: target.id,
          // Only a card can set this, so the name is always here; the fallback keeps the title
          // honest if a read ever lands between the tap and the sheet.
          workoutName: saved.templates.first { $0.id == target.id }?.name ?? "Workout history",
          store: environment.templates,
          unit: unit
        )
        .hardsetSheet()
      }
    }
  }

  /// "More ways to start": the empty start when a saved workout holds the card, "Repeat last
  /// workout" and "New saved workout", below the card so the one next step comes first.
  ///
  /// The editor is its own sheet, attached here: the rows are always drawn once the saved workouts
  /// have been read, so the sheet has an anchor even when there are no cards, and the gym sheet
  /// stays alone on the start screen's own anchor, because a second sheet on one anchor never
  /// presents. Editing a card sets the same `workoutEditor`, so the sheet answers to both.
  @ViewBuilder private var savedWorkoutActions: some View {
    if let saved = savedWorkouts.value {
      WorkoutCardActions(
        canRepeatLast: saved.canRepeatLast,
        repeatFailure: repeatFailureMessage,
        onRepeatLast: { repeatLastWorkout() },
        onNew: { workoutEditor = WorkoutEditorTarget(template: nil, others: saved.templates) },
        onStartEmpty: saved.templates.isEmpty ? nil : { startEmptyWorkout() },
        emptyFailure: saved.templates.isEmpty ? nil : emptyFailureMessage
      )
      .sheet(item: $workoutEditor) { target in
        WorkoutEditorScreen(
          templates: environment.templates,
          catalog: environment.catalog,
          volume: environment.volume,
          template: target.template,
          others: target.others,
          onSaved: { Task { await refreshSavedWorkouts() } },
          onClose: { workoutEditor = nil }
        )
        .hardsetSheet()
      }
    }
  }

  /// Why "Repeat last workout" failed, when that is what failed.
  private var repeatFailureMessage: String? {
    guard case .repeatLast? = startFailure else { return nil }
    return StartFailure.repeatLast.message
  }

  /// The saved workout whose Start failed, if that is what failed, with its message. The card it
  /// belongs to draws the failure under its own Start button.
  private var failedSavedWorkout: (id: TemplateID, message: String)? {
    guard case .savedWorkout(let id, let name)? = startFailure else { return nil }
    return (id, StartFailure.savedWorkout(id, name).message)
  }

  /// Opens the Library from a tab that does not host it. The Library is a destination on the Train
  /// stack, so the tab changes first and the destination is asked for as that screen appears.
  private func showLibraryFromAnotherTab() {
    selectedTab = .train
    isShowingLibrary = true
  }

  /// A day, as the start screen's context line: "Saturday 7 November", in the device's format.
  private static func dayLabel(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.wide).day().month(.wide))
  }

  /// Sets where this workout is, which is what makes per-machine tracking reachable at all: a
  /// machine belongs to a gym, so a session with no gym can only ever log `machineID == nil`.
  ///
  /// Stated as one line of type under the title rather than a required step or a card, and drawn as
  /// the live session draws the same fact: a pin, the name in `chalkDim` and a chevron that says it
  /// opens. It is preselected from the last gym used, so the common case, training at the same
  /// place, costs nothing. With no gym it is an invitation in full `chalk`, with the reason under
  /// it, not a warning: training without one is a valid choice.
  private var gymLine: some View {
    let isSet = selectedGymName != nil
    return VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
      Button {
        isChoosingGym = true
      } label: {
        HStack(spacing: Tokens.Spacing.snug) {
          Image(systemName: isSet ? "mappin.and.ellipse" : "plus")
            .font(Tokens.Text.provenance.weight(.medium))
            .accessibilityHidden(true)
          // Wraps rather than truncating at any size: a long gym name is the whole point of the
          // line, and the accessibility audit flags a single-line limit as clipping at larger text.
          Text(selectedGymName.map { "Training at \($0)" } ?? gymInvitation)
            .font(Tokens.Text.provenance.weight(.medium))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
          if isSet {
            Image(systemName: "chevron.down")
              .font(Tokens.Text.caption.weight(.semibold))
              .accessibilityHidden(true)
          }
        }
        .foregroundStyle(isSet ? Tokens.Color.chalkDim : Tokens.Color.chalk)
      }
      .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .leading))
      .accessibilityLabel(gymCardAccessibilityLabel)
      .accessibilityHint("Opens the list of gyms")
      // Begins with the words on the line, so a Voice Control user can say what they see.
      .accessibilityInputLabels(
        selectedGymName.map { [$0, "Change gym", "Gym"] } ?? [gymInvitation, "Gym"])

      if !isSet {
        Text("Optional. Loads are recorded per machine, and machines belong to a gym.")
          .font(Tokens.Text.caption)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var selectedGymName: String? {
    gymName(for: model.selectedGym)
  }

  /// "Add" when there is nothing to choose from yet, "Choose" when there is. Asking someone to
  /// add a gym they already have would send them to the wrong button.
  private var gymInvitation: String {
    model.gymOptions.isEmpty ? "Add a gym to track machines" : "Choose a gym to track machines"
  }

  private var gymCardAccessibilityLabel: String {
    if let selectedGymName {
      return "Training at \(selectedGymName)"
    }
    return gymInvitation
  }

  /// A gym's name from the list already loaded for the picker. `nil` for no gym, and for one that
  /// has since been archived, so a header never names a place the app cannot show.
  private func gymName(for id: GymID?) -> String? {
    guard let id else { return nil }
    return model.gymOptions.first { $0.id == id }?.name
  }

  // MARK: - Last workout

  private var lastWorkout: SessionSummary? { lastWorkoutSnapshot.value?.first }

  /// The newest finished workout, as it was recorded, opening its receipt: a short, calm summary
  /// under its label and a hairline, with nothing boxed, so it never competes with the card above.
  ///
  /// The receipt is a static record, so the section still cannot be mistaken for a plan to repeat.
  /// Duration appears only when the timeline is plausible — a forgotten session is not presented as
  /// a six-hour effort here any more than it is in history. With no finished workout read, it says
  /// so in words; before the read has returned, or if it failed, nothing is drawn, so this never
  /// appears on a guess.
  @ViewBuilder private var lastWorkoutSection: some View {
    if let lastWorkout {
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        SectionLabel("Last workout")
        VStack(alignment: .leading, spacing: 0) {
          sectionRule
          Button {
            receiptSelection = LastWorkoutReceipt(id: lastWorkout.id)
          } label: {
            lastWorkoutContent(lastWorkout)
              .padding(.vertical, Tokens.Spacing.regular)
          }
          .buttonStyle(
            InlineControlStyle(
              minHeight: Tokens.loggerTapTarget, alignment: .leading, fullWidth: true)
          )
          .accessibilityHint("Opens the receipt")
        }
        // The volume is a sum the lifter cannot be asked to take on trust, so it opens the sets it
        // was summed from. Its own control beneath the block's button, never inside it, so a tap
        // here explains the figure and a tap anywhere above opens the receipt.
        if summaryFigures(lastWorkout).volume != nil {
          WorkedFromButton("Worked from", style: .compact) { showVolumeWorking(for: lastWorkout) }
            .accessibilityLabel("Worked from, volume")
            .accessibilityHint("Shows the sets this volume was summed from")
          if let volumeWorkingError {
            Text(volumeWorkingError)
              .font(Tokens.Text.provenance)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      .sheet(item: $volumeWorking) { presentation in
        WorkedFromSheet(account: presentation.account)
          .hardsetSheet()
      }
    } else if lastWorkoutSnapshot.value != nil {
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        SectionLabel("Last workout")
        VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
          sectionRule
          VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
            Text("No sessions yet")
              .font(Tokens.Text.headline)
              .foregroundStyle(Tokens.Color.chalk)
            Text("Start a workout and your last one will live here.")
              .font(Tokens.Text.provenance)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityElement(children: .combine)
        }
      }
    }
  }

  /// Opens the working behind the last workout's volume. The sets are read when it is asked for, from
  /// the receipt, and the volume is summed from them by `SessionVolume`'s rules, so what the sheet
  /// says is what the figure did. A failed read says so on the screen, because a control that
  /// appeared to do nothing is what this app is not allowed to have.
  private func showVolumeWorking(for summary: SessionSummary) {
    volumeWorkingError = nil
    let receipts = environment.receipts
    let id = summary.id
    let format = WorkedFromFormat(unit: unit)
    let named = summary.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let heading = named.isEmpty ? Self.sessionDate(summary.timeline.startedAt) : named
    Task {
      do {
        let receipt = try await receipts.load(id)
        let working = SessionVolumeWorking.derive(lines: receipt.lines)
        volumeWorking = WorkedFromPresentation(working.account(title: heading, format: format))
      } catch {
        volumeWorkingError = "Could not read this workout's sets. Your logged sets are safe."
        volumeWorkingFailures += 1
      }
    }
  }

  /// The hairline under the section label, where the summary begins.
  private var sectionRule: some View {
    Rectangle()
      .fill(Tokens.Color.hairline)
      .frame(height: Tokens.Stroke.hairline)
      .accessibilityHidden(true)
  }

  /// The title and when, its length, one line of figures, what the volume adds up, and the
  /// movements. The figures are measurements, set at `setEntry` with their unit words beside them:
  /// large enough to read at a glance and small enough to stay a summary under the card.
  private func lastWorkoutContent(_ summary: SessionSummary) -> some View {
    let title = summary.title.trimmingCharacters(in: .whitespacesAndNewlines)
    let date = Self.sessionDate(summary.timeline.startedAt)
    let duration = summary.hasImplausibleDuration ? nil : summary.timeline.duration

    return VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      // Side by side at ordinary sizes; at accessibility sizes the duration drops under the
      // title instead of squeezing it into a narrow column.
      headerLayout {
        VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
          Text(title.isEmpty ? date : title)
            .font(Tokens.Text.headline)
            .foregroundStyle(Tokens.Color.chalk)
          if !title.isEmpty {
            Text(date)
              .font(Tokens.Text.caption)
              .foregroundStyle(Tokens.Color.chalkDim)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if let length = duration?.workoutLengthText {
          // The same length format the history list uses, so the two never disagree.
          Label(length, systemImage: "clock")
            .labelStyle(.titleAndIcon)
            .font(Tokens.Text.figure)
            .foregroundStyle(Tokens.Color.chalkDim)
            .accessibilityLabel("Duration \(duration?.workoutLengthSpoken ?? length)")
        }

        // With nothing boxed, the chevron is what says the block opens. At accessibility sizes the
        // header stacks, and the hint says it instead.
        if !dynamicTypeSize.isAccessibilitySize {
          Image(systemName: "chevron.right")
            .font(Tokens.Text.caption.weight(.semibold))
            .foregroundStyle(Tokens.Color.chalkDim)
            .accessibilityHidden(true)
        }
      }

      if summary.volume.isEmpty {
        Text("Finished with no sets logged.")
          .font(Tokens.Text.label)
          .foregroundStyle(Tokens.Color.chalkDim)
      } else {
        // The volume leads when there is one: a sum of the loads and reps the lifter logged. With no
        // volume, as in a bodyweight session, there is nothing honest to lead with and the counts
        // are the line.
        let figures = summaryFigures(summary)
        VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
          summaryLine(([figures.volume].compactMap { $0 }) + figures.counts)
          if let volume = figures.volume {
            // What the sum adds up, in `MachineLoadType`'s words, so "1,280 kg" is never read as a
            // lift or a force measured at a handle.
            Text(volume.label)
              .font(Tokens.Text.caption)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
      }

      if !summary.exerciseNames.isEmpty {
        Text(summary.exerciseNames.joined(separator: ", "))
          .font(Tokens.Text.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
  }

  /// The summary's figures: one line when they fit, two to a line when they do not, and one to a
  /// line at accessibility sizes. A figure and its unit word never part.
  @ViewBuilder private func summaryLine(_ figures: [SummaryFigure]) -> some View {
    if dynamicTypeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        ForEach(figures) { summaryFigure($0) }
      }
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.section) {
          ForEach(figures) { summaryFigure($0) }
        }
        .fixedSize(horizontal: true, vertical: false)
        Grid(
          alignment: .leadingFirstTextBaseline, horizontalSpacing: Tokens.Spacing.section,
          verticalSpacing: Tokens.Spacing.snug
        ) {
          ForEach(Array(stride(from: 0, to: figures.count, by: 2)), id: \.self) { start in
            GridRow {
              summaryFigure(figures[start])
              if start + 1 < figures.count {
                summaryFigure(figures[start + 1])
              }
            }
          }
        }
      }
    }
  }

  private func summaryFigure(_ figure: SummaryFigure) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.tight) {
      Text(figure.value)
        .hardsetText(.setEntry)
        .monospacedDigit()
        .foregroundStyle(Tokens.Color.chalk)
        .fixedSize()
      Text(figure.unit)
        .hardsetText(.unit)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var headerLayout: AnyLayout {
    dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.snug))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Tokens.Spacing.regular))
  }

  /// Working sets and reps, and volume apart from them, in the unit the lifter reads, rounded to
  /// whole units.
  ///
  /// Volume is left out when it rounds to zero rather than shown as "0 kg": bodyweight work has
  /// real sets and reps and no added load, and a zero there reads as a session that did nothing.
  private func summaryFigures(
    _ summary: SessionSummary
  ) -> (counts: [SummaryFigure], volume: SummaryFigure?) {
    let volume = summary.volume
    let counts: [SummaryFigure] = [
      SummaryFigure(
        value: volume.workingSets.formatted(),
        unit: volume.workingSets == 1 ? "working set" : "working sets"),
      SummaryFigure(value: volume.reps.formatted(), unit: volume.reps == 1 ? "rep" : "reps"),
    ]
    let displayed = unit.fromKilograms(volume.volumeKg).rounded()
    guard displayed > 0 else { return (counts, nil) }
    let item = StatLedger.Item.volume(displayed, unit: unit, loadTypes: summary.loadTypes)
    return (counts, SummaryFigure(value: item.value, unit: item.unit ?? "", label: item.label))
  }

  /// "Thursday 5 November", with the year added only when it is not this year, so an old session
  /// is never read as a recent one.
  private static func sessionDate(_ date: Date) -> String {
    let style: Date.FormatStyle = .dateTime.weekday(.wide).day().month(.wide)
    if Calendar.current.isDate(date, equalTo: Date.now, toGranularity: .year) {
      return date.formatted(style)
    }
    return date.formatted(style.year())
  }

  // MARK: - Gyms

  private var gymSheet: some View {
    NavigationStack {
      GymPickerView(
        gyms: model.gymOptions.map { GymOption(id: $0.id, name: $0.name) },
        selected: model.selectedGym,
        errorMessage: gymError,
        errorEvent: gymFailures,
        spokenError: gymError,
        onSelect: { id in
          chooseGym(id)
          isChoosingGym = false
        },
        onAddGym: { isAddingGym = true }
      )
      .hardsetNavigationTitle("Choose a gym")
      // Opening the list reads the gyms again. The failure's own words say to close and reopen the
      // list to try again, so reopening has to be the retry; and a failure raised while the list
      // was closed, from Settings, is then either confirmed here or cleared, never kept to be
      // shown and spoken after the gyms have been read fine.
      .task { rereadGyms() }
      // Tapping a row is the choice, so this button only closes: "Cancel", in the cancellation
      // slot, as in the workout's own gym picker and every other picker.
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { isChoosingGym = false }
            .hardsetToolbarAction()
        }
      }
      // Attached INSIDE the gym sheet on purpose. Two `.sheet` modifiers on the same anchor means
      // the second one silently never presents: "Add a gym" was a button that did nothing.
      .sheet(isPresented: $isAddingGym, onDismiss: { addGymError = nil }) {
        NameEntrySheet(
          title: "Add a gym",
          prompt: "Name",
          footnote: "Machines are recorded per gym, so this is what groups them.",
          errorMessage: addGymError,
          onConfirm: { name in addGym(named: name) },
          onCancel: { isAddingGym = false }
        )
        .hardsetSheet()
      }
    }
  }

  /// `try?` deliberately, unlike the gym write below: this reads something optional to show, and a
  /// failure leaves the card absent rather than wrong. The history tab, which depends entirely on
  /// the same read, states its failure in full.
  private func refreshLastWorkout() async {
    let store = environment.history
    await lastWorkoutSnapshot.load { try await store.loadRecentSessions(limit: 1) }
  }

  /// Takes the name as an argument rather than reading it back out of state. The version that
  /// read `@State` written by a `TextField` inside an `.alert` received an empty string every
  /// time, so no gym was ever created even though the field visibly held text.
  ///
  /// What the gym list says when the gyms could not be read again. It tells the lifter to close and
  /// reopen the list, which `gymSheet` makes the retry.
  private static let gymsUnreadable =
    "Your gyms could not be re-read. Close and reopen the list to try again."

  /// Reads the gyms again for the picker, and says what happened. A read that works clears
  /// `gymError`: whatever an earlier read raised, from Settings or from opening the list, is no
  /// longer the case, and left standing it would be shown and spoken as if it were. A read that
  /// fails raises it and counts it, so the picker speaks it if it is up and speaks what is waiting
  /// for it when it opens.
  private func rereadGyms() {
    do {
      try model.refreshGyms()
      gymError = nil
    } catch {
      gymError = Self.gymsUnreadable
      gymFailures += 1
    }
  }

  /// The name sheet closes only once the gym exists. When the write fails it stays up with the
  /// reason inside it, so the name the lifter typed is still there to try again.
  private func addGym(named name: String) {
    guard !name.isEmpty else { return }
    let id: GymID
    do {
      id = try environment.gyms.createGym(name: name)
    } catch {
      // In the lifter's words. The error's own description is the database's, statement and all.
      addGymError = "“\(name)” could not be saved. Try again."
      return
    }
    isAddingGym = false
    chooseGym(id)
    do {
      try model.refreshGyms()
      gymError = nil
      isChoosingGym = false
    } catch {
      // The write succeeded; a failed follow-up read must not claim it did not.
      gymError = "The gym was saved, but its list could not be read."
      gymFailures += 1
    }
  }

  /// Selects where the next workout is, and keeps the pick for this scene until a workout records
  /// it, so iOS ending the app in the background between choosing and starting does not lose it.
  private func chooseGym(_ id: GymID?) {
    model.selectedGym = id
    pendingGymPick = id?.rawValue.uuidString ?? Self.noGymPick
  }

  /// Puts back a pick kept by `chooseGym` once the saved gyms are known. One that can no longer be
  /// applied, such as a gym archived since, is dropped and the learned default stands.
  private func restorePendingGymPick() {
    guard !pendingGymPick.isEmpty else { return }
    let restored: Bool
    if pendingGymPick == Self.noGymPick {
      restored = model.restoreGymPick(nil)
    } else if let raw = UUID(uuidString: pendingGymPick) {
      restored = model.restoreGymPick(GymID(rawValue: raw))
    } else {
      restored = false
    }
    if !restored { pendingGymPick = "" }
  }

  /// `pendingGymPick`'s value for "Not recorded", which is a real choice and not the absence of one.
  private static let noGymPick = "none"

  /// What a receipt needs to offer "Save as workout", from the Train tab and from History alike.
  private var saveAsWorkoutTools: SaveAsWorkoutTools {
    SaveAsWorkoutTools(
      templates: environment.templates, catalog: environment.catalog, volume: environment.volume,
      onSaved: { Task { await refreshSavedWorkouts() } })
  }

  /// One tap from a card to a workout with every movement, machine and set row ready.
  private func startSavedWorkout(_ id: TemplateID) {
    guard let template = savedWorkouts.value?.templates.first(where: { $0.id == id }) else { return }
    do {
      try model.startWorkout(from: template, unit: unit, rest: RestPreferences())
      startFailure = nil
      pendingGymPick = ""
    } catch {
      startFailure = .savedWorkout(id, template.name)
      startFailureEvents += 1
    }
  }

  private func repeatLastWorkout() {
    do {
      try model.repeatLastWorkout(unit: unit)
      startFailure = nil
      pendingGymPick = ""
    } catch {
      startFailure = .repeatLast
      startFailureEvents += 1
    }
  }

  /// `try?` for the last-done session, its scorecard and the repeat check on purpose: they only add
  /// "beat 4 of 6 last time" to the up-next card and the Repeat button, and a read that fails leaves
  /// the cards saying what they can say. The workouts themselves are read with the loader, which
  /// states a failure by drawing nothing.
  private func refreshSavedWorkouts() async {
    let templates = environment.templates
    let receipts = environment.receipts
    let logger = environment.logger
    await savedWorkouts.load {
      let loaded = try await templates.loadTemplates()
      var lastResult: WorkoutCard.LastResult?
      if let upNext = WorkoutRotation.upNextOrder(loaded).first,
        let session = try? await templates.lastFinishedSession(for: upNext.id),
        let scorecard = try? await receipts.load(session).scorecard
      {
        lastResult = WorkoutCard.LastResult(
          workout: upNext.id, beaten: scorecard.beatenCount, compared: scorecard.comparedCount)
      }
      return SavedWorkouts(
        templates: loaded, lastResult: lastResult,
        canRepeatLast: (try? logger.hasRepeatableWorkout()) ?? false)
    }
  }

  private func startEmptyWorkout() {
    do {
      try model.startWorkout()
      startFailure = nil
      // The pick is spent: the session recorded it, and the learned default takes over again.
      pendingGymPick = ""
    } catch {
      startFailure = .empty
      startFailureEvents += 1
    }
  }

  // MARK: - Accessory

  /// The open workout, from another tab: its sets and the rest, and one tap back to it.
  ///
  /// A button, as a now-playing bar is: it looked like one and did nothing, so a lifter checking
  /// History between sets had to find the Train tab, which may be minimised, to get back.
  @ViewBuilder private var liveSessionAccessory: some View {
    if let coordinator {
      Button {
        selectedTab = .train
      } label: {
        HStack(spacing: Tokens.Spacing.snug) {
          // A steady mark, not a pulse: the workout is open, and nothing about that changes from
          // second to second, so nothing here moves.
          Circle()
            .fill(Tokens.Color.plateBlue)
            .frame(width: Tokens.Spacing.snug, height: Tokens.Spacing.snug)
            .accessibilityHidden(true)
          loggedSetsLine(coordinator.loggedSetCount)
          Spacer(minLength: 0)
          accessoryRest
        }
        .padding(.horizontal, Tokens.Spacing.loose)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The whole pill answers a tap, not only its text.
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      // The accessory is a fixed-height slot in the tab bar's chrome, like the tab bar itself: its
      // text stops growing at XXL, and from there a long press shows it in the Large Content
      // Viewer, as the tab bar's own labels do.
      .dynamicTypeSize(...DynamicTypeSize.xxLarge)
      #if os(iOS)
        .accessibilityShowsLargeContentViewer {
          Label {
            Text("^[\(coordinator.loggedSetCount) set](inflect: true) logged")
          } icon: {
            Image(systemName: "figure.strengthtraining.traditional")
          }
        }
      #endif
      .accessibilityLabel(
        Text("Workout in progress, ^[\(coordinator.loggedSetCount) set](inflect: true) logged")
      )
      // The label replaces the button's content, so the rest is restated here or it would never
      // be spoken.
      .accessibilityValue(restAccessibilityValue)
      .accessibilityHint("Returns to the workout")
    }
  }

  /// The rest as the accessory shows it: counting down, or frozen while paused. The rest controls
  /// themselves are one tap away on the workout.
  @ViewBuilder private var accessoryRest: some View {
    let state = hooks.state()
    if case .running(let endsAt) = state {
      Image(systemName: "timer")
        .font(Tokens.Text.caption.weight(.semibold))
        .foregroundStyle(Tokens.Color.plateBlue)
        .accessibilityHidden(true)
      // System-rendered from the deadline, so the accessory costs no updates.
      Text(timerInterval: Date()...max(endsAt, Date()), countsDown: true)
        .font(Tokens.Text.figure)
        .foregroundStyle(Tokens.Color.plateBlue)
    } else if case .paused(let remaining) = state {
      // Static, like the rest bar's paused figure: nothing is counting, so nothing ticks.
      Image(systemName: "pause.fill")
        .font(Tokens.Text.caption.weight(.semibold))
        .foregroundStyle(Tokens.Color.chalkDim)
        .accessibilityHidden(true)
      Text(remaining.clockString)
        .font(Tokens.Text.figure)
        .foregroundStyle(Tokens.Color.chalkDim)
    }
  }

  /// The rest for VoiceOver, rendered by the system from the deadline like the visible countdown.
  /// Empty when no rest is running or paused.
  private var restAccessibilityValue: Text {
    let state = hooks.state()
    if case .running(let endsAt) = state {
      return Text("Resting, ")
        + Text(timerInterval: Date()...max(endsAt, Date()), countsDown: true)
        + Text(" left")
    }
    if case .paused(let remaining) = state {
      return Text("Rest paused, \(remaining.clockString) left")
    }
    return Text(verbatim: "")
  }

  /// "3 sets logged", with the count alone set as a figure.
  ///
  /// Two texts rather than one inflected string, so the count can take the figure face without
  /// reaching into an attributed string's runs. The noun agrees with the count, so one set does not
  /// read "1 sets"; the accessory's spoken label keeps the system's inflection for VoiceOver.
  private func loggedSetsLine(_ count: Int) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.tight) {
      Text(count, format: .number)
        .font(Tokens.Text.figure)
      Text(count == 1 ? "set logged" : "sets logged")
        .font(Tokens.Text.label)
    }
    .foregroundStyle(Tokens.Color.chalk)
    .lineLimit(1)
  }
}

/// The root's tabs, as the tab view's selection.
private nonisolated enum RootTab: Hashable, Sendable {
  case train, progress, volume, history
}

/// The tab bar's item colours, named on UIKit's appearance proxy because SwiftUI tints only the
/// selected tab and has nothing for the others.
///
/// Selected is `plateBlue` and unselected `chalkDim`, in both appearances and under Increase
/// Contrast, from the tokens' own dynamic colours, so each resolves against the bar's traits. Left
/// to the system, the items took the bar's adaptive glass foreground: a render of the light Train
/// tab drew all four items white on the near-white canvas, and the selected one was not blue in
/// either appearance. Naming both colours makes the bar read the same wherever it is drawn. The
/// proxy styles only bars created after it is set, so the root applies it once, from its
/// initialiser, before the first tab bar exists.
@MainActor
private enum RootTabBarTint {
  private static var isApplied = false

  static func apply() {
    guard !isApplied else { return }
    isApplied = true
    #if os(iOS)
      let bar = UITabBar.appearance()
      bar.tintColor = UIColor(Tokens.Color.plateBlue)
      bar.unselectedItemTintColor = UIColor(Tokens.Color.chalkDim)
    #endif
  }
}
