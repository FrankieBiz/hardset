import HardsetCore
import SwiftUI

/// The Train tab's start: one primary Start, the line that says what it starts, and one control
/// that holds every other way to start or plan a workout.
///
/// Starting is one tap, on the primary button: there is no confirmation and no setup, because the
/// lifter is standing at a machine. The button is always the first thing under the header and the
/// only accent on the screen. With a saved workout it starts the up-next one, the workout done
/// longest ago, and names it ("Start Upper B"); with none it starts an empty workout. Its position
/// never changes between those two states, so a thumb that found it once finds it again.
///
/// Under it, one quiet line says what the tap starts: the up-next workout's movements, when it was
/// last done and how it went, or that an empty workout is built as you go. Nothing here invents a
/// programme: the order is only whichever workout was done longest ago, so two of them take turns.
///
/// Every other choice is in "All workouts", a system menu: another saved workout, an empty
/// workout when a saved one is up next, "Repeat last workout", and making, editing or reading the
/// history of a saved workout. The home screen used to draw all of them at once, each workout with
/// three verbs; they are one tap away instead, so the screen carries one decision and not fifteen.
///
/// All of the words for a saved workout come from `WorkoutCard`, which is tested without a view;
/// this draws them.
public struct WorkoutCardsView: View {
  private let cards: [WorkoutCard]
  private let showsOptions: Bool
  private let canRepeatLast: Bool
  /// Why the last start failed, naming what was asked for, drawn under the primary block so it is
  /// in view whichever control asked.
  private let failureMessage: String?
  private let onStartEmpty: () -> Void
  private let onStart: (TemplateID) -> Void
  private let onRepeatLast: () -> Void
  private let onNew: () -> Void
  private let onEdit: (TemplateID) -> Void
  private let onHistory: (TemplateID) -> Void

  /// - Parameters:
  ///   - cards: `WorkoutCard.cards`, up next first. Empty when nothing is saved, and the primary
  ///     button then starts an empty workout.
  ///   - showsOptions: Whether the saved workouts have been read. "All workouts" lists them and
  ///     knows whether there is a workout to repeat, so it waits for the read rather than offering
  ///     a list that might be missing what is saved.
  ///   - canRepeatLast: Whether a finished workout exists to repeat. "Repeat last workout" is only
  ///     offered when it does, so it is never a control that has nothing to do.
  ///   - failureMessage: Why the last start failed, in the lifter's words, naming the workout.
  public init(
    cards: [WorkoutCard],
    showsOptions: Bool,
    canRepeatLast: Bool,
    failureMessage: String? = nil,
    onStartEmpty: @escaping () -> Void,
    onStart: @escaping (TemplateID) -> Void,
    onRepeatLast: @escaping () -> Void,
    onNew: @escaping () -> Void,
    onEdit: @escaping (TemplateID) -> Void,
    onHistory: @escaping (TemplateID) -> Void
  ) {
    self.cards = cards
    self.showsOptions = showsOptions
    self.canRepeatLast = canRepeatLast
    self.failureMessage = failureMessage
    self.onStartEmpty = onStartEmpty
    self.onStart = onStart
    self.onRepeatLast = onRepeatLast
    self.onNew = onNew
    self.onEdit = onEdit
    self.onHistory = onHistory
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      primaryStart

      Text(primaryContext)
        .font(Tokens.Text.provenance)
        .foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)

      if let failureMessage {
        // Arrives as every message does, fading in where it lands while nothing it displaces
        // animates, and leaves at once.
        HardsetBanner(.error, message: failureMessage)
          .hardsetArrival()
      }

