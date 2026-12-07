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
  private(set) var message: String?
  let productID = "com.hardset.app.lifetime"
  @ObservationIgnored private var updates: Task<Void, Never>?
  /// Overlapping loads, from the launch, the Settings section, the Volume sheet and a return to
  /// the foreground, share one entitlement and storefront read instead of racing each other.
  @ObservationIgnored private let reads = ReadCoalescer<PurchaseRead>()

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
  /// Unlock control is withheld, until the purchase is approved, declined or cancelled.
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
      await self.refreshEntitlements()
      await self.loadProduct()
    }
  }

  /// Called when the app returns to the foreground. Reads the entitlements again, so an approval
  /// or a decline made while the app was away shows without a relaunch, and retries the product
  /// when it failed earlier, such as when the phone was offline at launch.
  public func returnedToForeground() async {
    guard !isDevelopmentBuild else { return }
    observeTransactions()
    await reads.run(.foreground) { @MainActor in
      await self.refreshEntitlements(returningToForeground: true)
      if self.product == nil { await self.loadProduct() }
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
        // An unverified update is not ours to finish; the next read reports it as unverified.
        guard case .verified(let transaction) = result, transaction.productID == productID else { continue }
        await self?.refreshEntitlements()
        await transaction.finish()
      }
    }
  }

  func purchase() async {
    guard !isDevelopmentBuild, !isWorking, let product else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      switch try await product.purchase() {
      case .success(.verified(let transaction)):
        entitlement.purchaseSettled()
        await refreshEntitlements()
        await transaction.finish()
        message = isUnlocked ? Self.activeMessage : "The purchase could not be verified as an active entitlement."
      case .success(.unverified):
        entitlement.purchaseSettled()
        await refreshEntitlements()
        message = isUnlocked ? Self.activeMessage : Self.unverifiedMessage
      case .pending:
        entitlement.purchaseIsPending()
        message = Self.pendingMessage
      case .userCancelled:
        entitlement.purchaseSettled()
        message = nil
      @unknown default:
        entitlement.purchaseSettled()
        message = "Purchase status is unavailable. Restore purchases to check again."
      }
    } catch {
      entitlement.purchaseSettled()
      message = "The purchase did not complete. Try again or restore purchases."
    }
  }

  func restore() async {
    guard !isDevelopmentBuild, !isWorking else { return }
    isWorking = true
    defer { isWorking = false }
    do {
      try await AppStore.sync()
      await refreshEntitlements()
      if isUnlocked {
        message = "Lifetime access restored."
      } else if hasUnverifiedEntitlement {
        message = Self.unverifiedMessage
      } else {
        message = "No lifetime purchase was found for this Apple Account."
      }
    } catch StoreKitError.userCancelled {
      // Dismissing the Apple Account prompt is a choice, not a failure, and a purchase still
      // waiting for approval keeps its line.
      message = Self.message(for: entitlement.noticeAfterCancelledRestore)
    } catch { message = "Could not restore purchases. Try again." }
  }

  /// Reads the device's entitlements for the product and records what they say. A verified
  /// transaction owns it; a transaction that cannot be verified is reported as its own answer.
  private func refreshEntitlements(returningToForeground: Bool = false) async {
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
    let wasPending = entitlement.isPendingApproval
    if returningToForeground {
      entitlement.returnedToForeground(ownership)
    } else {
      entitlement.record(ownership)
    }
    // An approval settles a pending purchase in the words of an active one, and a pending
    // message is taken down once the pending state ends, so the two never draw together.
    if wasPending && !entitlement.isPendingApproval {
      if entitlement.isOwned {
        message = Self.activeMessage
      } else if message == Self.pendingMessage {
        // The line for the state the read found: an unverified purchase says so, and otherwise
        // nothing is owed here.
        message = loadMessage()
      }
    }
  }

  /// Loads the storefront product. A failure is an error only for a lifter who still needs to buy:
  /// an owner's entitlement is already known on this device and needs no storefront, so an offline
  /// launch shows them nothing to fix.
  private func loadProduct() async {
    do {
      product = try await Product.products(for: [productID]).first { $0.type == .nonConsumable }
      loadFailed = false
    } catch {
      product = nil
      loadFailed = true
    }
    hasReadProduct = true
    message = loadMessage()
  }

  /// The line for the current state. The decision is `LifetimeEntitlement.productNotice`, so a
  /// waiting purchase keeps its pending line through any load, and a failed storefront read never
  /// replaces it with a load error.
  private func loadMessage() -> String? {
    Self.message(for: entitlement.productNotice(productLoaded: product != nil, loadFailed: loadFailed))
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
