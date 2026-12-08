import HardsetCore
import SwiftUI

/// The rest countdown, and the controls for it.
///
/// The countdown is rendered by `Text(timerInterval:)`, which the system animates from an
/// absolute deadline. That is not a stylistic choice — it is the reason this view has no timer,
/// no `TimelineView`, and no `@State` that ticks. A 1 Hz publisher redrawing the screen is what
/// made the ancestor app re-run its database queries thirty times a second, and a
/// remaining-seconds counter is what makes a timer wrong after backgrounding.
///
/// The paused case cannot use `Text(timerInterval:)` at all: AlarmKit's paused presentation
/// carries only durations and no dates, so there is no deadline to hand SwiftUI. It renders as
/// static text from the frozen remainder instead, which is why `RestTimerState` models paused
/// as a `Duration` rather than as a stopped clock.
///
/// Laid out as one line when the countdown, its caption and four 56 pt controls fit, and as two
/// lines — countdown above, controls below at equal widths — when they do not. Four 56 pt
/// controls with 8 pt gaps reserve 248 pt on their own, so on most phones the second form is the
/// one in use, and the countdown keeps its full size instead of being squeezed into what is left.
///
/// With a chooser (`onChooseNextRest`), the bar also offers the length of the rest after the next
/// set. At ordinary sizes the "Next rest" row and a drag on the bar open the inline choices. At
/// accessibility sizes the button sits beside the countdown and opens a scrollable list of lengths,
/// keeping the pinned bar compact while the chooser is closed.
///
/// At accessibility sizes the movement and set it follows are read aloud. "Paused" remains visible
/// to distinguish a frozen countdown.
public struct RestBarView: View {
  private let state: RestTimerState
  private let metadata: RestMetadata?
  private let referenceDate: Date
  private let nextRest: Duration?
  private let restChoices: [Duration]
  private let onChooseNextRest: ((Duration) -> Void)?
  private let onAdjust: (Duration) -> Void
  private let onPauseResume: () -> Void
  private let onSkip: () -> Void

  @State private var isChoosing = false
  @State private var chosenCount = 0
  /// Set by a rest control just before it acts, so the state that control produces is spoken. A
  /// rest finishing on its own sets no flag and is not spoken here.
  @State private var announcesControlChange = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// - Parameters:
  ///   - nextRest: The length the next rest will have, marked among the choices.
  ///   - restChoices: The lengths offered. Empty, or without `onChooseNextRest`, the bar has no
  ///     chooser.
  ///   - onChooseNextRest: Called with the length the lifter picks.
  ///   - isChoosingInitially: Opens the choices as the bar appears, for a capture or a preview.
  public init(
    state: RestTimerState,
    metadata: RestMetadata? = nil,
    referenceDate: Date = Date(),
    nextRest: Duration? = nil,
    restChoices: [Duration] = [],
    onChooseNextRest: ((Duration) -> Void)? = nil,
    isChoosingInitially: Bool = false,
    onAdjust: @escaping (Duration) -> Void,
    onPauseResume: @escaping () -> Void,
    onSkip: @escaping () -> Void
  ) {
    self.state = state
    self.metadata = metadata
    self.referenceDate = referenceDate
    self.nextRest = nextRest
    self.restChoices = restChoices
    self.onChooseNextRest = onChooseNextRest
    _isChoosing = State(initialValue: isChoosingInitially)
    self.onAdjust = onAdjust
    self.onPauseResume = onPauseResume
    self.onSkip = onSkip
  }

  private var hasChooser: Bool { onChooseNextRest != nil && !restChoices.isEmpty }

  /// Whether the bar uses its compact accessibility layout.
  private var isCompact: Bool { dynamicTypeSize.isAccessibilitySize }

  public var body: some View {
    panel
      .onChange(of: state) { _, new in announceControlChange(to: new) }
  }