      if showsOptions {
        allWorkouts
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: - The primary start

  private var upNext: WorkoutCard? { cards.first }

  /// The screen's one primary button, in the same place whether it starts the up-next workout or
  /// an empty one. A saved workout's name is on the button, so what the tap starts is explicit.
  private var primaryStart: some View {
    Button {
      if let upNext {
        onStart(upNext.id)
      } else {
        onStartEmpty()
      }
    } label: {
      Label(primaryTitle, systemImage: "play.fill")
        .labelStyle(.titleAndIcon)
    }
    .buttonStyle(HardsetButtonStyle(.primary, size: .logger))
  }

  /// "Start Upper B", or "Start workout" for an empty one: the words a Voice Control user says.
  private var primaryTitle: String {
    guard let upNext else { return "Start workout" }
    return "Start \(upNext.name)"
  }

  /// One line under the button: the up-next workout's movements and its context, or, for an empty
  /// start, the one thing a lifter used to a programme app would ask.
  private var primaryContext: String {
    guard let upNext else { return "Starts empty. Add movements as you go." }
    return "\(upNext.movementsLine) · \(upNext.contextLine)"
  }

  // MARK: - All workouts

  /// Every other way to start or plan a workout, behind one control. A system menu, so its rows,
  /// Dynamic Type, VoiceOver and Reduce Motion are the system's own, and it adds no motion here.
  ///
  /// Starting comes first: the other saved workouts in rotation order, each with its own line, an
  /// empty workout when a saved one holds the primary button, and "Repeat last workout". Planning
  /// follows: editing a saved workout, its history, and "New saved workout", which opens the plan
  /// editor and starts nothing. The order is fixed, so the menu never reverses itself when it opens
  /// upward.
  private var allWorkouts: some View {
    Menu {
      Section {
        ForEach(Array(cards.dropFirst())) { card in
          Button {
            onStart(card.id)
          } label: {
            Text("Start \(card.name)")
            Text("\(card.movementsLine) · \(card.contextLine)")
          }
        }
        if !cards.isEmpty {
          Button(action: onStartEmpty) {
            Text("Start an empty workout")
            Text("Add movements as you go")
          }
        }
        if canRepeatLast {
          Button(action: onRepeatLast) {
            Label("Repeat last workout", systemImage: "arrow.counterclockwise")
          }
        }
      }
      Section {
        manageSavedWorkouts
        Button(action: onNew) {
          Label("New saved workout", systemImage: "plus")
        }
      }
    } label: {
      HStack(spacing: Tokens.Spacing.snug) {
        Image(systemName: "list.bullet")
          .font(Tokens.Text.provenance.weight(.medium))
          .accessibilityHidden(true)
        Text("All workouts")
          .font(Tokens.Text.provenance.weight(.medium))
          .fixedSize(horizontal: false, vertical: true)
        Image(systemName: "chevron.down")
          .font(Tokens.Text.caption.weight(.semibold))
          .accessibilityHidden(true)
      }
      .foregroundStyle(Tokens.Color.chalk)
    }
    .menuStyle(.button)
    .menuOrder(.fixed)
    .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .leading))
    .accessibilityLabel("All workouts")
    .accessibilityHint(optionsHint)
  }

  /// Edit and history for the saved workouts: named in full when there is one, and a submenu of
  /// names when there are several, so the menu stays two short sections however many are saved.
  @ViewBuilder private var manageSavedWorkouts: some View {
    if cards.count == 1, let only = cards.first {
      Button {
        onEdit(only.id)
      } label: {
        Label("Edit \(only.name)", systemImage: "pencil")
      }
      Button {
        onHistory(only.id)
      } label: {
        Label("History of \(only.name)", systemImage: "clock.arrow.circlepath")
      }
    } else if cards.count > 1 {
      Menu {
        ForEach(cards) { card in
          Button(card.name) { onEdit(card.id) }
            .accessibilityLabel("Edit \(card.name)")
        }
      } label: {
        Label("Edit a saved workout", systemImage: "pencil")
      }
      Menu {
        ForEach(cards) { card in
          Button(card.name) { onHistory(card.id) }
            .accessibilityLabel("History of \(card.name)")
        }
      } label: {
        Label("Saved workout history", systemImage: "clock.arrow.circlepath")
      }
    }
  }

  private var optionsHint: String {
    cards.isEmpty
      ? "Repeat your last workout or make a saved workout"
      : "Start another saved workout or an empty one, or edit your saved workouts"
  }
}

#if DEBUG
  #Preview("Workout cards") {
    ScrollView {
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
        showsOptions: true,
        canRepeatLast: true,
        onStartEmpty: {}, onStart: { _ in }, onRepeatLast: {}, onNew: {},
        onEdit: { _ in }, onHistory: { _ in }
      )
      .padding(Tokens.Spacing.loose)
    }
    .background(Tokens.Color.canvas)
  }

  #Preview("Nothing saved") {
    ScrollView {
      WorkoutCardsView(
        cards: [], showsOptions: true, canRepeatLast: false,
        onStartEmpty: {}, onStart: { _ in }, onRepeatLast: {}, onNew: {},
        onEdit: { _ in }, onHistory: { _ in }
      )
      .padding(Tokens.Spacing.loose)
    }
    .background(Tokens.Color.canvas)
  }
#endif
