import HardsetCore
import SwiftUI

/// One exercise in a live session: its header, its set rows, and a way to add another set.
///
/// The view owns no logic. Which suggestion belongs to which row, what a new row starts at,
/// and whether the history was borrowed from other equipment are all decided by
/// `ExerciseLogState` and tested there. This renders the result and reports taps upward.
///
/// Persistence deliberately does not happen here. `onLogSet` hands the slot to the caller,
/// which writes it through `LoggerStore` and calls `markLogged` on success — so a failed write
/// can never leave a row showing a check mark for a set that was not saved.
public struct ExerciseSectionView: View {
  @Binding private var state: ExerciseLogState
  private let unit: WeightUnit
  private let onLogSet: (SetSlot) -> Void
  private let onStartRest: ((Duration) -> Void)?
  private let onSelectMachine: (() -> Void)?
  private let machineNeedsGym: Bool
  private let onShowHistory: (() -> Void)?
  private let lastRest: Duration?
  private let accentedSlotID: UUID?
  private let decidesAccent: Bool
  private let allowsCorrection: Bool
  private let editingSlotID: UUID?
  private let editingField: SetRowField?
  private let editingText: String?
  private let relocatedSlotID: UUID?
  private let onBeginEditing: ((SetSlot, SetRowField) -> Void)?
  private let onUndoSet: ((SetSlot) -> Void)?
  private let onEditSet: ((SetSlot) -> Void)?
  private let onRemoveSet: ((SetSlot) -> Void)?
  private let onMoveUp: (() -> Void)?
  private let onMoveDown: (() -> Void)?
  private let onRemove: (() -> Void)?
  /// The moment the card draws against, so a snapshot can pin it. Plain state, not a clock:
  /// nothing here ticks, and a card built at any time states the dates it was handed.
  private let now: Date

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.accessibilityShowButtonShapes) private var showsButtonShapes
  @State private var rowHeights: [UUID: CGFloat] = [:]

  /// Rest durations offered on every card, written the way the rest bar writes time.
  static let restChoices: [Duration] = [.seconds(60), .seconds(90), .seconds(120), .seconds(180)]

  /// - Parameter onSelectMachine: Opens the machine picker, or, with `machineNeedsGym`, the choice of
  ///   a gym. Passing `nil` hides the chip, which is right only when the card can lead nowhere: an
  ///   affordance that opens an empty list is worse than none.
  /// - Parameter machineNeedsGym: The workout has no gym, so there are no machines to list yet.
  ///   The chip is still drawn: it says no machine is recorded and that a gym comes first, and
  ///   `onSelectMachine` leads to choosing one. Without it a lifter who left the gym blank at setup
  ///   never meets the app's per-machine history until the receipt says no machine was recorded.
  /// - Parameter onShowHistory: Opens this movement's load history. `nil` leaves the name inert.
  /// - Parameter lastRest: The rest the lifter last chose for this movement. When known, it is
  ///   offered as one tap; it is never a default the app made up, so with none the card asks.
  /// - Parameter decidesAccent: Whether the host, not the card, says which row's log control is plate
  ///   blue. A session passes `true`, because its one accent belongs to the workout's next loggable
  ///   set, which may be on another card; a card shown alone leaves it `false`, and draws its next
  ///   row blue.
  /// - Parameter accentedSlotID: The row that wears the accent when `decidesAccent`; `nil` for none
  ///   on this card.
  /// - Parameter allowsCorrection: Lets a saved row's figures open the keypad. The session passes
  ///   `true` when it can write a correction to a saved set.
  /// - Parameter editingSlotID: The row the session's keypad is on, if it is on this card.
  /// - Parameter onMoveUp: Moves the card up the workout. `nil` for the first card, which shows
  ///   the action disabled rather than absent, so the menu keeps its shape.
  /// - Parameter onRemove: Removes the movement from the workout. The caller confirms first when
  ///   it has logged sets.
  public init(
    state: Binding<ExerciseLogState>,
    unit: WeightUnit,
    onLogSet: @escaping (SetSlot) -> Void,
    onStartRest: ((Duration) -> Void)? = nil,
    onSelectMachine: (() -> Void)? = nil,
    machineNeedsGym: Bool = false,
    onShowHistory: (() -> Void)? = nil,
    lastRest: Duration? = nil,
    decidesAccent: Bool = false,
    accentedSlotID: UUID? = nil,
    allowsCorrection: Bool = false,
    editingSlotID: UUID? = nil,
    editingField: SetRowField? = nil,
    editingText: String? = nil,
    relocatedSlotID: UUID? = nil,
    onBeginEditing: ((SetSlot, SetRowField) -> Void)? = nil,
    onUndoSet: ((SetSlot) -> Void)? = nil,
    onEditSet: ((SetSlot) -> Void)? = nil,
    onRemoveSet: ((SetSlot) -> Void)? = nil,
    onMoveUp: (() -> Void)? = nil,
    onMoveDown: (() -> Void)? = nil,
    onRemove: (() -> Void)? = nil,
    now: Date = .now
  ) {
    self._state = state
    self.unit = unit
    self.onLogSet = onLogSet
    self.onStartRest = onStartRest
    self.onSelectMachine = onSelectMachine
    self.machineNeedsGym = machineNeedsGym
    self.onShowHistory = onShowHistory
    self.lastRest = lastRest
    self.decidesAccent = decidesAccent
    self.accentedSlotID = accentedSlotID
    self.allowsCorrection = allowsCorrection
    self.editingSlotID = editingSlotID
    self.editingField = editingField
    self.editingText = editingText
    self.relocatedSlotID = relocatedSlotID
    self.onBeginEditing = onBeginEditing
    self.onUndoSet = onUndoSet
    self.onEditSet = onEditSet
    self.onRemoveSet = onRemoveSet
    self.onMoveUp = onMoveUp
    self.onMoveDown = onMoveDown
    self.onRemove = onRemove
    self.now = now
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      header

      VStack(spacing: 0) {
        // Labelled once, above the columns, rather than inside every row: "Last time" and "kg"
        // repeated down a five-set card is noise the eye learns to skip. At accessibility sizes
        // the rows stack and label themselves, so there are no columns to head.
        if !dynamicTypeSize.isAccessibilitySize {
          columnHeader
        }

        ForEach($state.slots) { $slot in
          let isEditingRow = slot.id == editingSlotID
          Group {
            if slot.id == relocatedSlotID {
              // The real row is in the accessibility logger. Reserve its measured space so
              // presenting and dismissing it never changes the session's scroll position.
              Color.clear.frame(height: rowHeights[slot.id] ?? 0)
                .accessibilityHidden(true)
            } else {
              ExerciseSetRow(
                exercise: state, slot: $slot, unit: unit,
                accentOverride: decidesAccent ? slot.id == accentedSlotID : nil,
                allowsCorrection: allowsCorrection,
                isSeparated: slot.id != state.slots.first?.id,
                editingField: isEditingRow ? editingField : nil,
                editingText: isEditingRow ? editingText : nil,
                onLog: { onLogSet(slot) },
                onBeginEditing: onBeginEditing.map { begin in { field in begin(slot, field) } },
                onUndo: onUndoSet.map { undo in { undo(slot) } },
                onEdit: onEditSet.map { edit in { edit(slot) } },
                onRemove: onRemoveSet.map { remove in { remove(slot) } }
              )
              .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                rowHeights[slot.id] = height
              }
            }
          }
          // Lets the session scroll a row clear of the keypad.
          .id(slot.id)
        }
      }

      // Directly under the rows, where the thumb is after the log tap: resting is the next thing
      // done after nearly every working set.
      if let onStartRest {
        restControl(start: onStartRest)
      }
      addSetButtons
    }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
      // At accessibility sizes the name takes the full width and the progress and menu sit on
      // the line below; sharing one line, a name such as "Dumbbell" broke mid-word.
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          nameButton
          HStack(spacing: Tokens.Spacing.snug) {
            progress
            Spacer(minLength: Tokens.Spacing.snug)
            if hasMovementMenu {
              movementMenu
            }
          }
          .frame(minHeight: Tokens.minimumTapTarget)
        }
      } else {
        HStack(alignment: .top, spacing: Tokens.Spacing.snug) {
          nameButton

          Spacer(minLength: Tokens.Spacing.snug)

          HStack(spacing: Tokens.Spacing.snug) {
            progress
            if hasMovementMenu {
              movementMenu
            }
          }
          .frame(minHeight: Tokens.minimumTapTarget)
        }
      }
      if let onSelectMachine {
        machineChip(action: onSelectMachine)
      }
      if state.priorNote == nil, let source = state.lastTimeSource {
        // The date of the sets the "Last time" column quotes, so a seven-week-old baseline is
        // not read as Tuesday's. One quiet fact under the machine line: no icon, no capsule and
        // nothing to tap, because there is nothing here to open and nothing to advise.
        Text(LastTimeCopy.line(dateLine: source.dateLine(now: now)))
          .font(Tokens.Text.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(LastTimeCopy.spoken(dateSpoken: source.spokenDateLine(now: now)))
      }
      if let note = state.priorNote {
        // Said in words: "From another machine · 25 Oct · 2 weeks ago · Low confidence". The
        // borrowed loads are the caveat, so they are the one thing on the card allowed to speak
        // up, and they do it as a sentence and not as a tinted capsule.
        CertaintyBadge(
          level: .low,
          methodology: "Suggested loads are borrowed from another machine (\(note)). Movement mechanics and leverage differ between equipment.",
          citation: "Epistemic honesty: equipment cannot be merged",
          context: borrowedContext(note: note),
          style: .language
        )
      }
    }
  }

  /// The badge is the only line for borrowed history, so the date joins its context rather than
  /// becoming a second line. With no source to date, the note stands exactly as it always did.
  private func borrowedContext(note: String) -> String {
    guard let source = state.lastTimeSource else { return note }
    return LastTimeCopy.borrowedContext(
      note: note, dateLine: source.dateLine(now: now))
  }

  /// The name is the way into this movement's load history. Placed here because "how have I been
  /// doing on this" is a question asked while standing at the machine, and a chart buried in a
  /// separate browse tab does not get looked at mid-set.
  ///
  /// With Button Shapes on, the name is underlined: the small chart glyph alone did not say that
  /// the title can be tapped.
  private var nameButton: some View {
    let isLink = onShowHistory != nil
    return Button {
      onShowHistory?()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.snug) {
        Text(state.exerciseName)
          .font(Tokens.Text.title)
          .foregroundStyle(Tokens.Color.chalk)
          .underline(isLink && showsButtonShapes)
          .multilineTextAlignment(.leading)
        if isLink {
          Image(systemName: "chart.xyaxis.line")
            .hardsetText(.caption, weight: .semibold)
            .foregroundStyle(Tokens.Color.chalkDim)
        }
      }
      .frame(minHeight: Tokens.minimumTapTarget, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(HardsetPressStyle())
    .disabled(!isLink)
    .accessibilityLabel(isLink ? "\(state.exerciseName). Show load history." : state.exerciseName)
    .accessibilityAddTraits(.isHeader)
  }

  private var hasMovementMenu: Bool {
    onMoveUp != nil || onMoveDown != nil || onRemove != nil || correctableSlots != nil
  }

  /// The saved rows a lifter can correct from the card's menu, or `nil` when the menu has no such
  /// entry: the host cannot write a correction, or nothing on the card is saved yet. The entry is
  /// another way to the same correction a tap on a saved figure opens, not a second mechanism: it
  /// calls `onEditSet`, which the session answers by putting its keypad on that set's weight.
  private var correctableSlots: [SetSlot]? {
    guard allowsCorrection, onEditSet != nil else { return nil }
    let saved = state.slots.filter(\.isLogged)
    return saved.isEmpty ? nil : saved
  }

  /// "Correct set", for the lifter who has a wrong figure on screen and does not know a saved
  /// number can be tapped. With one saved set it is a single entry; with several it opens a list
  /// that names each set by its figures, since the figures are what the lifter is looking for.
  @ViewBuilder private func correctSetEntry(
    _ saved: [SetSlot], edit: @escaping (SetSlot) -> Void
  ) -> some View {
    if saved.count == 1, let only = saved.first {
      Button {
        edit(only)
      } label: {
        Label("Correct set", systemImage: "pencil")
      }
      .accessibilityLabel("Correct set. \(correctionTitle(for: only))")
    } else {
      Menu {
        ForEach(saved) { slot in
          Button {
            edit(slot)
          } label: {
            Text(correctionTitle(for: slot))
          }
        }
      } label: {
        Label("Correct set", systemImage: "pencil")
      }
    }
  }

  /// "Set 2 · 100 kg × 10", or "Warm-up · 40 kg × 8": the set's name and the figures it holds.
  /// Warm-ups are numbered only when the card has more than one.
  private func correctionTitle(for slot: SetSlot) -> String {
    let name: String
    if slot.isWarmup {
      let warmups = state.slots.filter(\.isWarmup)
      let place = warmups.firstIndex { $0.id == slot.id }.map { $0 + 1 }
      name = warmups.count > 1 ? "Warm-up \(place ?? 1)" : "Warm-up"
    } else {
      name = "Set \(ordinal(of: slot) + 1)"
    }
    var figures: [String] = []
    if let weight = slot.draft.weightKg {
      figures.append("\(LoadFigure.text(unit.fromKilograms(weight))) \(unit.abbreviation)")
    }
    if let reps = slot.draft.reps { figures.append("× \(reps)") }
    return ([name] + (figures.isEmpty ? [] : [figures.joined(separator: " ")]))
      .joined(separator: " · ")
  }

  /// Order, removal and correction: things done to the movement as a whole or to one of its saved
  /// sets, rarely, so they sit in one menu in the card's corner rather than as buttons repeated on
  /// every card. This menu is the visible way to a correction; the long press and a tap on a saved
  /// figure are the quicker ones.
  private var movementMenu: some View {
    HeaderIconMenu(accessibilityLabel: "\(state.exerciseName) options", style: .bare) {
      if let saved = correctableSlots, let onEditSet {
        correctSetEntry(saved, edit: onEditSet)
        Divider()
      }
      Button {
        onMoveUp?()
      } label: {
        Label("Move up", systemImage: "arrow.up")
      }
      .disabled(onMoveUp == nil)
      Button {
        onMoveDown?()
      } label: {
        Label("Move down", systemImage: "arrow.down")
      }
      .disabled(onMoveDown == nil)
      if let onRemove {
        Divider()
        Button(role: .destructive, action: onRemove) {
          Label("Remove movement", systemImage: "trash")
        }
      }
    }
  }

  /// How far through the working sets the lifter is, as the count in figures: "1/3". The strip of
  /// pips that used to sit beside it said the same thing a second time in a different shape. The
  /// count is `chalkDim` and goes to full `chalk`, not green, once every working set is logged, and
  /// only when the number of rows came from this movement's history: with no history the rows are
  /// whatever the lifter added, and "1/1" brightening read as a target met.
  private var progress: some View {
    let working = state.workingSetCount
    let logged = loggedWorkingSets
    let hasHistory = state.suggestion(forSetIndex: 0) != nil
    return Text("\(logged)/\(working)")
      .font(Tokens.Text.figure)
      .foregroundStyle(
        hasHistory && logged == working && working > 0
          ? Tokens.Color.chalk : Tokens.Color.chalkDim
      )
      .accessibilityElement(children: .combine)
      .accessibilityLabel("\(logged) of \(working) working sets logged")
  }

  /// Working sets only. Counting a logged warm-up here made "1 of 3 logged" appear before a single
  /// working set had been done.
  private var loggedWorkingSets: Int {
    state.slots.count { !$0.isWarmup && $0.isLogged }
  }

  /// Labels for the set rows' columns, using the same widths so each label sits over its values.
  /// The weight's unit ends where the weight does and "Reps" begins where the reps do, either side
  /// of the multiply sign's column, so each name sits over the figures it labels.
  private var columnHeader: some View {
    HStack(spacing: Tokens.Spacing.snug) {
      Text("Set")
        .frame(width: SetRowMetrics.ordinalWidth, alignment: .leading)
      Text("Last time")
        // A label, not a value, so it may tighten to share the narrow column's width.
        .minimumScaleFactor(0.8)
        .frame(width: SetRowMetrics.previousWidth, alignment: .leading)
      HStack(spacing: 0) {
        Text(unit.abbreviation)
          .frame(maxWidth: .infinity, alignment: .trailing)
        Color.clear
          .frame(width: SetRowMetrics.multiplyWidth, height: 1)
        Text("Reps")
          .frame(width: SetRowMetrics.repsWidth, alignment: .leading)
      }
      Color.clear
        .frame(width: Tokens.loggerTapTarget, height: 1)
    }
    .hardsetText(.caption, weight: .medium)
    .foregroundStyle(Tokens.Color.chalkDim)
    .lineLimit(1)
    .padding(.bottom, Tokens.Spacing.tight)
    // The rows carry the same information in their spoken labels; reading the header as well
    // would only add a stop before every set.
    .accessibilityHidden(true)
  }

  /// Where per-machine tracking is actually reached.
  ///
  /// It sits in the header of the exercise being performed, one tap from the set rows, because the
  /// only moment a lifter knows which machine they are on is while standing at it. Anywhere else —
  /// a setup screen, a gym profile — and the field stays empty forever, which is what happened in
  /// the ancestor app: the schema tracked machines, no screen ever set one, and every set was
  /// logged against nothing.
  ///
  /// Unset reads as an invitation, never a warning. A set with no machine is a real set.
  private func machineChip(action: @escaping () -> Void) -> some View {
    machineChipButton(action: action)
      // Begins with the words on the chip, so "Tap Choose machine" works for Voice Control, and
      // includes the load step the chip shows.
      .accessibilityLabel(machineChipLabel)
      .accessibilityInputLabels(
        state.machineName.map { [$0, "Change machine", "Machine"] } ?? ["Choose machine", "Machine"]
      )
  }

  /// The machine, as a line of type with a chevron: a quiet inline control, with no capsule, no
  /// outline and no icon tile. Unset, it reads "Choose machine" in full chalk, because the one
  /// thing missing is the lifter's to supply; set, it reads the machine's name in `chalkDim`. Its
  /// hit region is 44 pt tall and as wide as its words, and Button Shapes or Increase Contrast
  /// draw its outline.
  @ViewBuilder
  private func machineChipButton(action: @escaping () -> Void) -> some View {
    Button(action: action) {
      machineChipContent
    }
    .buttonStyle(InlineControlStyle(minHeight: Tokens.minimumTapTarget, alignment: .leading))
  }

  /// The machine's name and its step or prerequisite. On one line at ordinary sizes; at
  /// accessibility sizes the name takes the full width with its chevron and the step is its own line
  /// under it, because sharing a line the two wrapped into adjacent columns that read across each
  /// other ("Hammer 10 kg / Strength steps").
  @ViewBuilder private var machineChipContent: some View {
    if dynamicTypeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.snug) {
          machineNameText
          machineChevron
        }
        machineDetailText
      }
      .foregroundStyle(machineLineColor)
    } else {
      HStack(spacing: Tokens.Spacing.snug) {
        machineNameText
        machineDetailText
        machineChevron
      }
      .foregroundStyle(machineLineColor)
    }
  }

  private var machineLineColor: Color {
    state.machineID == nil ? Tokens.Color.chalk : Tokens.Color.chalkDim
  }

  private var machineNameText: some View {
    Text(state.machineName ?? "Choose machine")
      .hardsetText(.provenance, weight: .medium)
      // One line at ordinary sizes; at accessibility sizes the name wraps rather than
      // truncating to "Hamm…", because it is how the lifter recognises the machine.
      .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
      .multilineTextAlignment(.leading)
  }

  @ViewBuilder private var machineDetailText: some View {
    if let increment = state.machineIncrementKg {
      // Shown because it is the constraint on what a suggestion may propose. Written with the
      // same figure as the step buttons and the fields, so 10 kg reads "22.05 lb steps" here
      // and "+22.05 lb" on the button below it, not 22 in one place and 22.05 in the other.
      Text("\(LoadFigure.text(unit.fromKilograms(increment))) \(unit.abbreviation) steps")
        .hardsetText(.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .multilineTextAlignment(.leading)
    } else if machineNeedsGym, state.machineName == nil {
      // Why tapping goes to a gym and not a list of machines: machines belong to a gym.
      Text("Set a gym first")
        .hardsetText(.caption)
        .foregroundStyle(Tokens.Color.chalkDim)
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .multilineTextAlignment(.leading)
    }
  }

  private var machineChevron: some View {
    Image(systemName: "chevron.down")
      .hardsetText(.caption, weight: .semibold)
      .foregroundStyle(Tokens.Color.chalkDim)
      .accessibilityHidden(true)
  }

  private var machineChipLabel: String {
    guard let name = state.machineName else {
      return machineNeedsGym
        ? "Choose machine. No machine recorded. Set a gym first."
        : "Choose machine. No machine recorded."
    }
    guard let increment = state.machineIncrementKg else { return "\(name). Change machine." }
    let step = "\(LoadFigure.text(unit.fromKilograms(increment))) \(unit.abbreviation) steps"
    return "\(name), \(step). Change machine."
  }

  /// Starting a rest. Rest begins only from a duration the lifter chose: with one remembered for
  /// this movement it is a single tap, "Rest 1:30", with the other durations one tap further in
  /// the menu beside it; with none, the menu asks.
  ///
  /// Words and a symbol, with no button face: the logger's 56 pt region is the control, and the
  /// type is what the lifter sees. The label once carried its own minimum height inside the style's
  /// padding and made rest the largest control on the card.
  @ViewBuilder private func restControl(start: @escaping (Duration) -> Void) -> some View {
    if let lastRest {
      HStack(spacing: Tokens.Spacing.tight) {
        Button {
          start(lastRest)
        } label: {
          Label("Rest \(lastRest.clockString)", systemImage: "timer")
            .monospacedDigit()
            .font(Tokens.Text.headline)
            .foregroundStyle(Tokens.Color.chalk)
        }
        .buttonStyle(InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .leading))
        .accessibilityLabel("Start a rest of \(Self.spoken(lastRest))")

        Menu {
          restMenuItems(start: start)
        } label: {
          Image(systemName: "chevron.down")
            .font(Tokens.Text.caption.weight(.semibold))
            .foregroundStyle(Tokens.Color.chalkDim)
            .frame(minWidth: Tokens.minimumTapTarget)
        }
        .buttonStyle(InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .center))
        .accessibilityLabel("Other rest durations")

        Spacer(minLength: 0)
      }
    } else {
      Menu {
        restMenuItems(start: start)
      } label: {
        Label("Start rest", systemImage: "timer")
          .font(Tokens.Text.headline)
          .foregroundStyle(Tokens.Color.chalk)
      }
      .buttonStyle(InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .leading))
    }
  }

  @ViewBuilder private func restMenuItems(start: @escaping (Duration) -> Void) -> some View {
    ForEach(Self.restChoices, id: \.self) { duration in
      Button {
        start(duration)
      } label: {
        if duration == lastRest {
          Label(duration.clockString, systemImage: "checkmark")
        } else {
          Text(duration.clockString)
        }
      }
      .accessibilityLabel(Self.spoken(duration))
    }
  }

  /// "1 minute, 30 seconds": a clock figure such as "1:30" is read aloud as a time of day.
  static func spoken(_ duration: Duration) -> String {
    duration.formatted(.units(allowed: [.minutes, .seconds], width: .wide))
  }

  /// Adding a row: "Add set" and "Add warm-up", as two lines of type side by side, or one above the
  /// other at accessibility sizes, where they would not fit. Each is a 56 pt region with no face;
  /// the plus says what it is. The layout follows Dynamic Type directly, as the rest of the card
  /// does, rather than being measured, so the text is laid out at the size it will be read at.
  @ViewBuilder private var addSetButtons: some View {
    if dynamicTypeSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 0) {
        addSetButton
        addWarmupButton
      }
    } else {
      HStack(spacing: Tokens.Spacing.loose) {
        addSetButton
        addWarmupButton
        Spacer(minLength: 0)
      }
    }
  }

  private var addSetButton: some View {
    Button {
      state.appendSlot()
    } label: {
      Label("Add set", systemImage: "plus")
        .font(Tokens.Text.headline)
        .foregroundStyle(Tokens.Color.chalk)
    }
    .buttonStyle(InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .leading))
  }

  private var addWarmupButton: some View {
    Button {
      state.appendSlot(isWarmup: true)
    } label: {
      Label("Warm-up", systemImage: "plus")
        .font(Tokens.Text.headline)
        .foregroundStyle(Tokens.Color.chalkDim)
    }
    .buttonStyle(InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .leading))
    .accessibilityLabel("Add warm-up set")
  }

  /// Warm-ups do not consume a working-set number, so the badge on row three still reads "3"
  /// when a warm-up sits above it.
  private func ordinal(of slot: SetSlot) -> Int {
    guard let index = state.slots.firstIndex(of: slot) else { return 0 }
    return state.slots[..<index].count { !$0.isWarmup }
  }
}

