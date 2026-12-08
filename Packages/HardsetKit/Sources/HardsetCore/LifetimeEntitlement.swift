import Foundation

/// What the lifetime purchase's state is, as decided from StoreKit's answers and nothing else.
///
/// The StoreKit calls live in `LifetimeAccess`; this value holds the decisions that were wrong
/// before, so they can be pinned on any host without StoreKit or a view:
///
/// - a completed entitlement read always finishes the check, so a surface waiting on it can never
///   wait on a read that was skipped;
/// - a transaction that cannot be verified keeps Unlock withheld through empty reads. A successful
///   Restore can settle that state because StoreKit has resynced the account;
/// - an empty entitlement read leaves a pending purchase alone because approval may still be
///   outstanding. A transaction settles the pending state even if verification fails.
public struct LifetimeEntitlement: Sendable, Equatable {
  /// What StoreKit has established about the one product.
  public enum Ownership: Sendable, Equatable, CaseIterable {
    /// No transaction for the product.
    case notOwned
    /// A verified, unrevoked, non-expiring transaction for the product.
    case owned
    /// A transaction exists but StoreKit could not verify it. The lifter has likely paid; the
    /// app cannot prove it yet, so it does not unlock and does not say nothing was bought.
    case unverified
  }

  /// The latest ownership evidence from a purchase result or an entitlement read.
  public private(set) var ownership: Ownership = .notOwned
  /// At least one entitlement read has finished, so `.notOwned` is an answer rather than a guess.
  public private(set) var hasLoaded = false
  /// A purchase returned `.pending` (Ask to Buy or Strong Customer Authentication) and has not yet
  /// produced an entitlement or otherwise settled.
  public private(set) var isPendingApproval = false

  public init() {}

  public var isOwned: Bool { ownership == .owned }
  public var hasUnverified: Bool { ownership == .unverified }

  /// A transaction settles pending whether it verifies or not. An empty read can revoke owned
  /// access, but it only clears a verification problem after a successful account sync.
  public mutating func record(_ ownership: Ownership, afterSuccessfulRestore: Bool = false) {
    hasLoaded = true
    if ownership == .notOwned && hasUnverified && !afterSuccessfulRestore { return }
    self.ownership = ownership
    if ownership != .notOwned { isPendingApproval = false }
  }

  /// An empty foreground read cannot distinguish a declined Ask to Buy from one awaiting approval.
  public mutating func returnedToForeground(_ ownership: Ownership) {
    record(ownership)
  }

  /// The purchase returned `.pending`.
  public mutating func purchaseIsPending() {
    isPendingApproval = true
  }

  /// The line a surface should carry about the purchase when nothing else is happening. A pending
  /// purchase is what the lifter most needs to hear, so it outranks a failed storefront read: a
  /// load that could not reach the store must not replace "pending" with a load error.
  public enum Notice: Sendable, Equatable {
    case none
    case pendingApproval
    case unverified
    case loadFailed
    /// The read succeeded and the storefront does not offer the product to this account.
    case unavailable
    case restored
    case noPurchaseFound
    case restoreFailed
    case restoreFailedWhilePending
  }

  /// Keeps identical messages from separate attempts observable as separate announcements.
  public struct Feedback: Sendable, Equatable {
    public private(set) var message: String?
    public private(set) var revision: UInt64 = 0

    public init() {}

    public mutating func publish(_ message: String?) {
      self.message = message
      revision += 1
    }
  }

  /// `productLoaded` is whether the storefront returned the product; `loadFailed` is whether the
  /// latest attempt to read it failed. Owning the product needs no storefront, so it is never a
  /// reason to say anything.
  public func productNotice(productLoaded: Bool, loadFailed: Bool) -> Notice {
    if isOwned { return .none }
    let verification = verificationNotice
    if verification != .none { return verification }
    if loadFailed { return .loadFailed }
    return productLoaded ? .none : .unavailable
  }

  /// A sync with an empty read preserves an outstanding approval.
  public var noticeAfterRestore: Notice {
    if isOwned { return .restored }
    let verification = verificationNotice
    return verification == .none ? .noPurchaseFound : verification
  }

  /// Dismissing the Apple Account prompt keeps the reason Unlock is withheld.
  public var noticeAfterCancelledRestore: Notice {
    verificationNotice
  }

  /// A failed sync adds retry guidance while a purchase still waits for approval.
  public var noticeAfterFailedRestore: Notice {
    isPendingApproval ? .restoreFailedWhilePending : .restoreFailed
  }

  private var verificationNotice: Notice {
    if isPendingApproval { return .pendingApproval }
    return hasUnverified ? .unverified : .none
  }

  /// Owners can open the independent history query even if the weekly report is unavailable.
  public func showsMuscleHistory(weeklyHardSets: Int?, isDevelopmentBuild: Bool) -> Bool {
    isOwned || isDevelopmentBuild || (weeklyHardSets ?? 0) > 0
  }

  /// The Unlock control is offered only for a lifter who can buy now: the product is loaded, and
  /// nothing already owned, unverified or waiting for approval says the purchase is in progress.
  public func offersUnlock(productLoaded: Bool) -> Bool {
    productLoaded && !isOwned && !hasUnverified && !isPendingApproval
  }

  /// The purchase surface cannot yet say whether to offer, show the owned state, or explain a
  /// notice: the entitlement read has not finished, or the storefront read has not finished for a
  /// lifter who might still need to buy. An owner, an unverified purchase and a pending one already
  /// have something to say, so they never wait on the storefront.
  public func isChecking(productRead: Bool) -> Bool {
    if !hasLoaded { return true }
    if isOwned || hasUnverified || isPendingApproval { return false }
    return !productRead
  }
}