  @ViewBuilder private var panel: some View {
    if case .idle = state {
      EmptyView()
    } else {
      VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: Tokens.Spacing.regular) {
            statusRow
            Spacer(minLength: Tokens.Spacing.snug)
            controls
              .fixedSize()
          }
          VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
            statusRow
            controls
          }
        }
        if hasChooser && !isCompact {
          VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
            nextRestButton
            if isChoosing {
              HStack(spacing: Tokens.Spacing.snug) {
                chooserChips
                Spacer(minLength: 0)
              }
              .hardsetArrival()
            }
          }
        }
      }
      // The panel spans the width whatever it holds. Without a key face to expand, its content
      // alone set the width and the bar shrank to hug the countdown, centred, over the list.
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(Tokens.Spacing.regular)
      .hardsetPanel()
      .padding(.horizontal, Tokens.Spacing.regular)
      .padding(.bottom, Tokens.Spacing.snug)
      // The countdown is one element and each control is its own, so a VoiceOver user can hear
      // the time and still reach "Plus 15 seconds" directly. Combining the whole bar made the
      // controls unreachable.
      .accessibilityElement(children: .contain)
      .gesture(chooserDrag)
      .sheet(isPresented: Binding(
        get: { isCompact && hasChooser && isChoosing },
        set: { isChoosing = $0 }
      )) { accessibilityChooser }
      .sensoryFeedback(Tokens.Haptic.selection, trigger: chosenCount)
    }
  }

  // MARK: - Next rest

  private var nextRestButton: some View {
    let inlineChevron = isChoosing ? "chevron.down" : "chevron.up"
    return Button {
      isChoosing.toggle()
    } label: {
      HStack(spacing: Tokens.Spacing.snug) {
        if isCompact {
          VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
            Text("Next rest")
            if let nextRest {
              Text(nextRest.clockString)
                .fixedSize()
            }
          }
          .hardsetText(.caption)
          .fixedSize(horizontal: false, vertical: true)
        } else {
          Text(nextRest.map { "Next rest \($0.clockString)" } ?? "Next rest")
            .hardsetText(.caption)
        }
        Image(systemName: isCompact ? "chevron.right" : inlineChevron)
          .font(Tokens.Text.caption.weight(.semibold))
          .accessibilityHidden(true)
      }
      .frame(
        minWidth: Tokens.minimumTapTarget, maxWidth: .infinity,
        minHeight: Tokens.minimumTapTarget, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(HardsetPressStyle())
    .foregroundStyle(Tokens.Color.chalkDim)
    .accessibilityLabel(
      nextRest.map { "Next rest, \(ExerciseSectionView.spoken($0))" } ?? "Choose the next rest")
    .accessibilityHint(
      !isCompact && isChoosing ? "Hides the lengths" : "Shows the lengths to choose from")
  }

  private var accessibilityChooser: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
        Text("Next rest")
          .hardsetText(.title)
          .foregroundStyle(Tokens.Color.chalk)
          .accessibilityAddTraits(.isHeader)
        chooserChips
        Button("Cancel") { isChoosing = false }
          .hardsetText(.label)
          .foregroundStyle(Tokens.Color.chalk)
          .buttonStyle(InlineControlStyle(alignment: .center, fullWidth: true))
      }
      .padding(Tokens.Spacing.loose)
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Tokens.Color.canvas)
    .hardsetSheet()
  }

  /// The lengths on offer, as figures in a row. The next rest's length is `chalk` with a rule
  /// under it, the others `chalkDim`, so the choice is carried by weight and a mark and no hue: the
  /// rest bar has no accent, because the screen has one and it is the next set's check.
  @ViewBuilder private var chooserChips: some View {
    ForEach(restChoices, id: \.self) { duration in
      let isSelected = duration == nextRest
      Button {
        chosenCount += 1
        onChooseNextRest?(duration)
        isChoosing = false
      } label: {
        Text(duration.clockString)
          .font(Tokens.Text.figure)
          .foregroundStyle(isSelected ? Tokens.Color.chalk : Tokens.Color.chalkDim)
          .lineLimit(1)
          .frame(minWidth: Tokens.minimumTapTarget)
          .overlay(alignment: .bottom) {
            if isSelected {
              Rectangle()
                .fill(Tokens.Color.chalk)
                .frame(height: Tokens.Stroke.selected)
                .offset(y: Tokens.Spacing.tight)
                .accessibilityHidden(true)
            }
          }
      }
      .buttonStyle(
        InlineControlStyle(
          minHeight: Tokens.minimumTapTarget, alignment: .center,
          fullWidth: isCompact)
      )
      .accessibilityAddTraits(isSelected ? [.isSelected] : [])
      .accessibilityLabel(ExerciseSectionView.spoken(duration))
    }
  }

  /// A drag up on the bar opens the choices and a drag down closes them. The row above is the same
  /// control for anyone who does not drag.
  private var chooserDrag: some Gesture {
    DragGesture(minimumDistance: 16).onEnded { value in
      guard hasChooser && !isCompact else { return }
      if value.translation.height < -24 {
        isChoosing = true
      } else if value.translation.height > 24 {
        isChoosing = false
      }
    }
  }

  @ViewBuilder private var statusRow: some View {
    if isCompact && hasChooser {
      HStack(spacing: Tokens.Spacing.regular) {
        status
        nextRestButton
      }
    } else {
      status
    }
  }

  /// The countdown and what it is resting after. Side by side at ordinary sizes; at accessibility
  /// sizes the words drop under the figure, because the 64 pt countdown grows with Dynamic Type up
  /// to its cap and would leave "Chest press, set 2" a sliver of the bar to wrap in. There the words
  /// go altogether while the rest runs, and only "Paused" stays (see the type's note).
  private var status: some View {
    let layout =
      isCompact
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.snug))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Tokens.Spacing.regular))
    return layout {
      countdown
      if !isCompact || !state.isRunning {
        VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
          Text(state.isRunning ? "Resting" : "Paused")
            .font(Tokens.Text.sectionHeader)
            .foregroundStyle(Tokens.Color.chalkDim)
          if let metadata, !isCompact {
            Text(metadata.barContext)
              .hardsetText(.caption)
              .foregroundStyle(Tokens.Color.chalkDim)
              .lineLimit(2)
          }
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(spokenLabel)
  }

  /// The countdown, in `chalk` whether it runs or is paused: the paused state is carried by the
  /// word "Paused" and the play key, never by a dimmer colour. It is drawn straight on the panel,
  /// with no tile or texture behind it: at 64 pt it is the largest figure on the live session and
  /// needs nothing to stand on. A countdown is the clock's own measurement of a deadline the
  /// lifter chose, so it is one of the figures that earns the size.
  @ViewBuilder private var countdown: some View {
    switch state {
    case .idle:
      EmptyView()
    case .running(let endsAt):
      // System-rendered from the deadline. Costs zero updates and survives backgrounding,
      // because there is nothing of ours to keep running.
      Text(timerInterval: referenceDate...max(endsAt, referenceDate), countsDown: true)
        .hardsetText(.countdown)
        .foregroundStyle(Tokens.Color.chalk)
        .lineLimit(1)
        .fixedSize()
    case .paused(let remaining):
      Text(remaining.clockString)
        .hardsetText(.countdown)
        .foregroundStyle(Tokens.Color.chalk)
        .lineLimit(1)
        .fixedSize()
    }
  }

  /// The ±15 labels begin with what the keys show, "−15" read as "Minus 15", so a Voice Control
  /// user can say what they see; the older "Subtract 15 seconds" still answers.
  private var controls: some View {
    HStack(spacing: Tokens.Spacing.snug) {
      control(
        title: "−15",
        systemImage: nil,
        accessibilityLabel: "Minus 15 seconds",
        inputLabels: ["Minus 15", "Subtract 15 seconds"]
      ) {
        announcesControlChange = true
        onAdjust(.seconds(-15))
      }
      control(
        title: "+15",
        systemImage: nil,
        accessibilityLabel: "Plus 15 seconds",
        inputLabels: ["Plus 15", "Add 15 seconds"]
      ) {
        announcesControlChange = true
        onAdjust(.seconds(15))
      }
      control(
        title: nil,
        systemImage: state.isRunning ? "pause.fill" : "play.fill",
        accessibilityLabel: state.isRunning ? "Pause rest" : "Resume rest",
        action: {
          announcesControlChange = true
          onPauseResume()
        }
      )
      control(
        title: nil,
        systemImage: "forward.end.fill",
        accessibilityLabel: "Skip rest",
        action: {
          announcesControlChange = true
          onSkip()
        }
      )
    }
  }

  /// A rest control: a figure or a symbol in a 56 pt region, with no key face. Four of them share
  /// the bar's width, so each is wide enough that the whole region is the target.
  private func control(
    title: String?,
    systemImage: String?,
    accessibilityLabel: String,
    inputLabels: [String] = [],
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Group {
        if let title {
          Text(title)
            .font(Tokens.Text.figure)
        } else if let systemImage {
          Image(systemName: systemImage)
            .font(Tokens.Text.headline)
        }
      }
      .foregroundStyle(Tokens.Color.chalk)
      .frame(minWidth: Tokens.loggerTapTarget)
    }
    // Equal columns across the bar, as the key faces were: a control with no face still owns its
    // share of the width, so the four of them spread instead of bunching under the countdown.
    .buttonStyle(
      InlineControlStyle(minHeight: Tokens.loggerTapTarget, alignment: .center, fullWidth: true)
    )
    .accessibilityLabel(accessibilityLabel)
    .accessibilityInputLabels(inputLabels.isEmpty ? [accessibilityLabel] : inputLabels)
  }

  /// Speaks what a rest control did: the new time after +15 or −15, and the pause or resume. The
  /// countdown is a system timer that VoiceOver does not announce as it moves, so without this a
  /// lifter who pressed +15 hears nothing to confirm it.
  ///
  /// A control that ends the rest, Skip or a −15 that reaches zero, is not spoken here. The screen
  /// removes this bar in the same update that makes the state idle, so this observer never runs for
  /// it; the screen that hosts the bar speaks it instead (`RestSpeechCopy`).
  private func announceControlChange(to new: RestTimerState) {
    guard announcesControlChange else { return }
    announcesControlChange = false
    let message: String
    switch new {
    case .idle:
      return
    case .running(let endsAt):
      let left = Duration.seconds(max(0, endsAt.timeIntervalSinceNow))
      message = "Resting, \(ExerciseSectionView.spoken(left)) remaining"
    case .paused(let remaining):
      message = "Rest paused, \(ExerciseSectionView.spoken(remaining)) remaining"
    }
    AccessibilityNotification.Announcement(message).post()
  }

  /// What VoiceOver reads for the countdown.
  ///
  /// The running case embeds the same system-rendered timer as the visible countdown. Nothing
  /// re-renders this view while a rest runs, so a time computed here would be the time left when
  /// the bar was drawn, read back unchanged a minute later. The paused remainder is frozen, so a
  /// fixed string is already correct.
  private var spokenLabel: Text {
    let after = metadata.map { ", \($0.spokenContext)" } ?? ""
    switch state {
    case .idle:
      return Text(verbatim: "Not resting")
    case .running(let endsAt):
      let left = Text(timerInterval: referenceDate...max(endsAt, referenceDate), countsDown: true)
      return Text("Resting, \(left) remaining\(after)")
    case .paused(let remaining):
      return Text(
        verbatim: "Rest paused, \(ExerciseSectionView.spoken(remaining)) remaining\(after)")
    }
  }

}

