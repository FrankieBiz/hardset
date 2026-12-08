import SwiftUI

/// A tactile, high-density selection row for gym-floor interaction.
///
/// Used across machine and gym selection. Enforces the 56 pt logger tap target, the card surface
/// (a fill step, no border), clear hierarchy, and accessible traits. Selected rows take the
/// plate blue ring and tint, and the indicator on the right swaps an empty ring for a filled check,
/// so the choice is carried by shape as well as colour.
public struct SelectionRow: View {
  private let title: String
  private let subtitle: String?
  private let badge: String?
  private let leadingIcon: String?
  private let isSelected: Bool
  private let action: () -> Void

  public init(
    title: String,
    subtitle: String? = nil,
    badge: String? = nil,
    leadingIcon: String? = nil,
    isSelected: Bool = false,
    action: @escaping () -> Void
  ) {
    self.title = title
    self.subtitle = subtitle
    self.badge = badge
    self.leadingIcon = leadingIcon
    self.isSelected = isSelected
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      SelectionRowLabel(
        title: title, subtitle: visibleSubtitle, badge: visibleBadge, leadingIcon: leadingIcon,
        isSelected: isSelected)
    }
    .buttonStyle(SelectionCardButtonStyle(isSelected: isSelected))
    .accessibilityElement(children: .combine)
    .accessibilityLabel(spokenLabel)
    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
  }

  private var visibleSubtitle: String? {
    guard let subtitle, !subtitle.isEmpty else { return nil }
    return subtitle
  }

  private var visibleBadge: String? {
    guard let badge, !badge.isEmpty else { return nil }
    return badge
  }

  /// The selected state is spoken by the `.isSelected` trait, so it is not repeated here.
  private var spokenLabel: String {
    var parts = [title]
    if let visibleSubtitle { parts.append(visibleSubtitle) }
    if let visibleBadge { parts.append(visibleBadge) }
    return parts.joined(separator: ", ")
  }
}

// MARK: - Row label

/// The content of a selection row: the optional leading icon, the title block, the tag and the
/// indicator, inside the 56 pt frame. Internal so the selection catalogue can draw a row's label on
/// a pressed card face, because a `ButtonStyle` cannot be forced pressed in a render.
///
/// Takes the subtitle and badge already trimmed of empty strings, so `nil` is the only way a line
/// is absent.
struct SelectionRowLabel: View {
  let title: String
  let subtitle: String?
  let badge: String?
  let leadingIcon: String?
  let isSelected: Bool

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    Group {
      if stacksTag {
        // At accessibility sizes the icon and the selection mark share a line above the words, and
        // the title, subtitle and tag take the row's whole width. Beside both marks, a gym name such
        // as "Iron Temple Strength and Conditioning" broke across five lines, one of them mid-word.
        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          HStack(alignment: .center, spacing: Tokens.Spacing.regular) {
            if let leadingIcon {
              SelectionIconSquare(systemImage: leadingIcon, isSelected: isSelected)
            }
            Spacer(minLength: 0)
            SelectionIndicator(isSelected: isSelected)
          }
          textBlock
        }
      } else {
        HStack(alignment: .center, spacing: Tokens.Spacing.regular) {
          if let leadingIcon {
            SelectionIconSquare(systemImage: leadingIcon, isSelected: isSelected)
          }

          textBlock

          if let badge {
            HardsetTag(badge)
          }

          SelectionIndicator(isSelected: isSelected)
        }
      }
    }
    .padding(.horizontal, Tokens.Spacing.regular)
    .padding(.vertical, Tokens.Spacing.snug)
    // Inside the label, so the 56 pt frame and the tappable shape are the same rectangle.
    .frame(maxWidth: .infinity, minHeight: Tokens.loggerTapTarget, alignment: .leading)
    .contentShape(Tokens.Shape.control)
  }

  private var textBlock: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
      // No colour of its own: the card face sets `chalk`, or `disabledForeground` when disabled.
      Text(title)
        .font(Tokens.Text.headline)

      if let subtitle {
        Text(subtitle)
          .font(Tokens.Text.provenance)
          .foregroundStyle(Tokens.Color.chalkDim)
      }

      // At accessibility text sizes the tag moves under the title instead of squeezing it
      // into a column one word wide.
      if stacksTag, let badge {
        HardsetTag(badge)
          .padding(.top, Tokens.Spacing.tight)
      }
    }
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var stacksTag: Bool { dynamicTypeSize.isAccessibilitySize }
}

