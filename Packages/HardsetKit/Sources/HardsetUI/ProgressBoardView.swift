import Charts
import HardsetCore
import SwiftUI

/// Every movement the lifter has trained, grouped by body part, each with a trend.
///
/// A row is one movement on one machine, as it is one series everywhere else, and says what it
/// measures: "Estimated max +8% in 6 weeks", never a bare number. Where that figure is an estimate
/// its certainty sits beside it, and a movement with no session five to seven weeks before its
/// latest says it has no 6-week comparison and how much history it does have, rather than borrowing
/// another window. At the top, the three best-supported estimated-max gains, in an order the strip
/// states. A movement that has not set a record in its last three sessions says "No record in 3
/// sessions" in the warning colour, with no advice attached: it is a fact about the sessions, not a
/// verdict on the lifter and not a prescription.
///
/// Imported history is never merged into what the lifter logged here, so a lift can have two rows.
/// Each imported row says it is not combined with the sets logged in Hardset, a movement with both
/// halves says so on both rows, and the board says once, above its rows, why a lift can appear
/// twice. No two names are guessed to be one movement.
///
/// A change that has one carries a quiet "Worked from" control beside its certainty phrase, as its own
/// control beneath the row's button, that opens the sets the change was worked from: the latest
/// session, the baseline five to seven weeks before it, and everything left out. The change is a
/// ratio of two estimates, so it is never a number to take on trust.
///
/// The words come from `ProgressCopy` and the grouping from `ProgressBoard`, both tested without a
/// view; this draws them. The sparkline is decoration for the eye and is hidden from VoiceOver,
/// which reads the sentence instead.
///
/// The board tells a story in three steps. First the lead: the top of "Most improved" as the
/// screen's one card, its change as the headline figure (an estimate, so `readout` at most, with its
/// certainty and its working beside it) over one chart of its recent sessions. Then the rest of the
/// strip as rows. Then every movement, grouped by body part, each section ordered by what changed:
/// the largest six-week gain first, declines after, and movements with no comparison last.
///
/// Nothing but a caveat is coloured. A row is type on the canvas under a hairline: the movement in
/// full, its machine and what it measures on the left, a small trend and the change on the right,
/// and the certainty as a phrase beneath. The lead card's chart and the sparklines are `chalk` and
/// `chalkDim`, because this screen has no primary action to own an accent, and a warning glyph is
/// the only hue on it.
///
/// When given a `title`, the view draws its own `ScreenHeader` first in its scroll content, because
/// the tab that hosts it hides the stock navigation bar.
public struct ProgressBoardView: View {
  private let board: ProgressBoard
  private let title: String?
  private let subtitle: String?
  private let onSelect: (ProgressBoard.Row) -> Void
  private let onShowSettings: (() -> Void)?
  /// Opens the Library, where a movement with no body part is given one. Nil on a host without it,
  /// and then the "Needs a body part" section says the remedy without a link.
  private let onShowLibrary: (() -> Void)?
  private let onShowChangeWorking: ((ProgressBoard.Row) -> Void)?
  private let workingFailure: WorkingFailure?
  /// Read once from the board, not per row: how an imported row and the logged row beside it relate.
  private let sourceNotes: [ProgressionKey: String]

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// Why a row's working could not be opened, and for which row, so the line is drawn under the control
  /// that was tapped and not somewhere off screen.
  public struct WorkingFailure: Equatable, Sendable {
    public let key: ProgressionKey
    public let message: String

    public init(key: ProgressionKey, message: String) {
      self.key = key
      self.message = message
    }
  }