#if DEBUG
  #Preview("Rest bar") {
    VStack(spacing: Tokens.Spacing.loose) {
      RestBarView(
        state: .running(endsAt: Date().addingTimeInterval(96)),
        metadata: RestMetadata(
          exerciseName: "Leg Press", setOrdinal: 2, plannedSets: 4,
          machineName: "Hammer Strength"
        ),
        onAdjust: { _ in }, onPauseResume: {}, onSkip: {}
      )
      RestBarView(
        state: .paused(remaining: .seconds(75)),
        metadata: RestMetadata(exerciseName: "Leg Press", setOrdinal: 2, plannedSets: 4),
        onAdjust: { _ in }, onPauseResume: {}, onSkip: {}
      )
    }
    .padding(.vertical)
    .background(Tokens.Color.canvas)
  }

  private func previewRestBar(paused: Bool = true, withMetadata: Bool = true) -> some View {
    RestBarView(
      state: paused
        ? .paused(remaining: .seconds(96)) : .running(endsAt: Date().addingTimeInterval(96)),
      metadata: withMetadata
        ? RestMetadata(
          exerciseName: "Leg Press", setOrdinal: 2, plannedSets: 4, machineName: "Hammer Strength")
        : nil,
      onAdjust: { _ in }, onPauseResume: {}, onSkip: {}
    )
  }

  #Preview("Rest bar, paused at 402 pt with metadata (two lines)") {
    previewRestBar()
      .frame(width: 402)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }

  #Preview("Rest bar, paused at 402 pt without metadata") {
    previewRestBar(withMetadata: false)
      .frame(width: 402)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }

  #Preview("Rest bar, paused at 440 pt with metadata") {
    previewRestBar()
      .frame(width: 440)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }

  #Preview("Rest bar, paused at 440 pt without metadata") {
    previewRestBar(withMetadata: false)
      .frame(width: 440)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }

  #Preview("Rest bar, paused at accessibility3") {
    previewRestBar()
      .frame(width: 402)
      .environment(\.dynamicTypeSize, .accessibility3)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }

  #Preview("Rest bar, running at 440 pt") {
    previewRestBar(paused: false)
      .frame(width: 440)
      .padding(.vertical)
      .background(Tokens.Color.canvas)
  }
#endif
