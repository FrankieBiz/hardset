import HardsetUI
import SwiftUI

/// The packages Hardset is built with, with the licence each one carries.
///
/// The list is the resolved Swift Package Manager graph rather than a hand-picked subset, so a
/// dependency added to the app cannot ship without its notice being somewhere on this screen.
@MainActor
struct LicencesScreen: View {
  @Environment(\.dismiss) private var dismiss
  private let entries: [LicenceEntry]

  init(entries: [LicenceEntry] = Licences.all) {
    self.entries = entries
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Tokens.Spacing.block) {
          VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
            Text(
              "Hardset is built with the packages below. Each licence is reproduced in full, "
                + "with the copyright notice the package carries."
            )
            .font(Tokens.Text.label)
            .foregroundStyle(Tokens.Color.chalk)
            .fixedSize(horizontal: false, vertical: true)

            Text(
              "\(entries.count) packages pinned in Package.resolved, including the tools used "
                + "to build and test the app."
            )
            .font(Tokens.Text.caption)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)
          }

          // One list, rows separated by a `hairline` and nothing else: a column of outlined
          // boxes, one per package, drew a control border per row and read as busy. Each row is a 56 pt control that
          // says it opens by its chevron, outlined only where Increase Contrast or Button Shapes
          // asks, as every inline control is.
          VStack(spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
              if index > 0 {
                Rectangle()
                  .fill(Tokens.Color.hairline)
                  .frame(height: Tokens.Stroke.hairline)
                  .accessibilityHidden(true)
              }
              NavigationLink {
                LicenceDetailScreen(entry: entry)
              } label: {
                HStack(spacing: Tokens.Spacing.regular) {
                  VStack(alignment: .leading, spacing: Tokens.Spacing.hairline) {
                    Text(entry.package)
                      .font(Tokens.Text.headline)
                      .foregroundStyle(Tokens.Color.chalk)
                    Text("\(entry.version) · \(entry.licence)")
                      .font(Tokens.Text.caption)
                      .foregroundStyle(Tokens.Color.chalkDim)
                  }
                  .multilineTextAlignment(.leading)
                  .frame(maxWidth: .infinity, alignment: .leading)

                  Image(systemName: "chevron.right")
                    .font(Tokens.Text.caption.weight(.semibold))
                    .foregroundStyle(Tokens.Color.chalkDim)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, Tokens.Spacing.snug)
              }
              .buttonStyle(
                InlineControlStyle(
                  minHeight: Tokens.loggerTapTarget, fullWidth: true, outlinesRegion: true))
              .accessibilityHint("Opens the licence text")
            }
          }
        }
        .padding(.horizontal, Tokens.Spacing.loose)
        .padding(.top, Tokens.Spacing.loose)
        .padding(.bottom, Tokens.Spacing.block)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollBounceBehavior(.basedOnSize)
      .background(Tokens.Color.canvas)
      .hardsetNavigationTitle("Licences")
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }
            .hardsetToolbarAction()
        }
      }
    }
  }
}

/// One package's notice: what it is, who holds the copyright, and the licence in full.
@MainActor
struct LicenceDetailScreen: View {
  let entry: LicenceEntry

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Tokens.Spacing.section) {
        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          Text(entry.package)
            .font(Tokens.Text.title)
            .foregroundStyle(Tokens.Color.chalk)
            .accessibilityAddTraits(.isHeader)
          Text("Version \(entry.version)")
            .font(Tokens.Text.caption)
            .foregroundStyle(Tokens.Color.chalkDim)
          Text(entry.licence)
            .font(Tokens.Text.headline)
            .foregroundStyle(Tokens.Color.chalk)
          Text(entry.copyright)
            .font(Tokens.Text.provenance)
            .foregroundStyle(Tokens.Color.chalkDim)
            .fixedSize(horizontal: false, vertical: true)

          if let url = URL(string: entry.repository) {
            Link(destination: url) {
              Label("Source code", systemImage: "link")
            }
            .font(Tokens.Text.caption.weight(.semibold))
            .accessibilityHint("Opens the package's source repository")
          }
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.snug) {
          Text("Licence text")
            .font(Tokens.Text.sectionHeader)
            .foregroundStyle(Tokens.Color.chalk)
            .accessibilityAddTraits(.isHeader)
          // `provenance`, not `caption`: the full legal text is read, not glanced at, and at
          // footnote size it was the densest block in the app. Every word is still here, verbatim.
          Text(verbatim: entry.text)
            .font(Tokens.Text.provenance)
            .foregroundStyle(Tokens.Color.chalk)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(.horizontal, Tokens.Spacing.loose)
      .padding(.top, Tokens.Spacing.loose)
      .padding(.bottom, Tokens.Spacing.block)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Tokens.Color.canvas)
    .hardsetNavigationTitle(entry.package)
  }
}

#if DEBUG
  #Preview("Licences") {
    LicencesScreen()
  }

  #Preview("Licence text") {
    NavigationStack {
      LicenceDetailScreen(entry: Licences.all[1])
    }
  }
#endif
