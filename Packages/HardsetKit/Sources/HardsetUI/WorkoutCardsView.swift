import HardsetCore
import SwiftUI

/// The Train tab's saved workouts: the one that is up next as the screen's one card, then the rest
/// as quiet rows.
///
/// Starting is one tap, on the workout's own button: there is no confirmation and no setup, because
/// the lifter is standing at a machine. The up-next workout reads like a coach's note, which
/// workout, when it was last done, and how that session went against the one before it. Nothing
/// here invents a programme: the order is only whichever workout was done longest ago, so two of
/// them take turns.
///
/// The up-next workout is the one raised surface on the screen, a `steel` card holding the screen's
/// one primary button, so the next step is the first thing the eye lands on and the largest target
/// under the thumb. Every other workout is a row on the canvas under a hairline: its name, its line,
/// a flat secondary "Start" that says it starts, and a menu for History and Edit, so a row offers
/// one visible verb and not three.
///
/// All of the words come from `WorkoutCard`, which is tested without a view; this draws them. The
/// other ways to start, the empty workout, "Repeat last workout" and "New saved workout", are
/// `WorkoutCardActions`, a separate view so the screen can put them after the workouts.
public struct WorkoutCardsView: View {
  private let cards: [WorkoutCard]
  private let onStart: (TemplateID) -> Void
  private let onEdit: (TemplateID) -> Void
  private let onHistory: (TemplateID) -> Void
  /// A start that failed, and the card whose Start it was, so the failure is drawn under that
  /// card's own button rather than somewhere off screen.
  private let failedStartTemplate: TemplateID?
  private let failedStartMessage: String?

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// - Parameters:
  ///   - cards: `WorkoutCard.cards`, up next first.
  ///   - failedStartTemplate: The card whose Start failed, if any.
  ///   - failedStartMessage: Why it failed, in the lifter's words, naming the workout.
  public init(
    cards: [WorkoutCard],
    failedStartTemplate: TemplateID? = nil,
    failedStartMessage: String? = nil,
    onStart: @escaping (TemplateID) -> Void,
    onEdit: @escaping (TemplateID) -> Void,
    onHistory: @escaping (TemplateID) -> Void
  ) {
    self.cards = cards
    self.failedStartTemplate = failedStartTemplate
    self.failedStartMessage = failedStartMessage
    self.onStart = onStart
    self.onEdit = onEdit
    self.onHistory = onHistory
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.block) {
      if let upNext = cards.first {
        upNextCard(upNext)
      }
      if cards.count > 1 {
        VStack(alignment: .leading, spacing: 0) {
          SectionLabel("Other workouts", count: cards.count - 1)
            .padding(.bottom, Tokens.Spacing.snug)
          ForEach(Array(cards.dropFirst())) { card in
            otherWorkout(card)
          }
        }
      }
    }
  }

  // MARK: - Up next

  /// The card: "Up next", the name at the screen's title size, what it holds and why it is next,
  /// then the full-width Start, then History and Edit as quiet words under a hairline.
  private func upNextCard(_ card: WorkoutCard) -> some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.loose) {
      VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
        Text("Up next")
          .hardsetText(.sectionHeader)
          .foregroundStyle(Tokens.Color.chalkDim)
        Text(card.name)
          .hardsetText(.display)
          .foregroundStyle(Tokens.Color.chalk)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, Tokens.Spacing.hairline)
        Text(card.movementsLine)
          .hardsetText(.label)
          .foregroundStyle(Tokens.Color.chalk)
        Text(Self.whyNow(card.contextLine))
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)

      VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
        Button {
          onStart(card.id)
        } label: {
          Label("Start \(card.name)", systemImage: "play.fill")
            .labelStyle(.titleAndIcon)
        }
        .buttonStyle(HardsetButtonStyle(.primary, size: .logger))

        if let failedStartMessage, failedStartTemplate == card.id {
          HardsetBanner(.error, message: failedStartMessage)
        }
      }

      VStack(alignment: .leading, spacing: 0) {
        TrainRule()
        secondaryVerbs(card)
      }
    }
    .padding(Tokens.Spacing.loose)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hardsetCard()
  }

  /// The card's context line without its "Up next" lead, which the card already says as its label:
  /// "Last done 4 days ago · beat 4 of 6 last time". The words are `WorkoutCard`'s, unchanged.
  static func whyNow(_ line: String) -> String {
    let lead = "Up next · "
    guard line.hasPrefix(lead) else { return line }
    let rest = line.dropFirst(lead.count)
    return rest.prefix(1).uppercased() + rest.dropFirst()
  }

  /// History and Edit under the card's Start: one line when they fit, stacked when a long name or an
  /// accessibility size leaves them too little width.
  @ViewBuilder private func secondaryVerbs(_ card: WorkoutCard) -> some View {
    if dynamicTypeSize.isAccessibilitySize {
      // Always stacked at accessibility sizes: side by side, "History" and "Edit" fit the width but
      // read as one phrase with no gap between them.
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        historyButton(card)
        editButton(card)
      }
      .padding(.top, Tokens.Spacing.tight)
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: Tokens.Spacing.section) {
          historyButton(card)
          editButton(card)
          Spacer(minLength: 0)
        }
        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          historyButton(card)
          editButton(card)
        }
      }
    }
  }

  private func historyButton(_ card: WorkoutCard) -> some View {
    Button {
      onHistory(card.id)
    } label: {
      Label("History", systemImage: "clock.arrow.circlepath")
        .labelStyle(.titleAndIcon)
        .font(Tokens.Text.provenance.weight(.medium))
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize()
    }
    .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .leading))
    .accessibilityLabel("History \(card.name)")
    .accessibilityInputLabels(["History", "History \(card.name)"])
  }

  private func editButton(_ card: WorkoutCard) -> some View {
    Button {
      onEdit(card.id)
    } label: {
      Label("Edit", systemImage: "pencil")
        .labelStyle(.titleAndIcon)
        .font(Tokens.Text.provenance.weight(.medium))
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize()
    }
    .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .leading))
    .accessibilityLabel("Edit \(card.name)")
    .accessibilityInputLabels(["Edit", "Edit \(card.name)"])
  }

  // MARK: - Other workouts

  /// A row: the name and its line, then a flat "Start" and a menu holding History and Edit. Side by
  /// side at ordinary sizes; at accessibility sizes the controls go under the text, so a long name
  /// keeps the width. The hairline above is where it meets the row before it, or the label.
  private func otherWorkout(_ card: WorkoutCard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      TrainRule()

      rowLayout {
        VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
          Text(card.name)
            .hardsetText(.headline)
            .foregroundStyle(Tokens.Color.chalk)
            .fixedSize(horizontal: false, vertical: true)
          Text("\(card.movementsLine) · \(card.contextLine)")
            .hardsetText(.provenance)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)

        HStack(spacing: Tokens.Spacing.snug) {
          Button {
            onStart(card.id)
          } label: {
            Label("Start", systemImage: "play.fill")
              .labelStyle(.titleAndIcon)
              .fixedSize()
          }
          // Flat secondary, never the accent: the card above holds the screen's one blue action.
          .buttonStyle(HardsetButtonStyle(.secondary, size: .regular, fullWidth: false))
          .accessibilityLabel("Start \(card.name)")
          .accessibilityInputLabels(["Start \(card.name)", "Start"])

          HeaderIconMenu(accessibilityLabel: "More for \(card.name)", style: .bare) {
            Button {
              onHistory(card.id)
            } label: {
              Label("History", systemImage: "clock.arrow.circlepath")
            }
            Button {
              onEdit(card.id)
            } label: {
              Label("Edit", systemImage: "pencil")
            }
          }
          .accessibilityHint("History and Edit")
        }
      }
      .padding(.vertical, Tokens.Spacing.regular)

      if let failedStartMessage, failedStartTemplate == card.id {
        HardsetBanner(.error, message: failedStartMessage)
          .padding(.bottom, Tokens.Spacing.regular)
      }
    }
  }

  /// Side by side at ordinary sizes, stacked at accessibility sizes, so a long name never squeezes
  /// the controls.
  private var rowLayout: AnyLayout {
    dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.regular))
      : AnyLayout(HStackLayout(alignment: .center, spacing: Tokens.Spacing.regular))
  }
}

