import HardsetCore
import HardsetStore
import HardsetUI
import SwiftUI

/// Past workouts, wired.
///
/// Draws its own header in every state, because the History tab hides the stock navigation bar.
/// Until the first read finishes it says it is reading rather than claiming there are no workouts:
/// "No workouts yet" for the instant before the list arrives would be a small lie.
///
/// Reads a page of the newest workouts and says how many exist in total, with a control to read
/// older ones. A workout can be deleted from its card's context menu or from its receipt, which
/// also removes single mis-logged sets; both are confirmed first. The list re-reads after a
/// correction and whenever the app returns to the foreground.
///
/// A search field finds an old workout by movement, machine or gym. Typing waits for a pause before
/// anything is read, a newer keystroke cancels the read in flight, and the answer is the same list
/// of workouts, newest first, opening the same receipt. A search that matches nothing says so by
/// name rather than drawing an empty screen.
///
/// A calendar button opens a picker of the months that hold workouts. Choosing one starts the list at
/// that month's last workout and pages older from there, so a period three years back is two taps
/// away; "Back to latest workouts" returns to the newest. The month list is read when the picker
/// opens, not on every appearance of the screen.
@MainActor
public struct HistoryScreen: View {
  /// Owns the read. A newer request cancels an older one, and a cancelled or stale completion
  /// never replaces what is on screen.
  @State private var snapshot = SnapshotLoader<HistoryListing>()

  @State private var selectedSession: ReceiptSelection?
  @State private var olderRequest = 0
  /// Bumped to re-read: after a correction, and when the app comes back to the foreground.
  @State private var reloadToken = 0
  @State private var receiptChanged = false
  @State private var pendingDeletion: HistoryRow?
  @State private var deletionFailed = false
  /// Owns the search read, apart from the list's, so typing never disturbs the list underneath it
  /// and clearing the field returns to it exactly as it was.
  @State private var searchSnapshot = SnapshotLoader<HistorySearchListing>()
  @State private var searchText = ""
  @State private var olderSearchRequest = 0
  @State private var searchRetryRequest = 0
  /// The words whose answer VoiceOver was last told, so a refresh or a longer page of the same
  /// matches does not announce itself again.
  @State private var announcedQuery: String?
  /// The month the list starts from, when the lifter jumped to one; `nil` starts at the newest.
  @State private var anchor: HistoryMonth?
  @State private var isChoosingMonth = false
  /// Owns the read of the months that hold workouts, so the picker shows a failure rather than an
  /// empty list, and a slow read is cancelled when the picker closes.
  @State private var monthsSnapshot = SnapshotLoader<[HistoryMonth]>()
  @Environment(\.scenePhase) private var scenePhase

  private let receipts: ReceiptStore?
  private let store: HistoryStore
  private let unit: WeightUnit
  private let progression: ProgressionStore?
  private let saveAsWorkout: SaveAsWorkoutTools?
  private let onHistoryChanged: (() -> Void)?
  private let onShowSettings: (() -> Void)?
  /// Changes when saved history changed somewhere this screen cannot see, such as an import in
  /// Settings presented over this tab. Each change re-reads, keeping the current list on screen.
  private let dataRevision: Int

  private static let title = "History"
  private static let pageSize = 50
  /// How long typing must pause before a search reads anything. Short enough to feel immediate,
  /// long enough that a word typed at speed is one read and not five.
  private static let searchPause = Duration.milliseconds(250)

  /// What was typed, without the spaces around it.
  private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
  /// A search is showing once the query is long enough to search; shorter, the list is untouched.
  private var isSearching: Bool { HistoryStore.isSearchable(query) }

  private var loadKey: LoadKey {
    LoadKey(olderRequest: olderRequest, token: reloadToken, revision: dataRevision, anchor: anchor?.start)
  }

  private var searchKey: SearchKey {
    SearchKey(
      query: isSearching ? query : "", olderRequest: olderSearchRequest,
      retryRequest: searchRetryRequest, token: reloadToken, revision: dataRevision)
  }

