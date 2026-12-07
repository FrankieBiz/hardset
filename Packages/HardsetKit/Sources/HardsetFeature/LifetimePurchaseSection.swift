import HardsetUI
import StoreKit
import SwiftUI

struct LifetimePurchaseSection: View {
  let access: LifetimeAccess
  var body: some View {
    VStack(alignment: .leading, spacing: Tokens.Spacing.regular) {
      SectionLabel("Hardset Lifetime")
      Text("An optional one-time purchase for muscle history: when each muscle was last trained, the last four weeks against the four before, your lifetime total, and the shape of your last twelve weeks. Your workouts, personal history, CSV import, and CSV, JSON and SQLite exports stay free. Existing gym and machine logging stays available.")
        .font(Tokens.Text.provenance).foregroundStyle(Tokens.Color.chalkDim)
        .fixedSize(horizontal: false, vertical: true)
      if access.isDevelopmentBuild {
        LifetimeDevelopmentNote(access: access)
      } else if access.isUnlocked {
        Label("Lifetime access active", systemImage: "checkmark.seal")
          .font(Tokens.Text.headline).foregroundStyle(Tokens.Color.plateGreen)
      } else if access.hasUnverifiedEntitlement {
        // A purchase may already exist that cannot be verified yet. Offering to buy it again would
        // be the wrong control, so the message, Try again and Restore below are the way forward.
        EmptyView()
      } else if let product = access.product {
        Button("Unlock Lifetime · \(product.displayPrice)") { Task { await access.purchase() } }
          .buttonStyle(HardsetButtonStyle()).disabled(access.isWorking)
        Text("One purchase. No subscription.").font(Tokens.Text.caption).foregroundStyle(Tokens.Color.chalkDim)
      }
      if access.isWorking { ProgressView().accessibilityLabel("Checking the lifetime purchase") }
      if let message = access.message {
        Text(message).font(Tokens.Text.provenance).foregroundStyle(Tokens.Color.chalkDim)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !access.isDevelopmentBuild && !access.isUnlocked {
        // Restoring an existing entitlement does not need the storefront product to load.
        // Keep this user-initiated action available during a product outage or delisting.
        Button("Restore purchases") { Task { await access.restore() } }
          .buttonStyle(HardsetButtonStyle(.secondary)).disabled(access.isWorking)
        // The one control for a failed storefront read or an unverified purchase: read again.
        if access.hasLoaded && !access.isWorking && (access.product == nil || access.hasUnverifiedEntitlement) {
          Button("Try again") { Task { await access.load() } }
            .buttonStyle(HardsetButtonStyle(.quiet))
        }
      }
    }
    .task { await access.load() }
  }
}

/// The line a development build shows beside muscle history and in Settings, so the surface
/// being open is never mistaken for a purchase. Draws nothing in App Store and TestFlight builds.
struct LifetimeDevelopmentNote: View {
  let access: LifetimeAccess

  var body: some View {
    if access.isDevelopmentBuild {
      Label {
        Text(LifetimeAccess.developmentNote)
          .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "hammer")
      }
      .font(Tokens.Text.caption)
      .foregroundStyle(Tokens.Color.chalkDim)
      .accessibilityElement(children: .combine)
    }
  }
}