/// The live row's only composition, shared by the workout and the full-screen AX logger.
/// Both locations edit the same slot; a logger replaces its session row with an empty spacer.
struct ExerciseSetRow: View {
  let exercise: ExerciseLogState
  @Binding var slot: SetSlot
  let unit: WeightUnit
  var accentOverride: Bool? = nil
  var allowsCorrection = false
  var isSeparated = false
  var editingField: SetRowField? = nil
  var editingText: String? = nil
  /// Off in the full-screen logger, whose pad offers the same machine steps.
  var showsStepButtons = true
  let onLog: () -> Void
  var onBeginEditing: ((SetRowField) -> Void)? = nil
  var onUndo: (() -> Void)? = nil
  var onEdit: (() -> Void)? = nil
  var onRemove: (() -> Void)? = nil

  var body: some View {
    let index = exercise.slots.firstIndex { $0.id == slot.id } ?? 0
    SetRowView(
      draft: $slot.draft,
      ordinal: exercise.slots[..<index].count { !$0.isWarmup },
      isWarmup: slot.isWarmup, isLogged: slot.isLogged,
      isNext: slot.id == exercise.nextUnloggedSlotID,
      accentOverride: accentOverride, allowsCorrection: allowsCorrection,
      isSeparated: isSeparated, showsInlineLabels: false, unit: unit,
      machineIncrementKg: exercise.machineIncrementKg,
      showsStepButtons: showsStepButtons,
      previous: exercise.previousSet(forSlotID: slot.id), priorNote: nil,
      comparison: exercise.comparison(forSlotID: slot.id),
      editingField: editingField, editingText: editingText,
      onLog: onLog, onBeginEditing: onBeginEditing,
      onUndo: onUndo, onEdit: onEdit, onRemove: onRemove
    )
    .reachTarget(.logRow, isActive: editingField != nil || slot.id == exercise.nextUnloggedSlotID)
  }
}