  /// - Parameters:
  ///   - progression: Opens each movement's load history from a receipt. Defaults to the receipt
  ///     store's own reader over the same database.
  ///   - saveAsWorkout: Offers "Save as workout" on a receipt, when present.
  ///   - onHistoryChanged: Called after a workout or set was deleted, so other screens showing
  ///     history, such as the start screen's last workout, can re-read.
  ///   - onShowSettings: Draws the Settings button in the header, as the Train tab does.
  ///   - dataRevision: Bumped by the caller after an outside change to saved workouts.
  public init(
    store: HistoryStore,
    unit: WeightUnit,
    receipts: ReceiptStore? = nil,
    progression: ProgressionStore? = nil,
    saveAsWorkout: SaveAsWorkoutTools? = nil,
    onHistoryChanged: (() -> Void)? = nil,
    onShowSettings: (() -> Void)? = nil,
    dataRevision: Int = 0
  ) {
    self.dataRevision = dataRevision
    self.receipts = receipts
    self.store = store
    self.unit = unit
    // The receipt store reads the same database, so load history works even when the caller only
    // wires receipts.
    self.progression = progression ?? receipts?.progression
    self.saveAsWorkout = saveAsWorkout
    self.onHistoryChanged = onHistoryChanged
    self.onShowSettings = onShowSettings
  }

