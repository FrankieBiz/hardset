import HardsetCore
import SwiftUI

/// Picks a movement to add to the session.
///
/// Search is handed in as a binding and filtering is the caller's job, because the caller is the
/// one holding the database. This view sorts and groups what it is given, provides an intuitive
/// anatomical region filter rail, and reports choices.
///
/// Grouped by the muscle a movement primarily trains, because that is how a lifter looking at a
/// plan thinks about a gap — "I have nothing for hamstrings" — rather than alphabetically. Before
/// anything is typed, the movements the lifter logged most recently come first: every workout
/// starts empty, so rebuilding a usual session should be a tap per movement, not a search.
///
/// Each row is one 56 pt target: the name, the "also …" credit line beneath it, and the modality
/// as a tag, which is filled but not outlined because it is not something to tap. The picker
/// only offers to create a movement when the caller can actually create one, and then whenever
/// the search has no exact match. A failed read or save is stated in an error banner, never shown
/// as an empty catalogue.
public struct ExercisePickerView: View {
  /// How long a typed query waits before the caller searches for it. Both callers use this, so the
  /// live workout and the workout editor answer typing at the same pace: a word is searched once,
  /// when the typing pauses, and not once per letter. Clearing the field is not delayed.
  public static let searchDebounce = Duration.milliseconds(120)

  @Binding private var query: String
  private let entries: [CatalogEntry]
  private let recent: [CatalogEntry]
  private let errorMessage: String?
  private let errorEvent: Int?
  private let spokenError: String?
  private let onCancel: (() -> Void)?
  private let onCreate: ((String) -> Void)?
  private let onSelect: (CatalogEntry) -> Void
  /// `entries` grouped by primary muscle, each group by name, the groups in anatomical order.
  /// Worked out once when the caller hands over new results, not each time `body` runs, so a filter
  /// tap, a focus change or a text-size change only filters these groups.
  private let groupedSections: [MuscleSection]

  @State private var selectedCategory: MuscleFilterCategory?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// - Parameters:
  ///   - entries: The caller's search results for `query`, in any order.
  ///   - recent: Movements the lifter logged most recently, newest first. Shown above the muscle
  ///     sections while the search is empty, narrowed by the region filter like everything else.
  ///   - errorMessage: A failed read or save, in the lifter's words. Shown as an error banner
  ///     under the search field at ordinary sizes, and as the first thing in the scrolling
  ///     content at accessibility sizes; while it is set, an empty list is not described as empty.
  ///     It is also spoken to VoiceOver as it appears.
  ///   - errorEvent: With `nil`, the picker speaks the message whenever it changes, and speaks one
  ///     already showing when it first appears. With a count, the host chooses what is spoken: the
  ///     picker speaks `spokenError` each time the count changes, a retry that fails with the same
  ///     words included, and says nothing when the message changes alone. A failure the host speaks
  ///     itself, as the live session does for the ones its coordinator records, is then never said
  ///     twice. `PickerFailures` keeps that routing for the live session.
  ///   - spokenError: With a count, the words to speak for it, which may be only part of what the
  ///     banner shows. Nothing is spoken for a count while this is `nil`.
  ///   - onCancel: Closes the picker without choosing. When set, the picker draws "Cancel" in the
  ///     toolbar's cancellation position, so the caller should not draw its own.
  ///   - onCreate: Starts adding a movement with the typed, trimmed name. The caller asks which body
  ///     part it trains (`MovementEditorSheet`) before saving, so there is one way to make one.
  ///     When `nil`, no add is offered.
  ///   - initialCategory: The region filter the picker opens with. It only seeds the filter, which
  ///     the lifter then changes freely; `nil` opens on "All", as the picker always has.
  public init(
    query: Binding<String>,
    entries: [CatalogEntry],
    recent: [CatalogEntry] = [],
    errorMessage: String? = nil,
    errorEvent: Int? = nil,
    spokenError: String? = nil,
    onCancel: (() -> Void)? = nil,
    onCreate: ((String) -> Void)? = nil,
    initialCategory: MuscleFilterCategory? = nil,
    onSelect: @escaping (CatalogEntry) -> Void
  ) {
    self._query = query
    self.entries = entries
    self.recent = recent
    self.errorMessage = errorMessage
    self.errorEvent = errorEvent
    self.spokenError = spokenError
    self.onCancel = onCancel
    self.onCreate = onCreate
    self._selectedCategory = State(initialValue: initialCategory)
    self.onSelect = onSelect
    self.groupedSections = Self.group(entries)
  }