// MARK: - Start an empty workout, as the card

/// The up-next card's place when nothing is saved: the empty workout, as the screen's one card and
/// its one primary button, with the sentence that says the workout is the lifter's to build.
public struct StartWorkoutCard: View {
  private let failure: String?
  private let onStart: () -> Void

  /// - Parameter failure: Why the last empty start failed, drawn under the button.
  public init(failure: String? = nil, onStart: @escaping () -> Void) {
    self.failure = failure
    self.onStart = onStart
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.loose) {
      VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
        Text("Start a workout")
          .hardsetText(.display)
          .foregroundStyle(Tokens.Color.chalk)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, Tokens.Spacing.hairline)
        // Said where the button is, because it is the first thing a lifter used to a programme app
        // would expect: the workout is theirs to build, not one handed to them.
        Text(WorkoutCardActions.emptyStartNote)
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)

      VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
        Button(action: onStart) {
          Label("Start workout", systemImage: "play.fill")
            .labelStyle(.titleAndIcon)
        }
        .buttonStyle(HardsetButtonStyle(.primary, size: .logger))

        if let failure {
          HardsetBanner(.error, message: failure)
        }
      }
    }
    .padding(Tokens.Spacing.loose)
    .frame(maxWidth: .infinity, alignment: .leading)
    .hardsetCard()
  }
}