  public var body: some View {
    Group {
      if snapshot.loadFailed {
        // Scrollable so the pull-to-refresh the message promises actually works.
        ScrollView {
          VStack(alignment: .leading, spacing: Tokens.Spacing.section) {
            header
            HardsetEmptyState(
              title: "Could not read your history",
              detail: "Your logged sets are safe. Pull down to try again.",
              systemImage: "exclamationmark.triangle"
            )
          }
          .padding(.bottom, Tokens.Spacing.block)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Color.canvas)
      } else if let listing = snapshot.value {
        let shown = showing(listing)
        HistoryView(
          grouped: shown.grouped,
          unit: unit,
          title: Self.title,
          subtitle: shown.subtitle,
          search: HistorySearch(
            text: $searchText, state: shown.state,
            // A search spans all of history, so there is nowhere to jump while one is showing, and
            // nothing to jump to before a workout has been finished.
            onJumpToMonth: !isSearching && (listing.totalCount > 0 || anchor != nil)
              ? { isChoosingMonth = true } : nil,
            onBackToLatest: !isSearching && anchor != nil ? { jump(to: nil) } : nil,
            // Re-keys the search task, which re-reads the same query at once.
            onRetry: { searchRetryRequest &+= 1 }),
          onSelect: receipts == nil ? nil : { selectedSession = ReceiptSelection(id: $0.id) },
          onShowOlder: shown.showOlder,
          isLoadingOlder: shown.isLoadingOlder,
          olderPageFailed: shown.olderPageFailed,
          onDelete: receipts == nil ? nil : { pendingDeletion = $0 },
          onShowSettings: onShowSettings
        )
      } else {
        VStack(alignment: .leading, spacing: 0) {
          header
          HardsetLoadingState("Reading your history…")
        }
        .background(Tokens.Color.canvas)
      }
    }
    .task(id: loadKey) { [key = loadKey] in await load(key) }
    // A keystroke cancels the read or debounce of the one before.
    .task(id: searchKey) { [key = searchKey] in await search(key) }
    .onChange(of: isSearching) { _, searching in
      if !searching { announcedQuery = nil }
    }
    .refreshable {
      await load(loadKey)
      await search(searchKey)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { reloadToken &+= 1 }
    }
    .sheet(isPresented: $isChoosingMonth) {
      HistoryMonthJumpSheet(
        content: monthsContent,
        selected: anchor?.start,
        onSelect: { month in jump(to: month) },
        onCancel: { isChoosingMonth = false }
      )
      // Read each time the picker opens, so a workout finished since is in it.
      .task { await loadMonths() }
      .hardsetSheet()
    }
    .sheet(item: $selectedSession, onDismiss: { receiptDismissed() }) { id in
      if let receipts {
        WorkoutReceiptScreen(
          sessionID: id.id, store: receipts, unit: unit, progression: progression,
          saveAsWorkout: saveAsWorkout, onChanged: { receiptChanged = true }
        )
        .hardsetSheet()
      }
    }
    // An alert, not a confirmation dialog: a dialog can be drawn as a popover with no Cancel row.
    .alert(
      "Delete this workout?",
      isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
      presenting: pendingDeletion
    ) { row in
      Button("Delete workout", role: .destructive) { Task { await delete(row) } }
      Button("Cancel", role: .cancel) {}
    } message: { row in
      // With the year whenever it is not this one: years of imported history repeat every date.
      Text(HistoryView.fullDateText(row.date) + ". "
        + WorkoutReceiptScreen.workoutDeletionMessage(
          setCount: row.volume.workingSets + row.volume.warmupSets))
    }
    .alert("Could not delete this workout", isPresented: $deletionFailed) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Nothing was removed. Try again.")
    }
  }

  private var header: some View {
    ScreenHeader(Self.title) {
      if let onShowSettings {
        HeaderIconButton(
          systemImage: "gearshape", accessibilityLabel: "Settings", style: .bare,
          action: onShowSettings)
      }
    }
  }

  /// Says when the list is a page of more, and how many more. `nil` lets the list state its own
  /// count when it holds everything. A list that starts at a month says where, and that newer
  /// workouts are not on it, so it is never read as the whole history.
  private static func subtitle(_ listing: HistoryListing) -> String? {
    if let month = listing.key.anchor {
      return HistoryCopy.anchoredSubtitle(
        month: month.formatted(.dateTime.month(.wide).year()),
        shown: listing.rows.count, total: listing.totalCount)
    }
    guard listing.hasMore else { return nil }
    return "Latest \(listing.rows.count) of \(listing.totalCount) workouts, newest first"
  }

  /// Starts the list at `month`, or back at the newest workouts for `nil`. The newest month is the
  /// newest workouts, so choosing it starts nowhere in particular.
  private func jump(to month: HistoryMonth?) {
    let newest = monthsSnapshot.value?.first?.start
    anchor = month?.start == newest ? nil : month
    isChoosingMonth = false
  }

  private var monthsContent: HistoryMonthJumpSheet.Content {
    if monthsSnapshot.loadFailed { return .failed }
    if let months = monthsSnapshot.value { return .months(months) }
    return .loading
  }

  private func loadMonths() async {
    let store = store
    let calendar = Calendar.current
    await monthsSnapshot.load { @MainActor in try await store.loadMonths(calendar: calendar) }
  }

  private func receiptDismissed() {
    guard receiptChanged else { return }
    receiptChanged = false
    reloadToken &+= 1
    onHistoryChanged?()
  }

  private func delete(_ row: HistoryRow) async {
    pendingDeletion = nil
    guard let receipts else { return }
    do {
      try await receipts.deleteSession(row.id)
    } catch ReceiptError.sessionNotFound {
      // Already gone, for example removed on another device; re-reading shows the truth.
    } catch {
      deletionFailed = true
      return
    }
    reloadToken &+= 1
    onHistoryChanged?()
  }

  private func load(_ key: LoadKey) async {
    guard key == loadKey else { return }
    let store = store
    let month = anchor
    let previous = snapshot.value
    let continuing = previous.flatMap { listing in
      listing.cursor != nil && key.appends(to: listing.key) ? listing : nil
    }
    let limit = continuing == nil && previous?.key.anchor == key.anchor
      ? max(previous?.rows.count ?? 0, Self.pageSize) : Self.pageSize
    await snapshot.load { @MainActor in
      do {
        let page = try await store.loadHistory(limit: limit, startedBefore: month?.end, after: continuing?.cursor)
        return HistoryListing(
          grouped: HistoryView.GroupedRows((continuing?.rows ?? []) + Self.rows(from: page)),
          totalCount: page.totalCount, cursor: page.nextCursor, key: key)
      } catch {
        guard let continuing, !(error is CancellationError) else { throw error }
        return HistoryListing(
          grouped: continuing.grouped, totalCount: continuing.totalCount,
          cursor: continuing.cursor, key: key, pageFailed: true)
      }
    }
    // When the anchored month has lost all its workouts, return to the newest workouts.
    if let month, let listing = snapshot.value, listing.key == key, listing.rows.isEmpty,
      key == loadKey, anchor?.start == month.start {
      anchor = nil
    }
  }

  /// Reads the matches for the current query. Retry and pagination keep the matching rows visible.
  private func search(_ key: SearchKey) async {
    let words = key.query
    guard HistoryStore.isSearchable(words) else { return }
    let store = store
    let previous = searchSnapshot.value
    let matching = previous.flatMap { $0.key.query == words ? $0 : nil }
    let continuing = matching.flatMap { listing in
      listing.cursor != nil && key.appends(to: listing.key, retrying: listing.failed) ? listing : nil
    }
    if matching == nil {
      do { try await Task.sleep(for: Self.searchPause) } catch { return }
    }
    guard key == searchKey else { return }
    let limit = continuing == nil ? max(matching?.rows.count ?? 0, Self.pageSize) : Self.pageSize
    await searchSnapshot.load { @MainActor in
      do {
        let page = try await store.searchHistory(words, limit: limit, after: continuing?.cursor)
        return HistorySearchListing(
          grouped: HistoryView.GroupedRows((continuing?.rows ?? []) + Self.rows(from: page)),
          totalCount: page.totalCount, cursor: page.nextCursor, key: key)
      } catch {
        if error is CancellationError { throw error }
        return HistorySearchListing(
          grouped: matching?.grouped ?? HistoryView.GroupedRows([]),
          totalCount: matching?.totalCount ?? 0, cursor: continuing?.cursor, key: key, failed: true)
      }
    }
    guard !Task.isCancelled, key == searchKey,
      let found = searchSnapshot.value, found.key == key else { return }
    announceAnswer(found)
  }

  private func announceAnswer(_ found: HistorySearchListing) {
    let words = found.key.query
    if found.failed {
      announcedQuery = nil
      AccessibilityNotification.Announcement(HistoryCopy.searchFailedTitle).post()
      return
    }
    guard announcedQuery != words else { return }
    announcedQuery = words
    AccessibilityNotification.Announcement(
      found.rows.isEmpty
        ? HistoryCopy.noMatchTitle(for: words)
        : HistoryCopy.searchSubtitle(query: words, shown: found.rows.count, total: found.totalCount)
    ).post()
  }

  private static func rows(from page: HistoryPage) -> [HistoryRow] {
    page.sessions.map { summary in
      HistoryRow(
        id: summary.id,
        title: summary.title,
        date: summary.timeline.startedAt,
        duration: summary.timeline.duration,
        exerciseNames: summary.exerciseNames,
        volume: summary.volume,
        hasImplausibleDuration: summary.hasImplausibleDuration,
        isImported: summary.isImported
      )
    }
  }

  /// What the list shows now: the whole history, or the answer to the query being typed.
  private struct Showing {
    var grouped: HistoryView.GroupedRows
    var subtitle: String?
    var state: HistorySearch.State
    var showOlder: (() -> Void)?
    var isLoadingOlder: Bool
    var olderPageFailed = false
  }

  private func showing(_ listing: HistoryListing) -> Showing {
    guard isSearching else {
      return Showing(
        grouped: listing.grouped, subtitle: Self.subtitle(listing), state: .idle,
        showOlder: listing.hasMore ? { olderRequest &+= 1 } : nil,
        isLoadingOlder: listing.key != loadKey, olderPageFailed: listing.pageFailed)
    }
    guard let found = searchSnapshot.value, !found.failed || found.key.query == query else {
      return Showing(
        grouped: HistoryView.GroupedRows([]),
        subtitle: nil, state: .searching(query), showOlder: nil, isLoadingOlder: false)
    }
    return Showing(
      grouped: found.grouped,
      subtitle: found.rows.isEmpty
        ? nil
        : HistoryCopy.searchSubtitle(
          query: found.key.query, shown: found.rows.count, total: found.totalCount),
      state: found.failed ? .failed(query) : .answered(found.key.query),
      showOlder: found.cursor != nil && !found.failed ? { olderSearchRequest &+= 1 } : nil,
      isLoadingOlder: found.key != searchKey)
  }
}

