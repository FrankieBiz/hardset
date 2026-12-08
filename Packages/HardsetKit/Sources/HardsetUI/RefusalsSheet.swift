import HardsetCore
import SwiftUI

/// The claims Hardset refuses to make, each beside the rule that stops it.
///
/// A settings screen usually lists what the app does. This one lists what it will not do, because
/// the product's claim is calibrated honesty and a claim like that is only checkable against its
/// fences: no estimate past a dozen reps, no weekly set target for any muscle, no progress across a
/// machine switch, no timing verdict on a future-dated session. Every sentence and every source name
/// comes from `HonestyCopy`, which reads them from the engine, so this view carries no copy of its
/// own and cannot drift from the rule it is describing.
///
/// Laid out as a document: an introduction, then one block per refusal with its statement, what the
/// app does instead, and the source's own title and stated limit. A limit of one or two sentences is
/// shown in full. A longer one, such as Load history's five sentences under the machine-change rule,
/// opens folded under its source's title, with an inline "Show where this applies" control, so the
/// rule and what the app does instead lead every row and no row is a wall. Folded to nothing rather
/// than to a first sentence, because a long limit's first sentence need not be about the row's rule
/// (Load history's is about the rep ceiling). Nothing is dropped: the control reveals the source's
/// whole stated limit, word for word, in place, with the insertion-only reveal every message uses.
public struct RefusalsSheet: View {
  /// Settings applies `.hardsetSheet()` to whatever it presents, but the sheet also carries its own
  /// way out rather than relying on a drag a lifter may not know about.
  @Environment(\.dismiss) private var dismiss
  /// The refusals whose long limit is shown in full. Keyed by the refusal's id, which is unique.
  @State private var expanded: Set<String> = []

  public init() {}

  /// A limit longer than this many sentences opens folded.
  static let foldsAfterSentences = 2

  public var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Tokens.Spacing.block) {
          Text(HonestyCopy.introduction)
            .font(Tokens.Text.provenance)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)

          ForEach(HonestyCopy.refusals) { refusal in
            row(refusal)
          }
        }
        .padding(.horizontal, Tokens.Spacing.loose)
        .padding(.top, Tokens.Spacing.loose)
        .padding(.bottom, Tokens.Spacing.block)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .background(Tokens.Color.canvas)
      .hardsetNavigationTitle(HonestyCopy.title)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .hardsetToolbarAction()
        }
      }
    }
  }

  /// One refusal. The words are combined into a single accessibility element so VoiceOver reads the
  /// statement, then what the app does instead, then the rule, without stopping on a heading that
  /// leads nowhere. The control that unfolds a long limit sits outside that element, as its own
  /// button, so the row's words never become a button.
  private func row(_ refusal: Refusal) -> some View {
    let limit = ProseChunks.sentences(in: refusal.sourceLimit)
    let folds = limit.count > Self.foldsAfterSentences
    let isExpanded = expanded.contains(refusal.id)
    return VStack(alignment: .leading, spacing: Tokens.Spacing.tight) {
      VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
        Text(refusal.headline)
          .font(Tokens.Text.headline)
          .foregroundStyle(Tokens.Color.chalk)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityAddTraits(.isHeader)
        Text(refusal.body)
          .font(Tokens.Text.label)
          .foregroundStyle(Tokens.Color.chalk)
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
          Text(refusal.sourceTitle)
            .font(Tokens.Text.caption)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)
          if !folds || isExpanded {
            Text(refusal.sourceLimit)
              .font(Tokens.Text.caption)
              .foregroundStyle(Tokens.Color.chalkDim)
              .fixedSize(horizontal: false, vertical: true)
              .hardsetArrival()
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)

      if folds {
        Button {
          if isExpanded { expanded.remove(refusal.id) } else { expanded.insert(refusal.id) }
        } label: {
          Label(
            isExpanded ? "Hide where this applies" : "Show where this applies",
            systemImage: isExpanded ? "chevron.up" : "chevron.down"
          )
          .font(Tokens.Text.provenance)
          .foregroundStyle(Tokens.Color.chalk)
        }
        .buttonStyle(InlineControlStyle())
        .accessibilityHint(
          isExpanded
            ? "Hides the stated limit of \(refusal.sourceTitle)"
            : "Shows the stated limit of \(refusal.sourceTitle) in full")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

#if DEBUG
  #Preview("What Hardset won't say") {
    RefusalsSheet()
  }

  #Preview("Large text") {
    RefusalsSheet()
      .dynamicTypeSize(.accessibility3)
  }
#endif
