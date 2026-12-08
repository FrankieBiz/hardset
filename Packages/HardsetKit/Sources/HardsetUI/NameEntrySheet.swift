import SwiftUI

/// Asks for a single name and hands it back as an argument.
///
/// This exists because the obvious version — a `TextField` inside `.alert` bound to the parent's
/// `@State` — silently did not work: the field showed the typed text, the confirm button fired, and
/// the parent read an empty string, so nothing was ever created. Whatever the precise cause, the
/// shape is the problem: the action reads state it does not own, across a presentation boundary.
///
/// Here the text is owned by this view and delivered as a parameter, so there is no cross-boundary
/// read to get wrong. It also affords what an alert cannot: the confirm button is disabled until
/// there is something to save, and the keyboard is up on appear.
///
/// Laid out by hand rather than as a stock `Form`: one field in the same outline as the search
/// field, the note under it, and the confirm action as a full-width 56 pt button in the content,
/// where a thumb reaches it, instead of a small word in the navigation bar.
///
/// When saving fails, the caller keeps the sheet up and passes the reason in: it appears above the
/// field, and the name typed is still in it, so trying again is one tap rather than a retype.
public struct NameEntrySheet: View {
  private let title: String
  private let prompt: String
  private let footnote: String?
  private let confirmLabel: String
  private let errorMessage: String?
  private let onConfirm: (String) -> Void
  private let onCancel: () -> Void

  @State private var name: String
  @FocusState private var isFocused: Bool

  /// - Parameter initialName: Seeds the field, for a caller that reopens the sheet on a name the
  ///   lifter already typed. Empty by default, which leaves the confirm button disabled.
  public init(
    title: String,
    prompt: String,
    footnote: String? = nil,
    confirmLabel: String = "Add",
    errorMessage: String? = nil,
    initialName: String = "",
    onConfirm: @escaping (String) -> Void,
    onCancel: @escaping () -> Void
  ) {
    self.title = title
    self.prompt = prompt
    self.footnote = footnote
    self.confirmLabel = confirmLabel
    self.errorMessage = errorMessage
    self._name = State(initialValue: initialName)
    self.onConfirm = onConfirm
    self.onCancel = onCancel
  }

  private var trimmed: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Tokens.Spacing.loose) {
          if let errorMessage, !errorMessage.isEmpty {
            HardsetBanner(.error, message: errorMessage)
              .hardsetArrival()
          }

          VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
            nameField

            if let footnote, !footnote.isEmpty {
              Text(footnote)
                .hardsetText(.caption)
                .foregroundStyle(Tokens.Color.chalkDim)
                .fixedSize(horizontal: false, vertical: true)
            }
          }

          Button(action: confirm) {
            Text(confirmLabel)
          }
          .buttonStyle(HardsetButtonStyle(.primary, size: .logger))
          // Nothing to save is not an error worth explaining; the button simply waits.
          .disabled(trimmed.isEmpty)
        }
        .padding(.horizontal, Tokens.Spacing.loose)
        .padding(.top, Tokens.Spacing.loose)
        .padding(.bottom, Tokens.Spacing.section)
      }
      .scrollBounceBehavior(.basedOnSize)
      .background(Tokens.Color.canvas)
      .hardsetNavigationTitle(title)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", action: onCancel)
            .hardsetToolbarAction()
        }
      }
      .onAppear { isFocused = true }
      // The sheet staying up is the only other sign that saving failed, so VoiceOver says why.
      .onChange(of: errorMessage) { _, message in
        guard let message, !message.isEmpty else { return }
        AccessibilityNotification.Announcement(message).post()
      }
    }
    // Full height, not half: with the keyboard up, a half sheet left too little room for the field
    // and the confirm button, which is what the lifter is looking at.
    .presentationDetents([.large])
    // A brushed swipe must not throw away a typed name. Cancel stays the explicit way out, and an
    // empty field can still be swiped away, because there is nothing to lose.
    .interactiveDismissDisabled(!trimmed.isEmpty)
  }

  private var nameField: some View {
    TextField(text: $name, prompt: Text(prompt).foregroundStyle(Tokens.Color.chalkDim)) {
      Text(prompt)
    }
    .font(Tokens.Text.label)
    .foregroundStyle(Tokens.Color.chalk)
    .tint(Tokens.Color.plateBlue)
    .focused($isFocused)
    .hardsetNameInput()
    .submitLabel(.done)
    .onSubmit(confirm)
    .padding(.horizontal, Tokens.Spacing.regular)
    .padding(.vertical, Tokens.Spacing.snug)
    .frame(maxWidth: .infinity, minHeight: Tokens.loggerTapTarget, alignment: .leading)
    .entryFieldChrome(isFocused: isFocused)
    .onTapGesture { isFocused = true }
  }

  private func confirm() {
    guard !trimmed.isEmpty else {
      // Return on an empty field: keep the keyboard up beside the field still waiting for a name,
      // instead of closing it next to a disabled button. Deferred one turn, because the field
      // resigns focus after its submit action runs.
      Task { isFocused = true }
      return
    }
    onConfirm(trimmed)
  }
}

public extension View {
  /// Input traits for a proper name: a gym, a machine, a brand.
  ///
  /// Each word capitalised, because these are names ("Hammer Strength", not "Hammer strength"),
  /// and no autocorrection, because Return accepts a pending correction and brands such as
  /// Panatta or Cybex are exactly the words a dictionary rewrites.
  func hardsetNameInput() -> some View {
    #if os(iOS)
      return self.textInputAutocapitalization(.words).autocorrectionDisabled()
    #else
      return self.autocorrectionDisabled()
    #endif
  }

  /// The outline every text entry field wears, for fields drawn outside this module: the raised
  /// fill, the measured control border, and the 2 pt accent ring while focused.
  func hardsetEntryField(isFocused: Bool) -> some View {
    entryFieldChrome(isFocused: isFocused)
  }
}

#if DEBUG
  #Preview("Name entry") {
    NameEntrySheet(
      title: "Add a machine",
      prompt: "Name or brand",
      footnote: "Whatever you'd recognise it by.",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, save failed") {
    NameEntrySheet(
      title: "Add a gym",
      prompt: "Name",
      footnote: "Machines are recorded per gym, so this is what groups them.",
      errorMessage: "“Iron Temple” could not be saved. Try again.",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, no footnote") {
    NameEntrySheet(
      title: "Add a gym",
      prompt: "Name",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, long error") {
    NameEntrySheet(
      title: "Add a gym",
      prompt: "Name",
      footnote: "Machines are recorded per gym, so this is what groups them.",
      errorMessage:
        "“Iron Temple Strength and Conditioning” could not be saved because the database is "
        + "busy or full. Nothing was lost; the name is still in the field. Try again.",
      initialName: "Iron Temple Strength and Conditioning",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, typed name") {
    NameEntrySheet(
      title: "Add a gym",
      prompt: "Name",
      footnote: "Machines are recorded per gym, so this is what groups them.",
      initialName: "Equinox Hudson Yards",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, disabled confirm") {
    NameEntrySheet(
      title: "Add a gym",
      prompt: "Name",
      initialName: "   ",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
  }

  #Preview("Name entry, accessibility size") {
    NameEntrySheet(
      title: "Add a machine",
      prompt: "Name or brand",
      footnote: "Whatever you'd recognise it by.",
      errorMessage: "“Iron Temple” could not be saved. Try again.",
      onConfirm: { _ in },
      onCancel: {}
    )
    .hardsetSheet()
    .dynamicTypeSize(.accessibility3)
  }
#endif
