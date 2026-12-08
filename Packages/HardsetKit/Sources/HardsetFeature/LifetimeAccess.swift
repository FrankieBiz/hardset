import Foundation
import HardsetCore
import Observation
import StoreKit

/// StoreKit is the authority for the optional non-consumable. Core logging, history,
/// CSV migration and all export formats never consult this entitlement.
///
/// The exception is a development build: the simulator, or any install that carries an embedded
/// provisioning profile, which App Store and TestFlight installs never do. A personal team cannot
/// sell an In-App Purchase, so on such a build the product can never load and muscle history would
/// be locked away from the person who built it. There the surface is included, StoreKit is not
/// asked, and `developmentNote` is shown beside it so the build never implies a purchase was made.
/// App Store and TestFlight builds keep the paid gate unchanged.
///
/// The decisions about what the answers mean live in `LifetimeEntitlement` (HardsetCore), where they
/// are tested on any host. This class makes the StoreKit calls and states what they found.
@MainActor
@Observable
public final class LifetimeAccess {
  /// The one instance the app uses, so a purchase or restore made in Settings is the same state the
  /// Volume tab's sheet reads, and an owner never sees the offer while a second instance loads.
  public static let shared = LifetimeAccess()

  /// Shown wherever a development build presents the surface as included.
  static let developmentNote =
    "Development build: muscle history is included. Nothing was purchased."
  static let pendingMessage = "Purchase is pending approval."
  static let activeMessage = "Lifetime access is active."
  static let unverifiedMessage =
    "Your purchase could not be verified right now. Check your connection, then try again or restore purchases."
  private static let restoreFailedMessage = "Could not restore purchases. Try again."
  static let loadFailedMessage = "Could not load the lifetime purchase. Check your connection and try again."
  static let unavailableMessage =
    "The lifetime purchase isn't available right now. Logging, history and exports stay free."

  private(set) var product: Product?
  /// What StoreKit has said about the product, and whether the first read has finished.
  private(set) var entitlement = LifetimeEntitlement()
  /// Included because of how this build was signed, not because anything was bought.
  let isDevelopmentBuild: Bool
  private(set) var isWorking = false
  /// The last attempt to load the product failed, as opposed to succeeding with no product.
  private(set) var loadFailed = false
  /// The storefront read has finished at least once, successfully or not. Until it has, a lifter
  /// who might still need to buy is shown the checking state rather than nothing.
  private(set) var hasReadProduct = false
  private(set) var feedback = LifetimeEntitlement.Feedback()
  var message: String? { feedback.message }
  let productID = "com.hardset.app.lifetime"
  @ObservationIgnored private var updates: Task<Void, Never>?
  /// Overlapping loads, from the launch, the Settings section, the Volume sheet and a return to
  /// the foreground, share one entitlement and storefront read instead of racing each other.
  @ObservationIgnored private let reads = ReadCoalescer<PurchaseRead>()
  @ObservationIgnored private var entitlementReads = ReadSequence()

  init(isDevelopmentBuild: Bool = LifetimeAccess.detectDevelopmentBuild()) {
    self.isDevelopmentBuild = isDevelopmentBuild
  }

  /// Owned, or included because this build is a development build.
  var isUnlocked: Bool { isDevelopmentBuild || entitlement.isOwned }

  /// The first entitlement check has finished, so `isUnlocked == false` is an answer rather than
  /// "not known yet". Always true for a development build, which never asks StoreKit.
  var hasLoaded: Bool { isDevelopmentBuild || entitlement.hasLoaded }

  /// A transaction exists for the product but StoreKit cannot verify it. Not owned, and not "not
  /// bought": the surface says so and offers to try again, and the purchase button is withheld.
  var hasUnverifiedEntitlement: Bool { !isDevelopmentBuild && entitlement.hasUnverified }

  /// A purchase is waiting for approval (Ask to Buy or authentication). Its message stays, and the
  /// Unlock control is withheld while StoreKit's answer is outstanding.
  var isPendingApproval: Bool { !isDevelopmentBuild && entitlement.isPendingApproval }

  /// Whether the Unlock control may be drawn: the product is loaded and nothing else is pending.
  var offersUnlock: Bool { !isDevelopmentBuild && entitlement.offersUnlock(productLoaded: product != nil) }