  /// - Parameters:
  ///   - onSelect: Opens a movement's progress screen.
  ///   - onShowSettings: Draws the Settings button in the header, as the other tabs do.
  ///   - onShowChangeWorking: Opens the working behind a row's six-week change. With it, every row
  ///     that has a change draws a "Worked from" control; without it, none does.
  ///   - workingFailure: Says why the last request for a working failed, under that row's control.
  public init(
    board: ProgressBoard,
    title: String? = nil,
    subtitle: String? = nil,
    onShowSettings: (() -> Void)? = nil,
    onShowLibrary: (() -> Void)? = nil,
    onShowChangeWorking: ((ProgressBoard.Row) -> Void)? = nil,
    workingFailure: WorkingFailure? = nil,
    onSelect: @escaping (ProgressBoard.Row) -> Void
  ) {
    self.board = board
    self.sourceNotes = board.sourceNotes
    self.title = title
    self.subtitle = subtitle
    self.onShowSettings = onShowSettings
    self.onShowLibrary = onShowLibrary
    self.onShowChangeWorking = onShowChangeWorking
    self.workingFailure = workingFailure
    self.onSelect = onSelect
  }

  public var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
        if let title {
          header(title)
        }
        if board.sections.isEmpty {
          HardsetEmptyState(
            title: "No progress to show yet",
            detail: "Log a workout and your progress shows up here.",
            systemImage: "chart.line.uptrend.xyaxis",
            style: .quiet
          )
          .padding(.top, Tokens.Spacing.section)
        } else {
          // The results lead. The notes that say how to read them, the comparison window and the
          // star, and why a lift can appear twice, follow the rows as one short block, so the first
          // thing on the screen is a movement and its change, not two paragraphs about them. Every
          // row still says its own window ("in 6 weeks") and its own imported caveat.
          if let lead = leadStory {
            leadSection(lead)
              .padding(.horizontal, Tokens.Spacing.loose)
              .padding(.top, Tokens.Spacing.snug)
          }
          if leadStory?.metric != .addedLoad, !board.mostImprovedAddedLoad.isEmpty {
            mostImprovedStrip(board.mostImprovedAddedLoad, metric: .addedLoad)
          }
          Text("All movements")
            .hardsetText(.title)
            .foregroundStyle(Tokens.Color.chalk)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Spacing.loose)
            .padding(.top, leadStory == nil ? Tokens.Spacing.snug : Tokens.Spacing.block)
          ForEach(board.sections) { section in
            Section {
              ForEach(Self.rankedByChange(section.rows)) { entry in
                rowView(entry, showsSparkline: true)
                  .padding(.horizontal, Tokens.Spacing.loose)
              }
            } header: {
              sectionHeader(section)
                .padding(.horizontal, Tokens.Spacing.loose)
                .padding(.top, Tokens.Spacing.section)
                .padding(.bottom, Tokens.Spacing.snug)
                // Opaque, because the header is pinned and rows scroll underneath it.
                .background(Tokens.Color.canvas)
            }
          }
          readingNotes
        }
      }
      .padding(.top, title == nil ? Tokens.Spacing.snug : 0)
      .padding(.bottom, Tokens.Spacing.block)
    }
    .background(Tokens.Color.canvas)
    // The failure is drawn under the row whose control was tapped, away from where VoiceOver's focus
    // is, and nothing else says a tap did nothing, so it is spoken as it arrives. The host clears
    // it when a request starts and sets it after the read, so a retry that fails with the same
    // words still passes through "none" and is spoken again; a failure on another row differs in
    // its key and is spoken too.
    .onChange(of: workingFailure) { _, failure in
      guard let message = failure?.message, !message.isEmpty else { return }
      AccessibilityNotification.Announcement(message).post()
    }
  }

  /// The movement the screen leads with and the strip it heads: the first of "Most improved", the
  /// board's own order, or of the added-load strip when no estimated max has a gain to lead with.
  private var leadStory: (row: ProgressBoard.Row, rest: [ProgressBoard.Row], metric: TrendMetric)? {
    if let first = board.mostImproved.first {
      return (first, Array(board.mostImproved.dropFirst()), .estimatedMax)
    }
    if let first = board.mostImprovedAddedLoad.first {
      return (first, Array(board.mostImprovedAddedLoad.dropFirst()), .addedLoad)
    }
    return nil
  }

  /// A section's rows by what changed: the largest six-week change first, then smaller and falling
  /// ones, then the rows with no comparison in the board's own order. Presentation only: the rows,
  /// their figures and their grouping are the board's.
  static func rankedByChange(_ rows: [ProgressBoard.Row]) -> [ProgressBoard.Row] {
    let indexed = Array(rows.enumerated())
    return indexed.sorted { lhs, rhs in
      switch (lhs.element.trend.sixWeekChange, rhs.element.trend.sixWeekChange) {
      case let (left?, right?) where left != right: return left > right
      case (.some, nil): return true
      case (nil, .some): return false
      default: return lhs.offset < rhs.offset
      }
    }
    .map(\.element)
  }

  private func header(_ title: String) -> some View {
    ScreenHeader(title, subtitle: subtitle) {
      if let onShowSettings {
        HeaderIconButton(
          systemImage: "gearshape", accessibilityLabel: "Settings", style: .bare,
          action: onShowSettings)
      }
    }
  }

  /// How to read the board, once, after its rows: the two marks a row can carry, and, when any row
  /// is imported, why a lift can appear twice. Under a hairline so it reads as a footnote to the rows.
  private var readingNotes: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
      Rectangle()
        .fill(Tokens.Color.hairline)
        .frame(height: Tokens.Stroke.hairline)
        .accessibilityHidden(true)
      Text(ProgressCopy.comparisonAndRecordKey)
        .font(Tokens.Text.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
      if board.hasImportedHistory {
        Text(ProgressCopy.importedBoardNote)
          .font(Tokens.Text.caption)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, Tokens.Spacing.loose)
    .padding(.top, Tokens.Spacing.section)
  }

  // MARK: - Lead and most improved

  /// The lead card, then the rest of its strip as rows, then how the strip is ordered.
  private func leadSection(
    _ lead: (row: ProgressBoard.Row, rest: [ProgressBoard.Row], metric: TrendMetric)
  ) -> some View {
    let heading = ProgressCopy.mostImprovedHeading(
      ([lead.row] + lead.rest).map(\.trend), metric: lead.metric)
    return VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      leadCard(lead.row, heading: heading)
      if !lead.rest.isEmpty {
        // Each row carries its own hairline, so they sit flush: spacing would put a gap between a
        // row's text and the rule that belongs to the next.
        VStack(alignment: .leading, spacing: 0) {
          ForEach(lead.rest) { entry in
            rowView(entry, showsSparkline: true)
          }
        }
        .padding(.top, Tokens.Spacing.tight)
      }
      // The order is not by percentage alone, so the strip says what it is, under the rows it
      // orders rather than between the heading and the first gain.
      Text(ProgressCopy.mostImprovedOrdering)
        .hardsetText(.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// The screen's one card: the strip's heading, the movement in full and its machine, the change as
  /// the headline figure with the metric it measures, one chart of the sessions behind it, then its
  /// caveats, its certainty and its working. The movement, the figure and the chart are one button
  /// that opens the movement's history; the certainty and the working are their own controls under
  /// it, as on every row.
  private func leadCard(_ row: ProgressBoard.Row, heading: String) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
      Text(heading)
        .hardsetText(.sectionHeader)
        .foregroundStyle(Tokens.Color.chalkDim)
        .accessibilityAddTraits(.isHeader)

      Button {
        onSelect(row)
      } label: {
        VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
          HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.snug) {
            VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
              Text(row.exerciseName)
                .hardsetText(.title)
                .foregroundStyle(Tokens.Color.chalk)
                .fixedSize(horizontal: false, vertical: true)
              if let machine = row.machineName {
                Text(machine)
                  .hardsetText(.provenance)
                  .foregroundStyle(Tokens.Color.chalkDim)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
              .font(Tokens.Text.caption.weight(.semibold))
              .foregroundStyle(Tokens.Color.chalkDim)
          }

          if let short = ProgressCopy.shortChangeText(for: row.trend) {
            VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
              Text(ProgressCopy.metricName(row.trend.metric, measured: row.trend.isMeasured))
                .hardsetText(.provenance)
                .foregroundStyle(Tokens.Color.chalkDim)
              // The headline figure: a ratio of two estimates, so `readout`, the largest an
              // estimate may be, and never a monument.
              Text(
                Self.sentence(
                  short, figure: row.trend.sixWeekChange.map(ProgressCopy.signedPercent),
                  figureFont: Tokens.Text.readout)
              )
              .fixedSize(horizontal: false, vertical: true)
            }
          }

          if row.trend.sparkline.count > 1 {
            VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
              TrendChart(values: row.trend.sparkline)
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 96 : 120)
              Text(Self.chartCaption(count: row.trend.sparkline.count))
                .hardsetText(.caption)
                .foregroundStyle(Tokens.Color.chalkDim)
            }
          }

          rowNotes(row)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(InlineControlStyle(alignment: .leading, fullWidth: true))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(ProgressCopy.spokenRow(row, sourceNote: sourceNotes[row.id]))
      .accessibilityHint("Opens its history")

      footer(for: row)
    }
    .padding(Tokens.Spacing.loose)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hardsetCard()
  }

  /// "Last 6 sessions, oldest to newest": what the chart's points are, since it has no axes.
  static func chartCaption(count: Int) -> String {
    count == 1 ? "Latest session" : "Last \(count) sessions, oldest to newest"
  }

  /// A strip with no card of its own: the added-load gains, when the lead is an estimated max.
  private func mostImprovedStrip(_ rows: [ProgressBoard.Row], metric: TrendMetric) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
      SectionLabel(ProgressCopy.mostImprovedHeading(rows.map(\.trend), metric: metric))
      VStack(alignment: .leading, spacing: 0) {
        ForEach(rows) { entry in
          rowView(entry, showsSparkline: true)
        }
      }
      Text(ProgressCopy.mostImprovedOrdering)
        .hardsetText(.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, Tokens.Spacing.loose)
    .padding(.top, Tokens.Spacing.block)
  }

  // MARK: - Sections

  @ViewBuilder private func sectionHeader(_ section: ProgressBoard.Section) -> some View {
    if let category = section.category {
      SectionLabel(ExercisePickerView.categoryTitle(for: category), count: section.rows.count)
    } else {
      // Movements with no body part: said as a gap to close, in the library's own words. The
      // warning glyph is the mark; the words are `chalk`, as the stale-workout notice's are.
      VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.snug) {
          Image(systemName: "exclamationmark.triangle")
            .foregroundStyle(Tokens.Color.warning)
            .accessibilityHidden(true)
          Text("Needs a body part")
            .foregroundStyle(Tokens.Color.chalk)
          Text(section.rows.count, format: .number)
            .monospacedDigit()
            .foregroundStyle(Tokens.Color.chalkDim)
          Spacer(minLength: 0)
        }
        .font(Tokens.Text.sectionHeader)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)

        if let onShowLibrary {
          // The sentence above the rows tells a lifter where the gap is fixed; this is the link to
          // it. The Library was an unlabelled icon on another tab, which is not a place a note can
          // send someone to.
          Button(action: onShowLibrary) {
            Label("Set it in Library", systemImage: "books.vertical")
              .font(Tokens.Text.provenance)
              .foregroundStyle(Tokens.Color.chalkDim)
          }
          .buttonStyle(InlineControlStyle(alignment: .leading))
          .accessibilityHint("Opens every movement, where a body part can be chosen")
        }
      }
    }
  }

  // MARK: - Rows

  /// A row is the movement's button, then its certainty, under a hairline. The button opens the
  /// history; the certainty is its own control beneath it rather than inside it, so a tap on it
  /// explains the estimate and a tap anywhere else opens the history. Both read separately to
  /// VoiceOver.
  private func rowView(_ row: ProgressBoard.Row, showsSparkline: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Rectangle()
        .fill(Tokens.Color.hairline)
        .frame(height: Tokens.Stroke.hairline)
        .accessibilityHidden(true)
      Button {
        onSelect(row)
      } label: {
        rowContent(row, showsSparkline: showsSparkline)
      }
      .buttonStyle(
        InlineControlStyle(
          minHeight: Tokens.loggerTapTarget, alignment: .leading, fullWidth: true)
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(ProgressCopy.spokenRow(row, sourceNote: sourceNotes[row.id]))
      .accessibilityHint("Opens its history")
      footer(for: row)
    }
  }

  /// The movement in full, its machine and what it measures on the left; the small trend and the
  /// change on the right, the figure over its window. At accessibility sizes the change drops under
  /// the name as the whole sentence and the trend is dropped, so a long name keeps the width.
  private func rowContent(_ row: ProgressBoard.Row, showsSparkline: Bool) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
      HStack(alignment: .center, spacing: Tokens.Spacing.regular) {
        VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
          Text(row.exerciseName)
            .hardsetText(.headline)
            .foregroundStyle(Tokens.Color.chalk)
            .fixedSize(horizontal: false, vertical: true)
          if let machine = row.machineName {
            Text(machine)
              .hardsetText(.provenance)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
          }
          if !dynamicTypeSize.isAccessibilitySize, row.trend.sixWeekChange != nil {
            Text(ProgressCopy.metricName(row.trend.metric, measured: row.trend.isMeasured))
              .hardsetText(.caption)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        if showsSparkline, !dynamicTypeSize.isAccessibilitySize {
          Sparkline(values: row.trend.sparkline)
            .frame(width: 56, height: 28)
        }

        if !dynamicTypeSize.isAccessibilitySize, let short = ProgressCopy.shortChangeText(for: row.trend) {
          changeColumn(short, figure: row.trend.sixWeekChange.map(ProgressCopy.signedPercent))
        }
      }

      VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
        if dynamicTypeSize.isAccessibilitySize, let change = ProgressCopy.changeText(for: row.trend) {
          Text(Self.sentence(change, figure: row.trend.sixWeekChange.map(ProgressCopy.signedPercent)))
            .fixedSize(horizontal: false, vertical: true)
        }
        rowNotes(row)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.top, Tokens.Spacing.regular)
    // A row with a certainty phrase or a working control gives its bottom space to that control's own
    // 44 pt region, so it sits under the sentence it qualifies instead of floating a line below it.
    .padding(.bottom, row.trend.certainty == nil && !hasWorking(row) ? Tokens.Spacing.regular : 0)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// "+8%" over "in 6 weeks", trailing: `ProgressCopy`'s own short sentence, split at its figure
  /// and never recomposed. When the figure is not in it, as with "unchanged in 6 weeks", the whole
  /// sentence is drawn plainly.
  @ViewBuilder private func changeColumn(_ short: String, figure: String?) -> some View {
    if let figure, let range = short.range(of: figure) {
      let rest = short.replacingCharacters(in: range, with: "")
        .trimmingCharacters(in: .whitespaces)
      VStack(alignment: .trailing, spacing: 0) {
        Text(figure)
          .hardsetText(.setEntry)
          .monospacedDigit()
          .foregroundStyle(Tokens.Color.chalk)
          .fixedSize()
        Text(rest)
          .hardsetText(.caption)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize()
      }
    } else {
      Text(short)
        .hardsetText(.provenance)
        .foregroundStyle(Tokens.Color.chalkDim)
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  /// Everything a row says after its result: what is missing when there is no comparison, the
  /// no-record flag, and its caveats as one short paragraph. Shared by the rows and the lead card.
  @ViewBuilder private func rowNotes(_ row: ProgressBoard.Row) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
      if row.trend.sixWeekChange == nil {
        // What is missing, not a verdict on the history: a movement trained every four weeks, or
        // with a gap, has plenty of history and no session in the comparison band. The span the
        // movement does have is said on the line below.
        Text(ProgressCopy.noChangeText(for: row.trend))
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
        Text(ProgressCopy.historyText(for: row.trend))
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let stalled = ProgressCopy.stalledText(for: row.trend) {
        // The glyph is the caveat's one mark; the words are plain `chalk`.
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.snug) {
          Image(systemName: "pause.circle")
            .foregroundStyle(Tokens.Color.warning)
            .accessibilityHidden(true)
          Text(stalled)
            .foregroundStyle(Tokens.Color.chalk)
        }
        .font(Tokens.Text.provenance)
        .accessibilityElement(children: .combine)
      }
      // The row's caveats, the load assumption, the missing equipment and how an imported series
      // relates to the logged one, as one short paragraph after the result, set off by a little
      // space. The words are unchanged and every one is still said.
      let caveats = Self.caveats(for: row, sourceNote: sourceNotes[row.id])
      if !caveats.isEmpty {
        Text(caveats.joined(separator: " "))
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.top, Tokens.Spacing.tight)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// A row's caveats in the order they were drawn: what the load is assumed to be, the missing
  /// equipment, then how its series relates to the other source.
  static func caveats(for row: ProgressBoard.Row, sourceNote: String?) -> [String] {
    [row.trend.loadAssumption, ProgressCopy.equipmentNote(for: row.trend), sourceNote]
      .compactMap { $0 }
  }

  /// "Estimated max +8% in 6 weeks" with the figure, and only the figure, in the tabular face and
  /// `chalk`, so the number is the largest thing in the sentence and the words around it stay
  /// quiet. The sentence is `ProgressCopy`'s, untouched: the figure is found in it, never composed
  /// beside it, so a change to the words cannot leave this behind. When it is not found, as with
  /// "unchanged in 6 weeks", the whole sentence is drawn plainly.
  static func sentence(
    _ text: String, figure: String?, figureFont: Font = Tokens.Text.figure
  ) -> AttributedString {
    var attributed = AttributedString(text)
    attributed.font = Tokens.Text.provenance
    attributed.foregroundColor = Tokens.Color.chalkDim
    if let figure, let range = attributed.range(of: figure) {
      attributed[range].font = figureFont.monospacedDigit()
      attributed[range].foregroundColor = Tokens.Color.chalk
    }
    return attributed
  }

  /// Whether this row's change can be explained: it has one, and the screen can open its working.
  private func hasWorking(_ row: ProgressBoard.Row) -> Bool {
    onShowChangeWorking != nil && row.trend.sixWeekChange != nil
  }

  /// Under the sentence, its own controls and never inside the row's button: how far to trust the
  /// estimate, as a phrase, and the control that opens the sets the change was worked from. Side by
  /// side where they fit and stacked where they do not, so neither is ever cut short.
  @ViewBuilder private func footer(for row: ProgressBoard.Row) -> some View {
    if row.trend.certainty != nil, hasWorking(row) {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center, spacing: Tokens.Spacing.regular) {
          badge(for: row)
          Spacer(minLength: Tokens.Spacing.snug)
          workingControl(for: row)
        }
        VStack(alignment: .leading, spacing: 0) {
          badge(for: row)
          workingControl(for: row)
        }
      }
    } else {
      badge(for: row)
      workingControl(for: row)
    }
    if let failure = workingFailure, failure.key == row.id {
      Text(failure.message)
        .font(Tokens.Text.provenance)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, Tokens.Spacing.snug)
    }
  }

  @ViewBuilder private func workingControl(for row: ProgressBoard.Row) -> some View {
    if hasWorking(row), let onShowChangeWorking {
      WorkedFromButton("Worked from", style: .compact) { onShowChangeWorking(row) }
        // Begins with the words the control shows, so a Voice Control user can say what they see.
        .accessibilityLabel(
          "Worked from, \(row.exerciseName), \(ProgressCopy.metricName(row.trend.metric, measured: row.trend.isMeasured).lowercased()) change")
        .accessibilityHint("Shows the sets this change was worked from")
    }
  }

  /// Beside every estimated-max figure, the certainty of the estimate behind it, as a phrase.
  @ViewBuilder private func badge(for row: ProgressBoard.Row) -> some View {
    if let certainty = row.trend.certainty {
      CertaintyBadge(
        level: MethodologySheet.level(for: certainty),
        methodology: row.trend.loadAssumption ?? ProgressionAnalyzer.source.methodology,
        citation: row.trend.loadAssumption == nil ? ProgressionAnalyzer.source.validRange : nil,
        style: .language
      )
    }
  }
}