#if DEBUG
  #Preview("Exercise section") {
    struct Harness: View {
      @State private var state: ExerciseLogState
      private let now: Date

      init() {
        let now = Date()
        let exercise = ExerciseID()
        let machine = MachineID()
        let key = ProgressionKey(exerciseID: exercise, machineID: machine)
        let lastTime = now.addingTimeInterval(-20 * 86_400)
        let records = [
          PriorSetRecord(weightKg: 100, reps: 10, completedAt: lastTime),
          PriorSetRecord(weightKg: 105, reps: 8, completedAt: lastTime.addingTimeInterval(600)),
        ]
        let snapshot = PriorPerformanceSnapshot(
          entries: [
            key: PriorPerformance(key: key, lastSets: records, heaviestSet: records.last)
          ],
          capturedAt: now
        )
        _state = State(
          initialValue: .build(
            exerciseID: exercise,
            machineID: machine,
            exerciseName: "Leg Press",
            machineName: "Hammer Strength",
            snapshot: snapshot
          )
        )
        self.now = now
      }

      var body: some View {
        ScrollView {
          ExerciseSectionView(
            state: $state,
            unit: .kilograms,
            onLogSet: { slot in
              // Stands in for the store write.
              state.markLogged(slotID: slot.id, setID: SetID())
            },
            onStartRest: { _ in },
            onSelectMachine: {},
            onShowHistory: {},
            lastRest: .seconds(90),
            onMoveDown: {},
            onRemove: {},
            now: now
          )
          .padding()
        }
        .background(Tokens.Color.canvas)
      }
    }
    return Harness()
  }

  /// A card on the canvas, built from source-side sample data: the test target's fixtures are not
  /// visible here. The state is the `@State` seed, so each preview shows one fixed condition.
  private struct ExerciseCardPreview: View {
    enum Machine {
      case unset
      case set(incrementKg: Double?)
      case borrowed
    }

    enum Rest {
      case absent
      case asking
      case lastUsed
    }

    @State private var state: ExerciseLogState
    private let unit: WeightUnit
    private let history: Bool
    private let rest: Rest
    private let menu: Bool
    private let now: Date

    init(
      machine: Machine = .set(incrementKg: 10),
      plannedSets: Int = 3,
      logged: Int = 1,
      unit: WeightUnit = .kilograms,
      history: Bool = true,
      rest: Rest = .absent,
      menu: Bool = false
    ) {
      let now = Date()
      let exercise = ExerciseID()
      let priorMachine = MachineID()
      let machineID: MachineID?
      let machineName: String?
      let incrementKg: Double?
      var priorKeyMachine: MachineID? = priorMachine
      switch machine {
      case .unset:
        machineID = nil
        machineName = nil
        incrementKg = nil
        priorKeyMachine = nil
      case .set(let step):
        machineID = priorMachine
        machineName = "Hammer Strength"
        incrementKg = step
      case .borrowed:
        machineID = MachineID()
        machineName = "Cybex"
        incrementKg = nil
      }
      let key = ProgressionKey(exerciseID: exercise, machineID: priorKeyMachine)
      let lastTime = now.addingTimeInterval(-20 * 86_400)
      let records = [
        PriorSetRecord(weightKg: 100, reps: 10, completedAt: lastTime),
        PriorSetRecord(weightKg: 105, reps: 8, completedAt: lastTime.addingTimeInterval(600)),
        PriorSetRecord(weightKg: 60, reps: 12, completedAt: lastTime.addingTimeInterval(600)),
      ]
      let snapshot = PriorPerformanceSnapshot(
        entries: [key: PriorPerformance(key: key, lastSets: records, heaviestSet: records[1])],
        capturedAt: now
      )
      var built = ExerciseLogState.build(
        exerciseID: exercise,
        machineID: machineID,
        exerciseName: "Leg Press",
        machineName: machineName,
        machineIncrementKg: incrementKg,
        snapshot: snapshot,
        plannedSets: plannedSets
      )
      for index in built.slots.indices.prefix(logged) {
        built.markLogged(slotID: built.slots[index].id, setID: SetID())
      }
      _state = State(initialValue: built)
      self.unit = unit
      self.history = history
      self.rest = rest
      self.menu = menu
      self.now = now
    }

    var body: some View {
      let showHistory: (() -> Void)? = history ? {} : nil
      let startRest: ((Duration) -> Void)? = rest == .absent ? nil : { _ in }
      let moveDown: (() -> Void)? = menu ? {} : nil
      let remove: (() -> Void)? = menu ? {} : nil
      ScrollView {
        ExerciseSectionView(
          state: $state,
          unit: unit,
          onLogSet: { _ in },
          onStartRest: startRest,
          onSelectMachine: {},
          onShowHistory: showHistory,
          lastRest: rest == .lastUsed ? .seconds(90) : nil,
          onMoveDown: moveDown,
          onRemove: remove,
          now: now
        )
        .padding()
      }
      .background(Tokens.Color.canvas)
    }
  }

  #Preview("Exercise card, history link") {
    ExerciseCardPreview(history: true)
  }

  #Preview("Exercise card, inert title") {
    ExerciseCardPreview(history: false)
  }

  #Preview("Exercise card, machine chip unset") {
    ExerciseCardPreview(machine: .unset)
  }

  #Preview("Exercise card, machine chip set") {
    ExerciseCardPreview(machine: .set(incrementKg: nil))
  }

  #Preview("Exercise card, machine chip set with step") {
    ExerciseCardPreview(machine: .set(incrementKg: 10))
  }

  #Preview("Exercise card, machine chip set with step in pounds") {
    ExerciseCardPreview(machine: .set(incrementKg: 10), unit: .pounds)
  }

  #Preview("Exercise card, borrowed history badge") {
    ExerciseCardPreview(machine: .borrowed, logged: 0)
  }

  #Preview("Exercise card, progress with pips") {
    ExerciseCardPreview(plannedSets: 5, logged: 2)
  }

  #Preview("Exercise card, more than eight sets, no pips") {
    ExerciseCardPreview(plannedSets: 10, logged: 2)
  }

  #Preview("Exercise card, progress complete") {
    ExerciseCardPreview(plannedSets: 3, logged: 3)
  }

  #Preview("Exercise card, rest control with last rest") {
    ExerciseCardPreview(rest: .lastUsed)
  }

  #Preview("Exercise card, rest control without last rest") {
    ExerciseCardPreview(rest: .asking)
  }

  #Preview("Exercise card, menu present") {
    ExerciseCardPreview(menu: true)
  }

  #Preview("Exercise card, menu absent") {
    ExerciseCardPreview(menu: false)
  }

  #Preview("Exercise card, accessibility3") {
    ExerciseCardPreview(machine: .borrowed, logged: 0, rest: .lastUsed, menu: true)
      .dynamicTypeSize(.accessibility3)
  }
#endif