// MARK: - Other ways to start

/// The other ways to start, under the workouts: an empty workout (when a saved workout holds the
/// card), "Repeat last workout", which starts a session at once, and "New saved workout", which opens
/// the plan editor and starts nothing.
///
/// Each is a row on the canvas under a hairline: a glyph, the verb in `headline` and, where it helps,
/// one line saying what it does. They sit below the up-next card and never above it: a lifter in a
/// hurry meets the card first, and the one that opens an editor says it makes a saved workout, so
/// it cannot be mistaken for starting a session. The rows that start keep the logger's 56 pt region,
/// because a missed tap there starts nothing at a machine.
public struct WorkoutCardActions: View {
  /// What the empty start does, in one place for the card and the row.
  public static let emptyStartNote =
    "The workout starts empty and you add movements as you go. Hardset does not invent a program."

  private let canRepeatLast: Bool
  private let repeatFailure: String?
  private let onRepeatLast: () -> Void
  private let onNew: () -> Void
  private let onStartEmpty: (() -> Void)?
  private let emptyFailure: String?

  /// - Parameters:
  ///   - canRepeatLast: Whether a finished workout exists to repeat. "Repeat last workout" is only
  ///     offered when it does, so it is never a control that has nothing to do.
  ///   - repeatFailure: Why the last "Repeat last workout" failed, drawn under that control.
  ///   - onStartEmpty: Draws "Start workout", the empty start, as the first row. Nil when the
  ///     empty start is the screen's card instead.
  ///   - emptyFailure: Why the last empty start failed, drawn under its row.
  public init(
    canRepeatLast: Bool,
    repeatFailure: String? = nil,
    onRepeatLast: @escaping () -> Void,
    onNew: @escaping () -> Void,
    onStartEmpty: (() -> Void)? = nil,
    emptyFailure: String? = nil
  ) {
    self.canRepeatLast = canRepeatLast
    self.repeatFailure = repeatFailure
    self.onRepeatLast = onRepeatLast
    self.onNew = onNew
    self.onStartEmpty = onStartEmpty
    self.emptyFailure = emptyFailure
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      SectionLabel("More ways to start")
        .padding(.bottom, Tokens.Spacing.snug)

      if let onStartEmpty {
        actionRow(
          "Start workout", systemImage: "play", detail: Self.emptyStartNote,
          minHeight: Tokens.loggerTapTarget, action: onStartEmpty)
        if let emptyFailure {
          HardsetBanner(.error, message: emptyFailure)
            .padding(.bottom, Tokens.Spacing.regular)
        }
      }

      if canRepeatLast {
        actionRow(
          "Repeat last workout", systemImage: "arrow.counterclockwise",
          detail: "Your last workout's movements again, in the same order.",
          minHeight: Tokens.loggerTapTarget, action: onRepeatLast)
        if let repeatFailure {
          HardsetBanner(.error, message: repeatFailure)
            .padding(.bottom, Tokens.Spacing.regular)
        }
      }

      actionRow(
        "New saved workout", systemImage: "plus",
        detail: "Plans a workout to start in one tap. Starts nothing now.",
        minHeight: Tokens.minimumTapTarget, action: onNew)
    }
  }

  /// A hairline, then the row: a glyph in a fixed column, the verb and its line. The whole row is
  /// the control, so the region is the full width and at least `minHeight` tall.
  private func actionRow(
    _ title: String, systemImage: String, detail: String?, minHeight: CGFloat,
    action: @escaping () -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      TrainRule()
      Button(action: action) {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.regular) {
          Image(systemName: systemImage)
            .font(Tokens.Text.headline)
            .foregroundStyle(Tokens.Color.chalkDim)
            .frame(minWidth: Tokens.Spacing.section, alignment: .leading)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
            Text(title)
              .hardsetText(.headline)
              .foregroundStyle(Tokens.Color.chalk)
              .fixedSize(horizontal: false, vertical: true)
            if let detail {
              Text(detail)
                .hardsetText(.provenance)
                .foregroundStyle(Tokens.Color.chalkDim)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Tokens.Spacing.regular)
      }
      .buttonStyle(InlineControlStyle(minHeight: minHeight, alignment: .leading, fullWidth: true))
      // The verb alone is the name, so "Start workout" is still what a lifter, or a test, can say
      // and find; the line under it is the hint.
      .accessibilityLabel(title)
      .accessibilityHint(detail ?? "")
    }
  }
}

