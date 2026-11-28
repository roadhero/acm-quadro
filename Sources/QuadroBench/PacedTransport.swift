import Foundation
import QuadroKit

/// Keeps a set apart from whatever the bench sends next. Every command
/// reaches the device through one of these.
///
/// On the device a read about 2 ms after a set was refused, and four sets
/// begun within 19 ms left its control endpoint refusing every request until a
/// power cycle. So no set, save or read starts until `gap` has passed since
/// the last set or save returned, whether it succeeded or not, and since the
/// last exchange of any kind that failed: a refused read is as much a sign of
/// a device that is not ready as a set is a cause of one. A set by another run
/// of the tool cannot be seen from here, which is why the first exchange of a
/// run waits as if a set had returned when the run began.
///
/// Calls are taken one at a time, in the order they arrive.
public actor PacedTransport: QuadroTransport {
  /// The gap when none is asked for. The least gap that holds has not been
  /// measured; `ladder settle` is the step that measures it.
  public static let defaultGap: Duration = .seconds(1)

  private let base: any QuadroTransport
  private let gap: Duration
  private let now: @Sendable () -> Date
  private let sleep: @Sendable (Duration) async throws -> Void

  /// When the last set, save or failed exchange returned; the start of the
  /// run before the first one.
  private var holdFrom: Date
  private var busy = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  public init(
    _ base: any QuadroTransport, gap: Duration = PacedTransport.defaultGap,
    now: @escaping @Sendable () -> Date,
    sleep: @escaping @Sendable (Duration) async throws -> Void
  ) {
    self.base = base
    self.gap = gap
    self.now = now
    self.sleep = sleep
    self.holdFrom = now()
  }

  // MARK: - QuadroTransport

  public func getFeatureReport(id: UInt8, length: Int) async throws -> [UInt8] {
    await takeTurn()
    defer { endTurn() }
    try await waitOutGap()
    do {
      return try await base.getFeatureReport(id: id, length: length)
    } catch {
      holdFrom = now()
      throw error
    }
  }

  public func setFeatureReport(_ bytes: [UInt8]) async throws {
    await takeTurn()
    defer { endTurn() }
    try await waitOutGap()
    // A set that threw may have reached the device all the same.
    defer { holdFrom = now() }
    try await base.setFeatureReport(bytes)
  }

  public func setOutputReport(_ bytes: [UInt8]) async throws {
    await takeTurn()
    defer { endTurn() }
    try await waitOutGap()
    defer { holdFrom = now() }
    try await base.setOutputReport(bytes)
  }

  public func statusReports() async -> AsyncThrowingStream<[UInt8], any Error> {
    // Status reports arrive on their own endpoint; nothing is sent for them.
    await base.statusReports()
  }

  // MARK: - Pacing

  /// Sleeps what is left of the gap. A sleep that throws, cancellation
  /// above all, leaves the exchange unsent.
  private func waitOutGap() async throws {
    let passed = Duration.seconds(now().timeIntervalSince(holdFrom))
    // A clock that went backwards leaves the whole gap to wait, no more.
    let left = min(gap, gap - passed)
    if left > .zero {
      try await sleep(left)
    }
  }

  private func takeTurn() async {
    if busy {
      await withCheckedContinuation { waiting.append($0) }
    } else {
      busy = true
    }
  }

  /// Hands the turn to the caller that has waited longest; `busy` stays
  /// set for it.
  private func endTurn() {
    if waiting.isEmpty {
      busy = false
    } else {
      waiting.removeFirst().resume()
    }
  }
}
