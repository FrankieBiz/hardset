import Foundation

/// The two reads a purchase surface makes: the ordinary load, and the read when the app returns to
/// the foreground, which also decides whether a waiting purchase was declined.
public enum PurchaseRead: Hashable, Sendable {
  case load
  case foreground
}

/// Runs one read at a time per kind, and joins a caller to a read of the same kind that is already
/// running, so overlapping callers share one storefront and entitlement read instead of racing.
///
/// A read of a different kind waits for the running read to finish and then runs, so a foreground
/// check is never folded into an ordinary load that began before the foreground return, and never
/// the other way round. A body is never cancelled by a caller, because the read must finish for
/// every surface waiting on it to leave "checking".
public actor ReadCoalescer<Kind: Hashable & Sendable> {
  private struct Running {
    let id: Int
    let kind: Kind
    let task: Task<Void, Never>
  }

  private var running: Running?
  private var nextID = 0

  public init() {}

  /// Returns when the read of `kind` has finished. `body` runs once for any group of overlapping
  /// callers of the same kind.
  public func run(_ kind: Kind, _ body: @escaping @Sendable () async -> Void) async {
    if let running, running.kind == kind {
      await running.task.value
      return
    }
    let previous = running?.task
    let id = nextID
    nextID += 1
    let task = Task {
      await previous?.value
      await body()
    }
    running = Running(id: id, kind: kind, task: task)
    await task.value
    if running?.id == id { running = nil }
  }
}