  /// Settings says it is checking rather than showing nothing while either read is unfinished.
  var isChecking: Bool { !isDevelopmentBuild && entitlement.isChecking(productRead: hasReadProduct) }

  /// The simulator, or an install with `embedded.mobileprovision`: development, ad hoc and
  /// personal-team builds carry one; App Store and TestFlight installs do not.
  static func detectDevelopmentBuild() -> Bool {
    #if targetEnvironment(simulator)
      return true
    #else
      return Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
    #endif
  }

  /// Reads the entitlements and loads the product, and starts the transaction listener. Safe to
  /// call more than once and while a purchase is running: an entitlement read always finishes the
  /// check, so no caller can be left waiting on a read that was skipped.
  public func load() async {
    guard !isDevelopmentBuild else { return }
    observeTransactions()
    await reads.run(.load) { @MainActor in
      let revision = await self.refreshEntitlements()
      await self.loadProduct(ifFeedbackIsCurrent: revision)
    }
  }

  /// Rechecks approval and ownership on foreground return, and retries the storefront if needed.
  public func returnedToForeground() async {
    guard !isDevelopmentBuild else { return }
    observeTransactions()
    await reads.run(.foreground) { @MainActor in
      let revision = await self.refreshEntitlements(.foreground)
      if self.product == nil { await self.loadProduct(ifFeedbackIsCurrent: revision) }
    }
  }

  /// Kept for callers that observed from a view's task. The listener now lives as long as this
  /// instance, so it is started once and this returns at once.
  func observe() async {
    observeTransactions()
  }

  /// Starts the one listener for transactions that arrive outside a purchase call: an approved
  /// Ask to Buy, a purchase on another device, a refund. Idempotent.
  func observeTransactions() {
    guard !isDevelopmentBuild, updates == nil else { return }
    let productID = productID
    updates = Task { [weak self] in
      for await result in Transaction.updates {
        guard !Task.isCancelled else { return }
        switch result {
        case .verified(let transaction) where transaction.productID == productID:
          await self?.refreshEntitlements()
          await transaction.finish()
        case .unverified(let transaction, _) where transaction.productID == productID:
          await self?.refreshEntitlements()
        default:
          break
        }
      }
    }
  }