private nonisolated struct ReceiptSelection: Identifiable { let id: SessionID }

private nonisolated struct HistoryListing: Sendable {
  let grouped: HistoryView.GroupedRows
  let totalCount: Int
  let cursor: HistoryCursor?
  let key: LoadKey
  var pageFailed = false

  var rows: [HistoryRow] { grouped.rows }
  var hasMore: Bool { cursor != nil }
}

private nonisolated struct HistorySearchListing: Sendable {
  let grouped: HistoryView.GroupedRows
  let totalCount: Int
  let cursor: HistoryCursor?
  let key: SearchKey
  var failed = false

  var rows: [HistoryRow] { grouped.rows }
}

private nonisolated struct LoadKey: Hashable, Sendable {
  let olderRequest: Int
  let token: Int
  let revision: Int
  let anchor: Date?

  func appends(to previous: Self) -> Bool {
    token == previous.token && revision == previous.revision && anchor == previous.anchor
      && olderRequest != previous.olderRequest
  }
}

private nonisolated struct SearchKey: Hashable, Sendable {
  let query: String
  let olderRequest: Int
  let retryRequest: Int
  let token: Int
  let revision: Int

  func appends(to previous: Self, retrying: Bool) -> Bool {
    token == previous.token && revision == previous.revision
      && (olderRequest != previous.olderRequest || (retrying && retryRequest != previous.retryRequest))
  }
}