  public var body: some View {
    // Once per pass: the helpers below take it, so nothing is re-derived for each of them.
    let rows = displayedRows
    let shownCount = rows.count
    VStack(spacing: 0) {
      // Search and the region rail stay put while the list scrolls beneath them.
      VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
        HardsetSearchField(
          text: $query, prompt: "Search movements", requestsFocus: searchesFirst
        )
        .padding(.horizontal, Tokens.Spacing.loose)

        filterRail

        // Pinned with the search field rather than scrolled with the list, so a failure cannot be
        // scrolled out of sight. At accessibility sizes it scrolls with the list instead
        // (`scrollsErrorBanner`); the search field and the rail stay pinned at every size.
        if !scrollsErrorBanner, let visibleErrorMessage {
          errorBanner(visibleErrorMessage)
            .padding(.horizontal, Tokens.Spacing.loose)
            .padding(.top, Tokens.Spacing.tight)
        }
      }
      .padding(.top, Tokens.Spacing.snug)
      .background(Tokens.Color.canvas)

      if !rows.isEmpty {
        movementList(rows)
      } else if isAwaitingFirstRead {
        HardsetLoadingState("Reading your movements…")
      } else if visibleErrorMessage != nil {
        failureState
      } else {
        emptyState
      }
    }
    .background(Tokens.Color.canvas)
    .pickerCancelAction(onCancel)
    // A swipe down closes the sheet without passing through Cancel, and the search used to survive
    // it, so the next "Add movement" opened on a stale filter. Cleared on every way out.
    .onDisappear { query = "" }
    // Keyed on what is shown, so a new query or a new filter, or a read that changes the rows,
    // restarts the wait and only the settled answer is spoken. A failure is part of the key, so one
    // arriving during the wait cancels the count instead of letting it be spoken over the failure.
    .task(
      id: PickerResultsKey(
        query: trimmedQuery, ids: rows.ids, hasError: visibleErrorMessage != nil)
    ) {
      await announceResults(count: shownCount)
    }
    // A failure lands beside the choices, away from where VoiceOver's focus is, so it is spoken
    // (see `speaksPickerError`), as it arrives and, if one is already showing, when the picker does.
    .speaksPickerError(banner: visibleErrorMessage, spoken: spokenError, event: errorEvent)
  }

  /// Says how many movements the search found. The rows change beneath the field, away from where
  /// VoiceOver's focus is, so nothing else tells a blind lifter the search has answered. Waits for
  /// the rows to settle, so a word typed quickly is announced once, for what it found.
  ///
  /// Says nothing while a failure is showing: the rows are then the last ones the caller managed to
  /// read, left as they were, and "No movements match" would be a statement about a catalogue the
  /// search could not read. The failure itself is announced by the picker's error announcement.
  private func announceResults(count: Int) async {
    let name = trimmedQuery
    guard !name.isEmpty, visibleErrorMessage == nil else { return }
    try? await Task.sleep(for: .milliseconds(350))
    guard !Task.isCancelled, visibleErrorMessage == nil else { return }
    let message =
      count == 0
      ? "No movements match “\(name)”."
      : "\(count) \(count == 1 ? "movement matches" : "movements match") “\(name)”."
    AccessibilityNotification.Announcement(message).post()
  }

  // MARK: - Anatomical filter rail

  /// The region chips, in one line that scrolls sideways. Twelve regions do not fit a phone's
  /// width, and the last visible chip used to end at the screen's edge as if the rail ended there.
  /// Two quiet signals now say it goes on: the rail's trailing edge fades the chips under it, and
  /// the system's scroll indicator flashes once as the picker opens. The fade is a static mask with
  /// no motion, and the content's trailing padding lets the last chip scroll clear of it.
  private var filterRail: some View {
    ScrollView(.horizontal) {
      HStack(spacing: Tokens.Spacing.snug) {
        HardsetChip("All", isSelected: selectedCategory == nil) {
          selectedCategory = nil
        }

        ForEach(MuscleFilterCategory.allCases, id: \.rawValue) { category in
          HardsetChip(
            Self.categoryTitle(for: category),
            isSelected: selectedCategory == category
          ) {
            // A second tap on the active chip clears it, so "All" is never more than one tap away.
            if selectedCategory == category {
              selectedCategory = nil
            } else {
              selectedCategory = category
            }
          }
        }
      }
      .padding(.leading, Tokens.Spacing.loose)
      .padding(.trailing, Tokens.Spacing.loose + Tokens.Spacing.section)
      // Room for the flashed indicator under the chips, so it never sits on a label.
      .padding(.bottom, Tokens.Spacing.tight)
    }
    .scrollIndicatorsFlash(onAppear: true)
    .mask {
      HStack(spacing: 0) {
        Rectangle()
        LinearGradient(
          colors: [.black, .black.opacity(0)], startPoint: .leading, endPoint: .trailing
        )
        .frame(width: Tokens.Spacing.section)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Filter by body region")
  }

  // MARK: - Movement list

  private func movementList(_ rows: DisplayedRows) -> some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
        // Above the first section, with the pinned placement's spacing around it.
        if scrollsErrorBanner, let visibleErrorMessage {
          errorBanner(visibleErrorMessage)
            .padding(.horizontal, Tokens.Spacing.loose)
            .padding(.vertical, Tokens.Spacing.tight)
        }

        if !rows.recent.isEmpty {
          Section {
            rowStack(rows.recent)
          } header: {
            sectionHeader("Recent", count: rows.recent.count)
          }
        }

        ForEach(rows.sections) { section in
          Section {
            rowStack(section.entries)
          } header: {
            sectionHeader(Self.displayName(section.key), count: section.entries.count)
          }
        }

        // After the matches, not above them: a partial match ("bench") is usually the movement
        // the lifter meant, and the first row should not be the one that makes a duplicate.
        if let createAction {
          VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
            SectionLabel("Not on the list")
            createButton(createAction)
          }
          .padding(.horizontal, Tokens.Spacing.loose)
          .padding(.bottom, Tokens.Spacing.section)
        }
      }
      .padding(.top, Tokens.Spacing.tight)
    }
    .scrollDismissesKeyboard(.interactively)
  }

  private func rowStack(_ rowEntries: [CatalogEntry]) -> some View {
    VStack(spacing: Tokens.Spacing.snug) {
      ForEach(rowEntries) { entry in
        row(entry)
      }
    }
    .padding(.horizontal, Tokens.Spacing.loose)
    .padding(.bottom, Tokens.Spacing.section)
  }

  private func sectionHeader(_ title: String, count: Int) -> some View {
    SectionLabel(title, count: count)
      .padding(.horizontal, Tokens.Spacing.loose)
      .padding(.vertical, Tokens.Spacing.snug)
      // Opaque, because the header is pinned and rows scroll underneath it.
      .background(Tokens.Color.canvas)
  }

  // MARK: - Exercise row

  private func row(_ entry: CatalogEntry) -> some View {
    Button {
      onSelect(entry)
    } label: {
      Group {
        if stacksTags || !hasTags(entry) {
          rowText(entry, tagsBelow: stacksTags)
        } else {
          // The equipment sits beside the name while both fit on their lines, and moves under the
          // name when they do not, so a long name such as "Decline Dumbbell Bench Press" keeps
          // the row's width instead of wrapping beside a pill.
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Tokens.Spacing.regular) {
              rowText(entry, tagsBelow: false)
              VStack(alignment: .trailing, spacing: Tokens.Spacing.tight) {
                tags(for: entry)
              }
            }
            rowText(entry, tagsBelow: true)
          }
        }
      }
      .padding(.horizontal, Tokens.Spacing.regular)
      .padding(.vertical, Tokens.Spacing.snug)
      // Inside the label, so the 56 pt frame and the tappable shape are the same rectangle.
      .frame(maxWidth: .infinity, minHeight: Tokens.loggerTapTarget, alignment: .leading)
      .contentShape(RoundedRectangle(cornerRadius: Tokens.Radius.control))
    }
    .buttonStyle(SelectionCardButtonStyle(isSelected: false))
    .accessibilityElement(children: .combine)
    .accessibilityLabel(rowSpokenLabel(for: entry))
    .accessibilityHint("Adds it to this workout")
  }

  /// The name, what else it trains and, when `tagsBelow`, the tags on a line under them.
  private func rowText(_ entry: CatalogEntry, tagsBelow: Bool) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
      Text(entry.name)
        .font(Tokens.Text.headline)
        .foregroundStyle(Tokens.Color.chalk)

      if let alsoTrains = supportingText(for: entry) {
        Text(alsoTrains)
          .font(Tokens.Text.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
      }

      // At accessibility text sizes, and wherever a name and its tags cannot share a line, the
      // tags move under the name instead of squeezing it into a column one word wide.
      if tagsBelow, hasTags(entry) {
        HStack(spacing: Tokens.Spacing.tight) {
          tags(for: entry)
        }
        .padding(.top, Tokens.Spacing.tight)
      }
    }
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func tags(for entry: CatalogEntry) -> some View {
    if let modality = entry.modality {
      HardsetTag(modality.label)
    }
    if !entry.isCurated {
      HardsetTag("Custom", systemImage: "person.crop.circle")
        .accessibilityLabel("Your own movement")
    }
  }

  private func hasTags(_ entry: CatalogEntry) -> Bool {
    entry.modality != nil || !entry.isCurated
  }

  private var stacksTags: Bool { dynamicTypeSize.isAccessibilitySize }

  /// The public spoken label plus the credit line, so VoiceOver hears what the row shows.
  private func rowSpokenLabel(for entry: CatalogEntry) -> String {
    [Self.spokenLabel(for: entry), supportingText(for: entry)]
      .compactMap { $0 }
      .joined(separator: ", ")
  }

  // MARK: - Empty state

  private var emptyState: some View {
    ScrollView {
      VStack(spacing: Tokens.Spacing.regular) {
        if isHiddenByFilter {
          // The movement may well exist under another region, so looking there is the first
          // offer, and adding one of the lifter's own is the second.
          HardsetEmptyState(
            title: "No movement found",
            detail: emptyStateDetail,
            systemImage: "magnifyingglass",
            actionTitle: "Show all regions",
            actionSystemImage: "line.3.horizontal.decrease",
            action: { selectedCategory = nil }
          )

          if let createAction {
            createButton(createAction, fullWidth: false)
              .padding(.horizontal, Tokens.Spacing.section)
          }
        } else {
          HardsetEmptyState(
            title: "No movement found",
            detail: emptyStateDetail,
            systemImage: "magnifyingglass",
            actionTitle: createAction == nil ? nil : createTitle,
            action: createAction
          )
        }
      }
      .frame(maxWidth: .infinity)
      .padding(.top, Tokens.Spacing.section)
    }
    .scrollDismissesKeyboard(.interactively)
  }

  /// What sits under the error banner when there are no rows to show.
  ///
  /// Claims nothing about the catalogue: after a failed read, "nothing matches" or "the catalogue
  /// is empty" would be a statement about the lifter's data that the app could not check. The add
  /// action stays, because a failed save is retried from here.
  private var failureState: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        if scrollsErrorBanner, let visibleErrorMessage {
          errorBanner(visibleErrorMessage)
        }

        if let createAction {
          createButton(createAction)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Tokens.Spacing.loose)
      .padding(.top, Tokens.Spacing.section)
    }
    .scrollDismissesKeyboard(.interactively)
  }

  /// "Add “…” as a custom movement", drawn like "Add a machine": a plainly styled action rather
  /// than a row pretending to be a movement.
  private func createButton(_ action: @escaping () -> Void, fullWidth: Bool = true) -> some View {
    Button(action: action) {
      Label {
        Text(createTitle)
      } icon: {
        Image(systemName: "plus")
          .foregroundStyle(Tokens.Color.plateBlue)
      }
    }
    .buttonStyle(HardsetButtonStyle(.secondary, size: .logger, fullWidth: fullWidth))
  }

  private var createTitle: String {
    "Add “\(trimmedQuery)” as a custom movement"
  }

  /// The create action, or `nil` when there is nothing honest to offer.
  ///
  /// Offered only when the caller supplied `onCreate`. The live session once passed none, and the
  /// empty state used to show "Add as movement" anyway: a button that did nothing when tapped.
  /// Withheld when a movement already has exactly this name, ignoring case and accents, because a
  /// duplicate would split its history in two; a partial match ("bench" for "Barbell Bench
  /// Press") still offers it, below the matches. When the region filter is what emptied the list,
  /// it comes second, after "Show all regions", because the movement may exist under another
  /// region.
  private var createAction: (() -> Void)? {
    guard let onCreate else { return nil }
    let name = trimmedQuery
    guard !name.isEmpty, !hasExactMatch(for: name) else { return nil }
    return { onCreate(name) }
  }

  private func hasExactMatch(for name: String) -> Bool {
    (entries + recent).contains {
      $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
        .compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
  }

  /// True when the caller found movements and only the region filter is hiding them.
  private var isHiddenByFilter: Bool {
    selectedCategory != nil && !entries.isEmpty
  }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var visibleErrorMessage: String? {
    guard let errorMessage else { return nil }
    let trimmed = errorMessage.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  /// True at accessibility text sizes, where the error banner is the first thing in the scrolling
  /// content (the movement list, or the failure state when there are no rows) rather than pinned
  /// under the rail: pinned, a banner at those sizes under the search field and the rail could
  /// leave no movement in view. The banner is never height-capped.
  private var scrollsErrorBanner: Bool { dynamicTypeSize.isAccessibilitySize }

  /// The error banner, drawn pinned or scrolled by this one helper, so the two placements cannot
  /// drift apart.
  private func errorBanner(_ message: String) -> some View {
    HardsetBanner(.error, message: message)
      .hardsetArrival()
  }

  /// True before the caller's first read has come back.
  ///
  /// The curated catalogue is seeded before a workout can be started, so an unfiltered,
  /// error-free and completely empty list is not a fact about the catalogue: it is a read still in
  /// flight. That frame used to say "The movement catalogue is empty." DESIGN.md: never an empty
  /// state before a read has succeeded.
  private var isAwaitingFirstRead: Bool {
    entries.isEmpty && recent.isEmpty && trimmedQuery.isEmpty && visibleErrorMessage == nil
  }

  /// With no recent movements to tap, the answer is typed, so the field takes focus once the first
  /// read is back: a newcomer facing some sixty movements by muscle no longer taps the field
  /// before searching. With recents the picker stays browse-first and the keyboard stays down.
  private var searchesFirst: Bool {
    !isAwaitingFirstRead && trimmedQuery.isEmpty && recent.isEmpty
  }

  private var emptyStateDetail: String {
    let name = trimmedQuery
    if let selectedCategory, !entries.isEmpty {
      let region = Self.categoryTitle(for: selectedCategory)
      if name.isEmpty {
        return "No movements are filed under \(region)."
      }
      return "Nothing under \(region) matches “\(name)”. Other regions have matches."
    }
    if !name.isEmpty {
      return "Nothing in the catalogue matches “\(name)”."
    }
    // Reached only through an edge such as recent movements with no catalogue rows; the empty
    // first frame is `isAwaitingFirstRead`, and a failed read is `failureState`.
    return "No movements to show."
  }

  // MARK: - Data grouping & filtering

  private struct MuscleSection: Identifiable {
    let key: MuscleKey
    let entries: [CatalogEntry]
    var id: String { key.storedValue }
  }

  /// What the list draws for the current region filter: the recent movements, if any, and the
  /// muscle sections. Cheap by design, since it runs with every `body`: it only filters groups that
  /// `group` already built and sorted when the results arrived.
  private struct DisplayedRows {
    let recent: [CatalogEntry]
    let sections: [MuscleSection]

    /// Movements the filter lets through, not counting the recent list's repeats of them.
    var count: Int { sections.reduce(0) { $0 + $1.entries.count } }

    /// The movements shown, in section order. Only compared, to tell when the shown set changed.
    var ids: [ExerciseID] { sections.flatMap { $0.entries.map(\.id) } }

    /// True when there is nothing to list: no recent movement and no match the filter lets through.
    var isEmpty: Bool { recent.isEmpty && sections.isEmpty }
  }

  private var displayedRows: DisplayedRows {
    DisplayedRows(recent: displayedRecent, sections: displayedSections)
  }

  /// The muscle sections the region filter lets through. A section is one primary muscle, and the
  /// filter is a test on the primary muscle, so it keeps or drops whole sections.
  private var displayedSections: [MuscleSection] {
    guard let selectedCategory else { return groupedSections }
    return groupedSections.filter { selectedCategory.matches($0.key) }
  }

  /// The recent movements to list first: only while nothing is typed, because once there is a
  /// query the matches are the answer; narrowed by the region filter like every other row; in the
  /// caller's newest-first order, without repeats.
  ///
  /// They also stay in their muscle section below, so the catalogue reads the same with or
  /// without a history.
  private var displayedRecent: [CatalogEntry] {
    guard trimmedQuery.isEmpty else { return [] }
    var seen = Set<ExerciseID>()
    return recent.filter { entry in
      guard seen.insert(entry.id).inserted else { return false }
      guard let selectedCategory else { return true }
      return selectedCategory.matches(entry.primaryMuscle)
    }
  }

  /// Groups results by primary muscle, each group by name, the groups in anatomical order and an
  /// unattributed or unrecognised muscle after them. Run when the picker is made with new results,
  /// never from `body`: this is the sorting that used to run several times per pass.
  private static func group(_ entries: [CatalogEntry]) -> [MuscleSection] {
    let grouped = Dictionary(grouping: entries, by: \.primaryMuscle)
    let index = Dictionary(uniqueKeysWithValues: Muscle.allCases.enumerated().map { ($1, $0) })
    return grouped
      .map { MuscleSection(key: $0.key, entries: $0.value.sorted { $0.name < $1.name }) }
      .sorted { lhs, rhs in
        let l = lhs.key.muscle.map { index[$0] ?? Int.max } ?? Int.max
        let r = rhs.key.muscle.map { index[$0] ?? Int.max } ?? Int.max
        if l != r { return l < r }
        return lhs.key.storedValue < rhs.key.storedValue
      }
  }

  private func supportingText(for entry: CatalogEntry) -> String? {
    let others = entry.creditedMuscles.filter { $0.key != entry.primaryMuscle }
    guard !others.isEmpty else { return nil }
    return "also " + others.map { Self.displayName($0.key) }.joined(separator: ", ")
  }

  // MARK: - Display Names & Localisation Seams

  public static func categoryTitle(for category: MuscleFilterCategory) -> String {
    switch category {
    case .chest: "Chest"
    case .shoulders: "Shoulders"
    case .back: "Back"
    case .arms: "Arms"
    case .core: "Core"
    case .quads: "Quads"
    case .hamstrings: "Hamstrings"
    case .glutes: "Glutes"
    case .hips: "Hips"
    case .calves: "Calves"
    case .neck: "Neck"
    }
  }

  public static func displayName(_ key: MuscleKey) -> String {
    if let muscle = key.muscle { return Self.copy[muscle] ?? muscle.rawValue }
    return key.isReservedSentinel ? "Not attributed" : "Not recognised"
  }

  private static let copy: [Muscle: String] = [
    .chest: "Chest", .frontDelts: "Front delts", .sideDelts: "Side delts",
    .rearDelts: "Rear delts", .rotatorCuff: "Rotator cuff", .lats: "Lats",
    .upperBack: "Upper back", .traps: "Traps", .lowerBack: "Lower back",
    .biceps: "Biceps", .triceps: "Triceps", .forearms: "Forearms",
    .abs: "Abs", .obliques: "Obliques", .neck: "Neck",
    .quadriceps: "Quads", .hamstrings: "Hamstrings", .glutes: "Glutes",
    .adductors: "Adductors", .hipAbductors: "Hip abductors",
    .gastrocnemius: "Gastrocnemius", .soleus: "Soleus",
  ]

  public static func spokenLabel(for entry: CatalogEntry) -> String {
    var parts = [entry.name, displayName(entry.primaryMuscle)]
    if let modality = entry.modality { parts.append(modality.label) }
    if !entry.isCurated { parts.append("your own movement") }
    return parts.joined(separator: ", ")
  }
}

#if DEBUG
  /// Hand-built movements for the previews, because the shipped catalogue has no custom or
  /// unattributed rows.
  private enum ExercisePickerSamples {
    static let curated = ExerciseCatalog.v1.compactMap(\.catalogEntry)

    static var chestOnly: [CatalogEntry] {
      curated.filter { MuscleFilterCategory.chest.matches($0.primaryMuscle) }
    }

    static var withCustom: [CatalogEntry] {
      Array(chestOnly.prefix(3)) + [
        custom("Cable Fly Variation", modality: .cable, primary: .chest),
        custom("Zercher Carry", modality: nil, primary: .forearms),
      ]
    }

    static var withUnknownMuscles: [CatalogEntry] {
      Array(chestOnly.prefix(2)) + [
        CatalogEntry(
          id: ExerciseID(), name: "Sled Drag", slug: nil, isCurated: false, modality: nil,
          primaryMuscle: MuscleKey(stored: MuscleKey.notAttributedRawValue), contributions: []
        ),
        CatalogEntry(
          id: ExerciseID(), name: "Neck Harness Raise", slug: nil, isCurated: false, modality: nil,
          primaryMuscle: MuscleKey(stored: "muscle-from-a-newer-version"), contributions: []
        ),
      ]
    }

    private static func custom(
      _ name: String, modality: ExerciseModality?, primary: Muscle
    ) -> CatalogEntry {
      CatalogEntry(
        id: ExerciseID(), name: name, slug: nil, isCurated: false, modality: modality,
        primaryMuscle: MuscleKey(primary),
        contributions: [
          MuscleContribution(primary, role: .direct, certainty: .low, source: .user)
        ]
      )
    }
  }

  private struct ExercisePickerHarness: View {
    private let allowsCreate: Bool
    private let hasHistory: Bool
    private let readFails: Bool
    private let category: MuscleFilterCategory?
    private let catalogueOverride: [CatalogEntry]?
    @State private var query: String

    /// `category` seeds the private region filter through `initialCategory`. `catalogueOverride`
    /// replaces the shipped catalogue: an empty list is the first frame before a read has come
    /// back, and a hand-built list shows rows the shipped catalogue never contains.
    init(
      query: String = "", allowsCreate: Bool = true, hasHistory: Bool = false,
      readFails: Bool = false, category: MuscleFilterCategory? = nil,
      catalogueOverride: [CatalogEntry]? = nil
    ) {
      self.allowsCreate = allowsCreate
      self.hasHistory = hasHistory
      self.readFails = readFails
      self.category = category
      self.catalogueOverride = catalogueOverride
      self._query = State(initialValue: query)
    }

    private var catalogue: [CatalogEntry] {
      if readFails { return [] }
      return catalogueOverride ?? ExerciseCatalog.v1.compactMap(\.catalogEntry)
    }

    private var entries: [CatalogEntry] {
      catalogue.filter {
        query.isEmpty
          || $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
      }
    }

    var body: some View {
      NavigationStack {
        ExercisePickerView(
          query: $query,
          entries: entries,
          recent: hasHistory ? Array(catalogue.prefix(3)) : [],
          errorMessage: readFails
            ? "Your movements could not be read. Close this and try again." : nil,
          onCancel: {},
          onCreate: allowsCreate ? { (_: String) in } : nil,
          initialCategory: category
        ) { _ in }
        .hardsetNavigationTitle("Add movement")
      }
    }
  }

  #Preview("Exercise picker") {
    ExercisePickerHarness()
  }

  #Preview("Exercise picker, recent first") {
    ExercisePickerHarness(hasHistory: true)
  }

  #Preview("Exercise picker, partial match, can create") {
    // Matches are listed first; "Add “bench” as a custom movement" follows them.
    ExercisePickerHarness(query: "bench")
  }

  #Preview("Exercise picker, no match, can create") {
    ExercisePickerHarness(query: "Zercher carry")
  }

  #Preview("Exercise picker, no match, cannot create") {
    // A caller with no `onCreate`: the empty state offers no button.
    ExercisePickerHarness(query: "Zercher carry", allowsCreate: false)
  }

  #Preview("Exercise picker, read failed") {
    // The banner says what happened; nothing claims the catalogue is empty.
    ExercisePickerHarness(readFails: true)
  }

  #Preview("Exercise picker, region filter active") {
    // Seeded through `initialCategory`: the Chest chip is selected and only chest movements list.
    ExercisePickerHarness(category: .chest)
  }

  #Preview("Exercise picker, hidden by the filter") {
    // Only chest movements exist, so the Calves filter hides all of them: the first offer is
    // "Show all regions", the second is adding one of the lifter's own.
    ExercisePickerHarness(
      query: "press", category: .calves, catalogueOverride: ExercisePickerSamples.chestOnly
    )
  }

  #Preview("Exercise picker, loading") {
    // An empty first frame before any read has come back: a quiet line, not an empty catalogue.
    ExercisePickerHarness(catalogueOverride: [])
  }

  #Preview("Exercise picker, custom entry tags") {
    ExercisePickerHarness(catalogueOverride: ExercisePickerSamples.withCustom)
  }

  #Preview("Exercise picker, not attributed and not recognised") {
    // Both sort last, under their own honest names, and neither is folded into a region.
    ExercisePickerHarness(catalogueOverride: ExercisePickerSamples.withUnknownMuscles)
  }

  #Preview("Exercise picker, accessibility size, stacked tags") {
    ExercisePickerHarness(catalogueOverride: ExercisePickerSamples.withCustom)
      .dynamicTypeSize(.accessibility3)
  }
