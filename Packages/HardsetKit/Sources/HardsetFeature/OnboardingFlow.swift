import HardsetCore
import HardsetStore
import HardsetUI
import SwiftUI

/// The first launch as one horizontal pager: Welcome, three pitch pages, then Setup.
///
/// All of its state is in `OnboardingModel`, which the pager's selection is bound to, so a swipe and
/// a button press are the same change. "Skip" is a visible control from the second page on and
/// always lands on Setup; the welcome bar owns horizontal drags inside its own region, so a swipe
/// there loads a plate and a swipe anywhere else turns the page.
@MainActor
public struct OnboardingFlow: View {
  @State private var model: OnboardingModel
  @Binding private var useImperial: Bool
  private let onFinish: (GymID?) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var progressNamespace

  /// - Parameters:
  ///   - useImperial: The app's stored unit preference. Setup edits it in place.
  ///   - startingPage: The page shown first, for a capture.
  ///   - onFinish: Called with the gym Setup settled on, or `nil` when none was named, once the
  ///     lifter has finished or skipped to the end.
  public init(
    gyms: GymStore, useImperial: Binding<Bool>,
    startingPage: OnboardingModel.Page = .welcome, onFinish: @escaping (GymID?) -> Void
  ) {
    _model = State(
      initialValue: OnboardingModel(gyms: gyms, startingPage: startingPage))
    _useImperial = useImperial
    self.onFinish = onFinish
  }

  private var unit: WeightUnit { useImperial ? .pounds : .kilograms }

  public var body: some View {
    VStack(spacing: 0) {
      topBar
      pager
      footer
    }
    .background(Tokens.Color.canvas.ignoresSafeArea())
  }

  // MARK: - Chrome