// MARK: - Shared picker parts

// Internal rather than private: the exercise, machine and gym pickers draw the same card, tag and
// indicator, and a second copy of each would drift the first time one of them was adjusted.

/// The press and selection treatment for a tappable card in a picker.
///
/// Draws the card itself, so the pressed fill can sit between the card and its content, and the
/// selected ring stays on top of both. Pressed rows scale to 0.97 and take the pressed fill; with
/// Reduce Motion on, only the fill changes. A disabled row is not faded: it keeps the plain card,
/// drops the selected ring and tint, and its words step down to `disabledForeground`.
struct SelectionCardButtonStyle: ButtonStyle {
  let isSelected: Bool
  var cornerRadius: CGFloat = Tokens.Radius.control

  func makeBody(configuration: Configuration) -> some View {
    SelectionCardBody(
      configuration: configuration, isSelected: isSelected, cornerRadius: cornerRadius
    )
  }
}

private struct SelectionCardBody: View {
  let configuration: ButtonStyleConfiguration
  let isSelected: Bool
  let cornerRadius: CGFloat

  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    SelectionCardFace(
      isSelected: isSelected, isPressed: configuration.isPressed, isEnabled: isEnabled,
      cornerRadius: cornerRadius
    ) {
      configuration.label
    }
    .animation(
      Tokens.Motion.adaptive(Tokens.Motion.press, reduceMotion: reduceMotion),
      value: configuration.isPressed
    )
  }
}

/// A selection card in a given state: the card, its pressed fill, the selected ring, the 0.97 sink
/// and the disabled face. `SelectionCardButtonStyle` draws every live card with it, and the
/// selection catalogue draws its pressed and disabled samples with it, because a `ButtonStyle`
/// cannot be forced pressed in a render. The animation stays in the style, since it is motion
/// rather than a face.
///
/// The pressed fill is the one `if` and it sits inside a background, so the label keeps its view
/// identity across a press. The scale is dropped under Reduce Motion, which leaves only the fill.
///
/// Disabled, the card is the neutral unselected face, with no ring, no `plateBlueSurface` and no
/// blue check, and the label's words take `disabledForeground` (the `chalkDim` values, 7:1 on
/// `steel`), as a disabled button does. The 40% fade it replaced left the title at about 2:1. The
/// face sets the label's base colour and disables the label's environment, so a title that does not
/// name its own colour, the selection mark and the icon all follow the state, in a live row and in
/// the catalogue's forced sample alike.
struct SelectionCardFace<Label: View>: View {
  private let isSelected: Bool
  private let isPressed: Bool
  private let isEnabled: Bool
  private let cornerRadius: CGFloat
  private let label: Label

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(
    isSelected: Bool,
    isPressed: Bool,
    isEnabled: Bool,
    cornerRadius: CGFloat,
    @ViewBuilder label: () -> Label
  ) {
    self.isSelected = isSelected
    self.isPressed = isPressed
    self.isEnabled = isEnabled
    self.cornerRadius = cornerRadius
    self.label = label()
  }

  var body: some View {
    label
      .foregroundStyle(isEnabled ? Tokens.Color.chalk : Tokens.Color.disabledForeground)
      .disabled(!isEnabled)
      .background {
        if isPressed {
          Tokens.Shape.rounded(cornerRadius)
            .fill(Tokens.Color.steelPressed)
        }
      }
      .hardsetCard(selected: isSelected && isEnabled, cornerRadius: cornerRadius)
      .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
  }
}