#endif

/// What the picker's results announcement waits on: the search, the movements it found, and whether a
/// failure is showing, which withdraws the announcement.
private struct PickerResultsKey: Hashable {
  let query: String
  let ids: [ExerciseID]
  let hasError: Bool
}

extension View {
  /// Speaks a picker's failure to VoiceOver. Shared by the exercise, machine and gym pickers, so the
  /// three cannot drift apart. See `PickerErrorSpeech` for what is spoken and when.
  func speaksPickerError(banner: String?, spoken: String?, event: Int?) -> some View {
    modifier(PickerErrorSpeech(banner: banner, spoken: spoken, event: event))
  }
}

/// Says a picker's failure aloud, because its banner lands beside the choices and not where
/// VoiceOver's focus is, and a tap that fails is otherwise silent.
///
/// Two modes, chosen by the host:
/// - **Automatic** (`event == nil`): the banner's words are spoken when they change, and spoken once
///   when the picker first appears with a banner already showing. A screen that raises a failure
///   before the picker is up, as Settings does for the gym list, is heard when the picker opens.
/// - **Hosted** (`event` is a count): only `spoken` is said, and only when the count changes, so a
///   retry that fails with the same words is said again and a banner that changes alone is not. The
///   live session says this for the picker, because it speaks the failures its coordinator records
///   itself and the picker must not say them a second time. A hosted picker says a failure already
///   waiting for it when it first appears too, and the live session never has one: it clears the
///   sheet's failures when the sheet closes.
struct PickerErrorSpeech: ViewModifier {
  let banner: String?
  let spoken: String?
  let event: Int?