  func purchase() async {
    guard !isWorking, offersUnlock, let product else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      switch try await product.purchase() {
      case .success(.verified(let transaction)):
        await refreshEntitlements(.purchase)
        await transaction.finish()
      case .success(.unverified):
        guard !isUnlocked else { return }
        entitlementReads.invalidateOutstandingReads()
        entitlement.record(.unverified)
        feedback.publish(Self.unverifiedMessage)
        await refreshEntitlements()
      case .pending:
        guard entitlement.ownership == .notOwned else { return }
        entitlement.purchaseIsPending()
        feedback.publish(Self.pendingMessage)
      case .userCancelled:
        if !isUnlocked { feedback.publish(Self.message(for: entitlement.noticeAfterCancelledRestore)) }
      @unknown default:
        if !isUnlocked { feedback.publish("Purchase status is unavailable. Restore purchases to check again.") }
      }
    } catch {
      if !isUnlocked { feedback.publish("The purchase did not complete. Try again or restore purchases.") }
    }
  }

  func restore() async {
    guard !isDevelopmentBuild, !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      try await AppStore.sync()
      await refreshEntitlements(.restore)
    } catch StoreKitError.userCancelled {
      if !isUnlocked { feedback.publish(Self.message(for: entitlement.noticeAfterCancelledRestore)) }
    } catch {
      if !isUnlocked { feedback.publish(Self.message(for: entitlement.noticeAfterFailedRestore)) }
    }
  }

  private enum EntitlementRead {
    case background
    case foreground
    case purchase
    case restore
  }

  /// Reads the device's entitlements for the product and records what they say. A verified
  /// transaction owns it; a transaction that cannot be verified is reported as its own answer.
  /// Applies the result and its feedback together, before any further suspension.
  @discardableResult
  private func refreshEntitlements(_ reason: EntitlementRead = .background) async -> UInt64? {
    let read = entitlementReads.begin()
    var ownership: LifetimeEntitlement.Ownership = .notOwned
    for await result in Transaction.currentEntitlements {
      let transaction: Transaction
      let isVerified: Bool
      switch result {
      case .verified(let verified):
        transaction = verified
        isVerified = true
      case .unverified(let unverified, _):
        transaction = unverified
        isVerified = false
      }
      guard transaction.productID == productID, transaction.revocationDate == nil,
        transaction.expirationDate == nil
      else { continue }
      if isVerified {
        ownership = .owned
      } else if ownership != .owned {
        ownership = .unverified
      }
    }
    guard entitlementReads.accept(read) else { return nil }
    let previous = entitlement
    if reason == .foreground {
      entitlement.returnedToForeground(ownership)
    } else {
      entitlement.record(ownership, afterSuccessfulRestore: reason == .restore)
    }
    switch reason {
    case .purchase:
      feedback.publish(isUnlocked ? Self.activeMessage : "The purchase could not be verified as an active entitlement.")
    case .restore:
      feedback.publish(Self.message(for: entitlement.noticeAfterRestore))
    case .background, .foreground:
      reconcileFeedback(after: previous)
    }
    return feedback.revision
  }

  private func reconcileFeedback(after previous: LifetimeEntitlement) {
    guard previous.ownership != entitlement.ownership else { return }
    if entitlement.isOwned {
      feedback.publish(previous.isPendingApproval || isWorking ? Self.activeMessage : nil)
    } else if entitlement.hasUnverified {
      feedback.publish(Self.unverifiedMessage)
    } else {
      let notice = entitlement.productNotice(productLoaded: product != nil, loadFailed: loadFailed)
      feedback.publish(hasReadProduct ? Self.message(for: notice) : nil)
    }
  }

  /// Loads the storefront product. A failure is an error only for a lifter who still needs to buy:
  /// an owner's entitlement is already known on this device and needs no storefront, so an offline
  /// launch shows them nothing to fix.
  private func loadProduct(ifFeedbackIsCurrent revision: UInt64?) async {
    do {
      product = try await Product.products(for: [productID]).first { $0.type == .nonConsumable }
      loadFailed = false
    } catch {
      product = nil
      loadFailed = true
    }
    hasReadProduct = true

    // A storefront response can finish after a purchase or restore has published a newer line.
    guard !isUnlocked, revision == feedback.revision || message == nil else { return }
    let notice = entitlement.productNotice(productLoaded: product != nil, loadFailed: loadFailed)
    let storefrontMessage = Self.message(for: notice)
    if storefrontMessage != message || notice == .loadFailed || notice == .unavailable {
      feedback.publish(storefrontMessage)
    }
  }

  private static func message(for notice: LifetimeEntitlement.Notice) -> String? {
    switch notice {
    case .none: nil
    case .pendingApproval: pendingMessage
    case .unverified: unverifiedMessage
    case .loadFailed: loadFailedMessage
    // The build or the App Store account may simply not offer it; which, StoreKit does not say,
    // so neither does this line.
    case .unavailable: unavailableMessage
    case .restored: "Lifetime access restored."
    case .noPurchaseFound: "No lifetime purchase was found for this Apple Account."
    case .restoreFailed: restoreFailedMessage
    case .restoreFailedWhilePending: "\(pendingMessage) \(restoreFailedMessage)"
    }
  }
}

extension LifetimeAccess {
  /// What a surface that sells the unlock may draw, decided in one place rather than in three `if`s
  /// inside a view body.
  enum Gate: Hashable, Sendable {
    /// The entitlement check has not finished, so the offer must not be shown yet.
    case checking
    /// No entitlement: the one offer, with no figures from the lifter's own history.
    case offer
    /// The surface itself.
    case content
  }

  /// The three-way decision, as a pure function so it can be tested without StoreKit or a screen.
  ///
  /// A development build never asks StoreKit and never shows the offer: its entitlement is the way
  /// it was signed, and the note beside the surface says nothing was purchased.
  static func gate(hasLoaded: Bool, isUnlocked: Bool, isDevelopmentBuild: Bool) -> Gate {
    if isDevelopmentBuild { return .content }
    guard hasLoaded else { return .checking }
    return isUnlocked ? .content : .offer
  }

  var gate: Gate {
    Self.gate(hasLoaded: hasLoaded, isUnlocked: isUnlocked, isDevelopmentBuild: isDevelopmentBuild)
  }
}