  /// The page style of `TabView` is an iOS control; the macOS host build, which only compiles the
  /// package, shows the current page without swiping.
  @ViewBuilder private var pager: some View {
    #if os(iOS)
      TabView(selection: $model.page) {
        ForEach(model.pages, id: \.self) { page in
          content(for: page).tag(page)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
    #else
      content(for: model.page)
    #endif
  }

  /// A fixed-height row, so the pages do not jump when "Skip" arrives on the second page.
  private var topBar: some View {
    HStack {
      Spacer()
      if model.canSkip {
        Button("Skip") { model.skip() }
          .buttonStyle(HardsetButtonStyle(.quiet, fullWidth: false))
          .transition(.opacity)
      }
    }
    .padding(.horizontal, Tokens.Spacing.loose)
    .frame(minHeight: Tokens.minimumTapTarget)
    .animation(Tokens.Motion.adaptive(Tokens.Motion.reveal, reduceMotion: reduceMotion), value: model.canSkip)
  }

  @ViewBuilder private var footer: some View {
    switch model.page {
    case .welcome:
      footerButton("Start")
    case .pitchSetRow, .pitchEstimate, .pitchRest:
      VStack(spacing: Tokens.Spacing.regular) {
        PitchProgress(
          index: model.page.rawValue - OnboardingModel.Page.pitchSetRow.rawValue, count: 3,
          namespace: progressNamespace)
        footerButton("Next")
      }
    case .setup:
      EmptyView()
    }
  }

  private func footerButton(_ title: String) -> some View {
    Button(title) {
      withAnimation(Tokens.Motion.adaptive(Tokens.Motion.state, reduceMotion: reduceMotion)) {
        model.next()
      }
    }
    .buttonStyle(HardsetButtonStyle(.primary, size: .logger))
    .padding(.horizontal, Tokens.Spacing.loose)
    .padding(.vertical, Tokens.Spacing.regular)
  }

  // MARK: - Pages

  @ViewBuilder private func content(for page: OnboardingModel.Page) -> some View {
    switch page {
    case .welcome: WelcomePage(unit: unit)
    case .pitchSetRow: PitchSetRowPage(unit: unit)
    case .pitchEstimate: PitchEstimatePage(unit: unit)
    case .pitchRest: PitchRestPage()
    case .setup:
      SetupPage(model: model, useImperial: $useImperial) {
        onFinish(model.chosenGymID)
      }
    }
  }
}

/// The first page: the wordmark, the one-line promise, and the bar the lifter loads, with a quiet
/// invitation under the promise that changes once they have loaded a plate themselves.
///
/// The promise is `title` in `chalk`, a step under the `display` wordmark, so the page reads as a
/// name and then what it is for; it used to be `label` in `chalkDim`, the same weight as the line
/// that tells the lifter what to do, and the two competed. The invitation is `provenance` in
/// `chalkDim`, the words the bar's VoiceOver hint already says, so a sighted lifter learns the
/// plates are there to be tapped too.
@MainActor
private struct WelcomePage: View {
  let unit: WeightUnit
  @State private var hasLoaded = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  /// At accessibility sizes the wordmark, the line and the bar are taller than the page, and the
  /// bar's spacer has nothing to give, so the page scrolls. The page keeps its full height when it
  /// fits, so the spacer still sets the bar low and the plates keep their drag at ordinary sizes.
  var body: some View {
    if dynamicTypeSize.isAccessibilitySize {
      GeometryReader { proxy in
        ScrollView {
          page.frame(minHeight: proxy.size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
    } else {
      page
    }
  }

  private var page: some View {
    VStack(spacing: Tokens.Spacing.block) {
      VStack(spacing: Tokens.Spacing.snug) {
        Text("Hardset")
          .hardsetText(.display)
          .foregroundStyle(Tokens.Color.chalk)
          .accessibilityAddTraits(.isHeader)
        Text("A calibrated log for the lifts you actually do.")
          .hardsetText(.title)
          .foregroundStyle(Tokens.Color.chalk)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Text(hasLoaded ? "That’s a set logged in one tap." : "Tap a plate to load the bar.")
          .hardsetText(.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .contentTransition(.opacity)
          .animation(Tokens.Motion.adaptive(Tokens.Motion.reveal, reduceMotion: reduceMotion), value: hasLoaded)
      }
      .padding(.top, Tokens.Spacing.block)
      WelcomeBarView(unit: unit, onLifterLoaded: { hasLoaded = true })
      Spacer(minLength: 0)
    }
    .padding(.horizontal, Tokens.Spacing.loose)
  }
}

/// Three short segments above the pitch pages' button. The active one is plate blue and slides to
/// the next on `Motion.state`; a `matchedGeometryEffect` moves one shape between segments inside
/// this row and never changes its layout.
///
/// It is a gauge, not a control: nothing happens when a segment is touched, and the page turns
/// through Next, Skip or a swipe of the pager. So assistive technology is offered a progress indicator with a label and
/// a value, "Introduction", "Page 1 of 3", and no action and no adjustable trait. Exposed as a bare
/// labelled node it had no role at all, and the accessibility audit read that 4 pt node as a target
/// too small to hit. The audit still reports the frame of this node, which is a false positive for
/// a gauge with nothing to hit.
///
/// The inactive segments are required information, since they say how much of the introduction is
/// left, so they are `gaugeTrack` and not the decorative `hairline` (ruling D22): 3:1 or more on
/// `canvas` in every appearance, with the active segment still the stronger of the two.
struct PitchProgress: View {
  /// What the gauge measures. A gauge's label names it; where it stands is its value.
  static let accessibilityLabel = "Introduction"
  static let accessibilityIdentifier = "pitch-progress"

  /// Where the lifter is, in the words the page count is read in: "Page 1 of 3".
  static func accessibilityValue(index: Int, count: Int) -> String {
    "Page \(index + 1) of \(count)"
  }

  let index: Int
  let count: Int
  let namespace: Namespace.ID
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: Tokens.Spacing.snug) {
      ForEach(0..<count, id: \.self) { position in
        ZStack {
          Rectangle().fill(Tokens.Color.gaugeTrack)
          if position == index {
            Rectangle()
              .fill(Tokens.Color.plateBlue)
              .matchedGeometryEffect(id: "pitchProgress", in: namespace)
          }
        }
        .frame(width: 28, height: 4)
      }
    }
    .animation(Tokens.Motion.adaptive(Tokens.Motion.state, reduceMotion: reduceMotion), value: index)
    .accessibilityRepresentation {
      ProgressView(value: Double(index + 1), total: Double(count)) {
        Text(Self.accessibilityLabel)
      }
      .accessibilityValue(Self.accessibilityValue(index: index, count: count))
    }
    .accessibilityIdentifier(Self.accessibilityIdentifier)
  }
}
