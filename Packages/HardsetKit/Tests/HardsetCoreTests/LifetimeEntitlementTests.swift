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

  @Test("An unverified purchase withholds Unlock through empty entitlement reads")
  func emptyReadsKeepUnverifiedPurchase() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    entitlement.record(.unverified)
    entitlement.record(.notOwned)
    entitlement.returnedToForeground(.notOwned)

    #expect(entitlement.hasUnverified)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .unverified)
  }

  @Test("Verified ownership settles an unverified purchase")
  func verifiedEntitlementSettlesUnverifiedPurchase() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.unverified)
    entitlement.record(.owned)

    #expect(entitlement.isOwned)
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .none)
  }

  @Test("A successful Restore can settle verification and only waiting approvals stay pending")
  func successfulRestoreCanClearUnverifiedPurchase() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.unverified)
    entitlement.record(.notOwned, afterSuccessfulRestore: true)

    #expect(entitlement.offersUnlock(productLoaded: true))
    #expect(entitlement.noticeAfterRestore == .noPurchaseFound)

    entitlement.purchaseIsPending()
    entitlement.record(.notOwned, afterSuccessfulRestore: true)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    #expect(entitlement.noticeAfterRestore == .pendingApproval)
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

  @Test("An empty foreground read leaves an unanswered Ask to Buy pending")
  func emptyForegroundKeepsPending() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.returnedToForeground(.notOwned)
    #expect(entitlement.isPendingApproval)
    #expect(entitlement.hasLoaded)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .pendingApproval)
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

  @Test("An empty Restore preserves pending until an unverified transaction arrives")
  func emptyRestorePreservesPendingNotice() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.record(.notOwned)
    #expect(entitlement.noticeAfterRestore == .pendingApproval)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    entitlement.record(.unverified)
    #expect(!entitlement.isPendingApproval)
    #expect(entitlement.noticeAfterRestore == .unverified)
  }

  @Test("Restore reports restored access or a missing purchase when known")
  func restoreReportsOwnership() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.noticeAfterRestore == .noPurchaseFound)
    entitlement.record(.owned)
    #expect(entitlement.noticeAfterRestore == .restored)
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

  /// A load that finds a purchase waiting must keep saying so, not clear the line.
  @Test("A waiting purchase keeps its pending notice through a load that reads the storefront")
  func pendingOutranksAvailableProduct() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.record(.notOwned)
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .pendingApproval)
  }

  /// A pending buyer whose storefront read fails is told the purchase is pending, not that the load
  /// failed.
  @Test("A pending buyer whose product read fails gets the pending notice, not a load error")
  func pendingOutranksLoadFailure() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.record(.notOwned)
    #expect(entitlement.productNotice(productLoaded: false, loadFailed: true) == .pendingApproval)
  }

  @Test("A lifter who is not pending and whose product read fails gets the load error")
  func loadFailureWhenNotPending() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.productNotice(productLoaded: false, loadFailed: true) == .loadFailed)
  }

  @Test("A successful read with no product says the purchase is unavailable, and with one says nothing")
  func unavailableOnlyWhenReadSucceeded() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.productNotice(productLoaded: false, loadFailed: false) == .unavailable)
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .none)
  }

  @Test("An unverified purchase is its own notice, ahead of a failed storefront read")
  func unverifiedNotice() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.unverified)
    #expect(entitlement.productNotice(productLoaded: false, loadFailed: true) == .unverified)
  }

  @Test("An owner has no notice whatever the storefront says")
  func ownerHasNoNotice() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.record(.owned)
    for loaded in [true, false] {
      for failed in [true, false] {
        #expect(entitlement.productNotice(productLoaded: loaded, loadFailed: failed) == .none)
      }
    }
  }

  /// No Unlock control while a purchase is waiting for approval.
  @Test("Unlock is not offered while a purchase is pending, even with the product loaded")
  func noUnlockWhilePending() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.offersUnlock(productLoaded: true))
    entitlement.purchaseIsPending()
    #expect(!entitlement.offersUnlock(productLoaded: true))
  }

  @Test("Unlock is offered only for a loaded product and no owned or unverified purchase")
  func unlockNeedsProductAndNoPurchase() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(!entitlement.offersUnlock(productLoaded: false))
    entitlement.record(.unverified)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    entitlement.record(.owned)
    #expect(!entitlement.offersUnlock(productLoaded: true))
  }

  /// Settings shows a checking state until the entitlement and the storefront are both read, unless
  /// the lifter already has a purchase that needs no storefront.
  @Test("Checking holds until the entitlement is read, and then until the storefront is read")
  func checkingUntilBothReads() {
    var entitlement = LifetimeEntitlement()
    #expect(entitlement.isChecking(productRead: false))
    #expect(entitlement.isChecking(productRead: true))
    entitlement.record(.notOwned)
    #expect(entitlement.isChecking(productRead: false))
    #expect(!entitlement.isChecking(productRead: true))
  }

  @Test("A pending, unverified or owned buyer is never kept in checking by the storefront")
  func decidedBuyersAreNotChecking() {
    var pending = LifetimeEntitlement()
    pending.record(.notOwned)
    pending.purchaseIsPending()
    #expect(!pending.isChecking(productRead: false))

    var unverified = LifetimeEntitlement()
    unverified.record(.unverified)
    #expect(!unverified.isChecking(productRead: false))

    var owner = LifetimeEntitlement()
    owner.record(.owned)
    #expect(!owner.isChecking(productRead: false))
  }

  /// Restore, then cancel the Apple Account prompt: a purchase still waiting for approval keeps its
  /// pending line, because Unlock stays hidden for it. Clearing the line left neither.
  @Test("Cancelling a restore keeps the pending line while the purchase waits")
  func cancelledRestoreKeepsPendingLine() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    entitlement.purchaseIsPending()
    #expect(entitlement.noticeAfterCancelledRestore == .pendingApproval)
    #expect(!entitlement.offersUnlock(productLoaded: true))
  }

  @Test("A failed Restore preserves pending approval in its retry guidance")
  func failedRestoreKeepsPendingGuidance() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.noticeAfterFailedRestore == .restoreFailed)

    entitlement.purchaseIsPending()
    #expect(entitlement.noticeAfterFailedRestore == .restoreFailedWhilePending)
    entitlement.returnedToForeground(.notOwned)
    #expect(entitlement.noticeAfterFailedRestore == .restoreFailedWhilePending)
    #expect(!entitlement.offersUnlock(productLoaded: true))
  }

  @Test("Cancelling a restore keeps an unverified purchase explanation")
  func cancelledRestoreKeepsUnverifiedExplanation() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.notOwned)
    #expect(entitlement.noticeAfterCancelledRestore == .none)
    entitlement.record(.unverified)
    #expect(entitlement.noticeAfterCancelledRestore == .unverified)
    #expect(!entitlement.offersUnlock(productLoaded: true))
  }

  /// A pending purchase whose foreground read finds it unverified ends pending and must say the
  /// purchase could not be verified, not leave the surface with no line at all.
  @Test("A pending purchase that resolves to unverified on foreground says so")
  func pendingResolvingToUnverifiedNamesIt() {
    var entitlement = LifetimeEntitlement()
    entitlement.purchaseIsPending()
    entitlement.returnedToForeground(.unverified)
    #expect(!entitlement.isPendingApproval)
    #expect(entitlement.hasUnverified)
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .unverified)
  }

  @Test("A foreground revocation restores the loaded purchase offer")
  func revocationRestoresOffer() {
    var entitlement = LifetimeEntitlement()
    entitlement.record(.owned)
    #expect(!entitlement.offersUnlock(productLoaded: true))
    entitlement.returnedToForeground(.notOwned)
    #expect(!entitlement.isOwned)
    #expect(entitlement.offersUnlock(productLoaded: true))
    #expect(entitlement.productNotice(productLoaded: true, loadFailed: false) == .none)
  }

  @Test("Identical failures publish distinct feedback for VoiceOver")
  func repeatedFailurePublishesNewFeedback() {
    var feedback = LifetimeEntitlement.Feedback()
    for message in ["The purchase did not complete.", "Could not restore purchases."] {
      feedback.publish(message)
      let first = feedback
      feedback.publish(message)
      #expect(feedback.message == first.message)
      #expect(feedback.revision == first.revision + 1)
      #expect(feedback != first)
    }
  }

  @Test("Only owners and development builds can open muscle history without a weekly report")
  func muscleHistoryEntryRequiresOwnershipOrWeeklySets() {
    var entitlement = LifetimeEntitlement()
    #expect(!entitlement.showsMuscleHistory(weeklyHardSets: nil, isDevelopmentBuild: false))
    #expect(entitlement.showsMuscleHistory(weeklyHardSets: nil, isDevelopmentBuild: true))
    entitlement.record(.unverified)
    #expect(!entitlement.showsMuscleHistory(weeklyHardSets: nil, isDevelopmentBuild: false))
    entitlement.record(.notOwned)
    #expect(!entitlement.showsMuscleHistory(weeklyHardSets: 0, isDevelopmentBuild: false))
    #expect(entitlement.showsMuscleHistory(weeklyHardSets: 1, isDevelopmentBuild: false))
    entitlement.record(.owned)
    #expect(entitlement.showsMuscleHistory(weeklyHardSets: nil, isDevelopmentBuild: false))
    #expect(entitlement.showsMuscleHistory(weeklyHardSets: 0, isDevelopmentBuild: false))
  }
}