/// A trend line with no axes: the shape of the last dozen sessions or weeks, nothing more, in
/// `chalkDim`. The newest point is marked with a `chalk` point so its end is visible. Hidden from
/// VoiceOver, which reads the row's sentence.
///
/// - Parameter includesZero: `false` for a load series, where a zero is an impassable lift and
///   including it would flatten the shape. `true` for muscle history, where a week with no sets must
///   sit visibly on the floor: with zero excluded, an untrained week would sit on the same line as
///   a week with one set (D24 §3.5).
struct Sparkline: View {
  let values: [Double]
  var includesZero = false

  var body: some View {
    Chart {
      ForEach(Array(values.enumerated()), id: \.offset) { item in
        LineMark(
          x: .value("Session", item.offset),
          y: .value("Value", item.element)
        )
        .foregroundStyle(Tokens.Color.chalkDim)
        .lineStyle(StrokeStyle(lineWidth: Tokens.Stroke.selected))
      }
      PointMark(
        x: .value("Session", max(values.count - 1, 0)),
        y: .value("Value", values.last ?? 0)
      )
      .foregroundStyle(Tokens.Color.chalk)
    }
    .chartXAxis(.hidden)
    .chartYAxis(.hidden)
    .chartLegend(.hidden)
    .chartYScale(domain: .automatic(includesZero: includesZero))
    .accessibilityHidden(true)
  }
}

