import Foundation
import Testing

@testable import HardsetCore

/// The coalescer behind the purchase surfaces' loads: overlapping callers share one read, and a
/// different kind of read runs after it, never beside it.
@Suite("Coalesced purchase reads")
struct ReadCoalescerTests {
  /// Counts how many bodies run, and the most that run at once.
  private actor Probe {
    private(set) var started = 0
    private(set) var active = 0
    private(set) var peak = 0

    func enter() {
      started += 1
      active += 1
      peak = max(peak, active)
    }

    func leave() {
      active -= 1
    }
  }

  @Test("Overlapping callers of one kind share one read")
  func overlappingCallersShareOneRead() async {
    let coalescer = ReadCoalescer<String>()
    let probe = Probe()
    await withTaskGroup(of: Void.self) { group in
      for _ in 0..<4 {
        group.addTask {
          await coalescer.run("load") {
            await probe.enter()
            try? await Task.sleep(for: .milliseconds(40))
            await probe.leave()
          }
        }
      }
    }
    #expect(await probe.started == 1, "four overlapping loads must read once")
  }

  @Test("A caller that arrives after a read finished starts a new one")
  func laterCallerReadsAgain() async {
    let coalescer = ReadCoalescer<String>()
    let probe = Probe()
    await coalescer.run("load") { await probe.enter(); await probe.leave() }
    await coalescer.run("load") { await probe.enter(); await probe.leave() }
    #expect(await probe.started == 2)
  }

  @Test("A read of another kind waits for the running read, never runs beside it")
  func differentKindRunsAfterRunningRead() async {
    let coalescer = ReadCoalescer<String>()
    let probe = Probe()
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        await coalescer.run("load") {
          await probe.enter()
          try? await Task.sleep(for: .milliseconds(40))
          await probe.leave()
        }
      }
      group.addTask {
        await coalescer.run("foreground") {
          await probe.enter()
          await probe.leave()
        }
      }
    }
    #expect(await probe.started == 2)
    #expect(await probe.peak == 1, "reads of different kinds must not overlap")
  }

  @Test("A returning caller is released only after its body finished")
  func callerWaitsForItsBody() async {
    let coalescer = ReadCoalescer<String>()
    let flag = Probe()
    await coalescer.run("load") {
      try? await Task.sleep(for: .milliseconds(20))
      await flag.enter()
    }
    #expect(await flag.started == 1, "run must not return before its body has completed")
  }

  @Test("A delayed empty read cannot replace an already applied verified purchase")
  func delayedReadCannotReplaceNewerVerification() {
    var sequence = ReadSequence()
    var entitlement = LifetimeEntitlement()
    let olderForeground = sequence.begin()
    let purchase = sequence.begin()

    let appliedPurchase = sequence.accept(purchase)
    #expect(appliedPurchase)
    entitlement.record(.owned)
    if sequence.accept(olderForeground) {
      entitlement.returnedToForeground(.notOwned)
    }

    #expect(entitlement.isOwned)
    let appliedTwice = sequence.accept(purchase)
    #expect(!appliedTwice)
    let laterRead = sequence.begin()
    let appliedLaterRead = sequence.accept(laterRead)
    #expect(appliedLaterRead)
  }

  @Test("A completed read can finish checking while a newer read is pending")
  func earlierReadCanApplyBeforeNewerReadCompletes() {
    var sequence = ReadSequence()
    let first = sequence.begin()
    let second = sequence.begin()

    let acceptedFirst = sequence.accept(first)
    let acceptedSecond = sequence.accept(second)
    #expect(acceptedFirst)
    #expect(acceptedSecond)
  }

  @Test("Direct StoreKit evidence supersedes reads started before it")
  func directEvidenceInvalidatesOutstandingReads() {
    var sequence = ReadSequence()
    let first = sequence.begin()
    let second = sequence.begin()
    sequence.invalidateOutstandingReads()
    let afterDirectResult = sequence.begin()

    let acceptedFirst = sequence.accept(first)
    let acceptedSecond = sequence.accept(second)
    let acceptedAfterDirectResult = sequence.accept(afterDirectResult)
    #expect(!acceptedFirst)
    #expect(!acceptedSecond)
    #expect(acceptedAfterDirectResult)
  }
}