/// The hairline the Train screen separates rows with. Decoration, so it is hidden from VoiceOver.
struct TrainRule: View {
  var body: some View {
    Rectangle()
      .fill(Tokens.Color.hairline)
      .frame(height: Tokens.Stroke.hairline)
      .accessibilityHidden(true)
  }
}

#if DEBUG
  #Preview("Workout cards") {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.block) {
        WorkoutCardsView(
          cards: [
            WorkoutCard(
              id: TemplateID(), name: "Upper B", movementCount: 6, isUpNext: true,
              contextLine: "Up next · last done 11 days ago · beat 4 of 6 last time",
              movementsLine: "6 movements"),
            WorkoutCard(
              id: TemplateID(), name: "Upper A", movementCount: 1, isUpNext: false,
              contextLine: "Last done 4 days ago", movementsLine: "1 movement"),
          ],
          onStart: { _ in }, onEdit: { _ in }, onHistory: { _ in }
        )
        WorkoutCardActions(
          canRepeatLast: true, onRepeatLast: {}, onNew: {}, onStartEmpty: {})
      }
      .padding(Tokens.Spacing.loose)
    }
    .background(Tokens.Color.canvas)
  }

  #Preview("Start a workout") {
    StartWorkoutCard(onStart: {})
      .padding(Tokens.Spacing.loose)
      .background(Tokens.Color.canvas)
  }
#endif