  /// Set by any change after the picker appeared, so the wait below never speaks what a change has
  /// already spoken, or taken away, in the meantime.
  @State private var hasChangedSinceAppearing = false

  /// How long a failure already showing waits before it is spoken, so it follows the system's own
  /// announcement of the screen that has just opened and is not lost under it.
  private static let settle = Duration.milliseconds(500)

  private struct Signal: Equatable {
    let words: String?
    let event: Int?
  }

  /// What would be said for what is on screen now, if anything.
  private var words: String? {
    let chosen = event == nil ? banner : spoken
    guard let chosen, !chosen.isEmpty else { return nil }
    return chosen
  }

  func body(content: Content) -> some View {
    content
      .task { await speakWhatIsAlreadyShowing() }
      .onChange(of: Signal(words: words, event: event)) { old, new in
        hasChangedSinceAppearing = true
        guard let words = new.words else { return }
        // Hosted, the host decides which failures are said, so the words changing alone is not one.
        if new.event != nil, old.event == new.event { return }
        AccessibilityNotification.Announcement(words).post()
      }
  }

  private func speakWhatIsAlreadyShowing() async {
    guard let words else { return }
    do { try await Task.sleep(for: Self.settle) } catch { return }
    guard !hasChangedSinceAppearing else { return }
    AccessibilityNotification.Announcement(words).post()
  }
}