/// The lead card's one chart: the same values as the row's sparkline, drawn large enough to read
/// their shape. A `chalk` line over a faint `chalk` wash, a point at each session and the newest a
/// larger point. No axis, because the values are an estimate's shape and not figures to read off; the
/// figure is the change above it, and the caption under it says what the points are. Hidden from
/// VoiceOver, which reads the card's sentence.
struct TrendChart: View {
  let values: [Double]

  var body: some View {
    let low = values.min() ?? 0
    let high = values.max() ?? 0
    let pad = max((high - low) * 0.15, 0.5)
    Chart {
      ForEach(Array(values.enumerated()), id: \.offset) { item in
        AreaMark(
          x: .value("Session", item.offset),
          yStart: .value("Floor", low - pad),
          yEnd: .value("Value", item.element)
        )
        .foregroundStyle(Tokens.Color.chalk.opacity(0.08))
        LineMark(
          x: .value("Session", item.offset),
          y: .value("Value", item.element)
        )
        .foregroundStyle(Tokens.Color.chalk)
        .lineStyle(StrokeStyle(lineWidth: Tokens.Stroke.selected, lineCap: .round, lineJoin: .round))
        PointMark(
          x: .value("Session", item.offset),
          y: .value("Value", item.element)
        )
        .foregroundStyle(item.offset == values.count - 1 ? Tokens.Color.chalk : Tokens.Color.chalkDim)
        .symbolSize(item.offset == values.count - 1 ? 64 : 16)
      }
    }
    .chartXAxis(.hidden)
    .chartYAxis(.hidden)
    .chartLegend(.hidden)
    .chartXScale(domain: 0...max(values.count - 1, 1))
    .chartYScale(domain: (low - pad)...(high + pad))
    .accessibilityHidden(true)
  }
}

#if DEBUG
  #Preview("Progress board") {
    func row(
      _ name: String, machine: String?, metric: TrendMetric, change: Double?, stalled: Int? = nil,
      certainty: Certainty? = nil
    ) -> ProgressBoard.Row {
      ProgressBoard.Row(
        trend: MovementTrend(
          key: ProgressionKey(exerciseID: ExerciseID(), machineID: machine == nil ? nil : MachineID()),
          metric: metric, sparkline: [50, 52, 51, 55, 57, 60], sixWeekChange: change,
          sessionCount: 6, stalledSessions: stalled, latestDate: .now, certainty: certainty),
        exerciseName: name, machineName: machine)
    }
    let press = row("Chest press", machine: "Hammer Strength", metric: .estimatedMax, change: 0.08, certainty: .moderate)
    let squat = row("Back squat", machine: nil, metric: .heaviestLoad, change: nil, stalled: 3)
    return ProgressBoardView(
      board: ProgressBoard(
        sections: [
          ProgressBoard.Section(category: .chest, rows: [press]),
          ProgressBoard.Section(category: .quads, rows: [squat]),
        ],
        mostImproved: [press]),
      title: "Progress", onSelect: { _ in })
  }
#endif
