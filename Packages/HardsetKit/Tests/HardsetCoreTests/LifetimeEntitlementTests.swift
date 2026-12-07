import Foundation
import Testing

@testable import HardsetCore

/// The lifetime purchase's decisions, pinned without StoreKit. Each test names a finding from the
/// 2026-12-06 stress hunt that the decision used to get wrong.
@Suite("The lifetime entitlement state")
struct LifetimeEntitlementTests {
  /// Finding 5: the sheet waited on "checking" forever because a read that was skipped never
  /// finished the check. Any completed read, whatever it found, now finishes it.
  @Test("Every completed read finishes the check, whatever it found")
  func everyReadFinishesTheCheck() {
    for ownership in LifetimeEntitlement.Ownership.allCases {
      var entitlement = LifetimeEntitlement()
      #expect(!entitlement.hasLoaded)
      entitlement.record(ownership)
      #expect(entitlement.hasLoaded, "a read that found \(ownership) must finish the check")
      #expect(entitlement.ownership == ownership)
    }
  }

  /// Finding 3: an unverified transaction was read as no transaction, so a paying customer was told
  /// nothing was bought. It is reported as its own answer and never as owned.
  @Test("An unverified transaction is its own answer, not owned and not not-bought")
  func unverifiedIsNotReportedAsNotBought() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.unverified)
    #expect(entitlement.hasUnverified)
    #expect(!entitlement.isOwned)
    #expect(entitlement.ownership != .notOwned)
  }

  /// Finding 2: an approved purchase must not leave "pending" beside "active".
  @Test("Owning the product clears a pending purchase")
  func ownershipClearsPending() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    #expect(entitlement.isPendingApproval)
    entitlement.record(.owned)
    #expect(!entitlement.isPendingApproval)
    #expect(entitlement.isOwned)
  }

  /// Finding 2: a declined Ask to Buy leaves no transaction. The next foreground read that does not
  /// show ownership ends the pending state instead of holding it forever.
  @Test("A declined Ask to Buy ends pending on the next foreground read")
  func declinedAskToBuyEndsPendingOnForeground() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.returnedToForeground(.notOwned)
    #expect(!entitlement.isPendingApproval)
    #expect(entitlement.hasLoaded)
  }

  /// A foreground read that finds the purchase approved still settles it as owned.
  @Test("An approval found on foreground settles the purchase as owned")
  func approvalFoundOnForegroundIsOwned() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.returnedToForeground(.owned)
    #expect(!entitlement.isPendingApproval)
    #expect(entitlement.isOwned)
  }

  /// A non-foreground read, such as the one a restore makes, does not decide that a pending
  /// purchase was declined: the purchase may still be waiting for a parent.
  @Test("A read that is not a foreground return leaves a waiting purchase pending")
  func ordinaryReadKeepsWaitingPurchase() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.record(.notOwned)
    #expect(entitlement.isPendingApproval)
  }

  @Test("A settled purchase is no longer pending")
  func settledPurchaseIsNotPending() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.purchaseSettled()
    #expect(!entitlement.isPendingApproval)
  }

  @Test("A fresh state has not loaded and offers nothing it cannot prove")
  func freshStateIsUnknown() {
    let entitlement = LifetimeEntitlement()
    #expect(!entitlement.hasLoaded)
    #expect(entitlement.ownership == .notOwned)
    #expect(!entitlement.isOwned)
    #expect(!entitlement.hasUnverified)
    #expect(!entitlement.isPendingApproval)
  }
}
