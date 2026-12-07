import Foundation

/// What the lifetime purchase's state is, as decided from StoreKit's answers and nothing else.
///
/// The StoreKit calls live in `LifetimeAccess`; this value holds the decisions that were wrong
/// before, so they can be pinned on any host without StoreKit or a view:
///
/// - a completed entitlement read always finishes the check, so a surface waiting on it can never
///   wait on a read that was skipped;
/// - a transaction that cannot be verified is not the same answer as no transaction, so it is never
///   reported as "not bought";
/// - a pending purchase ends when the purchase is approved, cancelled, or found declined on the
///   next return to the foreground, because a declined Ask to Buy leaves no transaction to observe.
public struct LifetimeEntitlement: Sendable, Equatable {
  /// What the latest read of the device's entitlements said about the one product.
  public enum Ownership: Sendable, Equatable, CaseIterable {
    /// No transaction for the product.
    case notOwned
    /// A verified, unrevoked, non-expiring transaction for the product.
    case owned
    /// A transaction exists but StoreKit could not verify it. The lifter has likely paid; the
    /// app cannot prove it yet, so it does not unlock and does not say nothing was bought.
    case unverified
  }

  /// The ownership from the latest completed read. `.notOwned` until one has finished.
  public private(set) var ownership: Ownership = .notOwned
  /// At least one entitlement read has finished, so `.notOwned` is an answer rather than a guess.
  public private(set) var hasLoaded = false
  /// A purchase returned `.pending` (Ask to Buy or Strong Customer Authentication) and has not yet
  /// been approved, cancelled, or found declined.
  public private(set) var isPendingApproval = false

  public init() {}

  public var isOwned: Bool { ownership == .owned }
  public var hasUnverified: Bool { ownership == .unverified }

  /// Records a completed read of the entitlements. Owning the product settles any pending purchase.
  public mutating func record(_ ownership: Ownership) {
    self.ownership = ownership
    hasLoaded = true
    if ownership == .owned { isPendingApproval = false }
  }

  /// The same read, made when the app returns to the foreground. A pending purchase that the read
  /// does not show as owned was declined or has not been approved in a way this app can see, and
  /// keeping "pending" on screen would be a claim nothing supports.
  public mutating func returnedToForeground(_ ownership: Ownership) {
    record(ownership)
    if ownership != .owned { isPendingApproval = false }
  }

  /// The purchase returned `.pending`.
  public mutating func purchaseIsPending() {
    isPendingApproval = true
  }

  /// The purchase flow ended without a pending answer: verified, unverified, cancelled or failed.
  public mutating func purchaseSettled() {
    isPendingApproval = false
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
  }

  /// `productLoaded` is whether the storefront returned the product; `loadFailed` is whether the
  /// latest attempt to read it failed. Owning the product needs no storefront, so it is never a
  /// reason to say anything.
  public func productNotice(productLoaded: Bool, loadFailed: Bool) -> Notice {
    if isOwned { return .none }
    if isPendingApproval { return .pendingApproval }
    if hasUnverified { return .unverified }
    if loadFailed { return .loadFailed }
    return productLoaded ? .none : .unavailable
  }

  /// The line that stays when the lifter dismisses the Apple Account prompt of a restore. Dismissing
  /// is not a failure, but a purchase still waiting for approval keeps its line: Unlock stays hidden
  /// for it, so clearing the line would leave the lifter with neither.
  public var noticeAfterCancelledRestore: Notice {
    isPendingApproval ? .pendingApproval : .none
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