/// The ring-or-check at the end of a choice.
///
/// Both symbols are always laid out and only their opacity and scale change, so selecting a row
/// never shifts its text. With Reduce Motion on the swap is immediate.
struct SelectionIndicator: View {
  let isSelected: Bool

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    ZStack {
      Image(systemName: "circle")
        .foregroundStyle(Tokens.Color.controlEdge)
        .opacity(isSelected ? 0 : 1)
      // A disabled choice carries no blue, as a disabled button does; the check still says it.
      Image(systemName: "checkmark.circle.fill")
        .foregroundStyle(isEnabled ? Tokens.Color.plateBlue : Tokens.Color.disabledForeground)
        .opacity(isSelected ? 1 : 0)
        .scaleEffect(isSelected || reduceMotion ? 1 : 0.6)
    }
    .font(Tokens.Text.title)
    .animation(
      Tokens.Motion.adaptive(Tokens.Motion.state, reduceMotion: reduceMotion),
      value: isSelected
    )
    .accessibilityHidden(true)
  }
}

extension View {
  /// The one way out of a selection sheet that does not choose anything.
  ///
  /// Tapping a row is the confirmation in every picker, so a picker has no confirm button: only
  /// "Cancel", in the cancellation position. Drawn here rather than by each caller, because three
  /// callers drew three conventions ("Done" on the cancel side, "Done" on the confirm side, and
  /// "Cancel"). Nothing is added when `onCancel` is `nil`, so a caller that still draws its own
  /// toolbar does not get a second button.
  func pickerCancelAction(_ onCancel: (() -> Void)?) -> some View {
    modifier(PickerCancelAction(onCancel: onCancel))
  }
}

private struct PickerCancelAction: ViewModifier {
  let onCancel: (() -> Void)?

  @ViewBuilder
  func body(content: Content) -> some View {
    if let onCancel {
      content.toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", action: onCancel)
            .hardsetToolbarAction()
        }
      }
    } else {
      content
    }
  }
}

/// A row's leading symbol, set in a small raised square so it reads as an icon rather than text.
private struct SelectionIconSquare: View {
  let systemImage: String
  let isSelected: Bool

  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Image(systemName: systemImage)
      .font(Tokens.Text.headline)
      .foregroundStyle(
        isSelected && isEnabled ? Tokens.Color.plateBlue : Tokens.Color.chalkDim)
      // A minimum rather than a fixed size, so the square grows with the symbol at large text.
      .frame(
        minWidth: Tokens.minimumTapTarget - Tokens.Spacing.snug,
        minHeight: Tokens.minimumTapTarget - Tokens.Spacing.snug
      )
      .background(
        Tokens.Color.steelRaised,
        in: Tokens.Shape.control
      )
      .accessibilityHidden(true)
  }
}

#if DEBUG
  #Preview("Selection row") {
    ScrollView {
      VStack(spacing: Tokens.Spacing.snug) {
        SelectionRow(
          title: "Hammer Strength Leg Press",
          subtitle: "moves in 10 kg steps",
          badge: "Recent",
          isSelected: true,
          action: {}
        )

        SelectionRow(
          title: "Cybex Leg Press",
          subtitle: "moves in 5 kg steps",
          isSelected: false,
          action: {}
        )

        SelectionRow(
          title: "Metroflex Gym",
          leadingIcon: "mappin.and.ellipse",
          isSelected: true,
          action: {}
        )

        SelectionRow(
          title: "Not recorded",
          subtitle: "History is kept for the movement, not a machine",
          leadingIcon: "slash.circle",
          isSelected: false,
          action: {}
        )

        SelectionRow(
          title: "The plate-loaded hack squat by the window, second from the end",
          badge: "Plate loaded",
          action: {}
        )
      }
      .padding(Tokens.Spacing.loose)
    }
    .background(Tokens.Color.canvas)
  }
#endif
