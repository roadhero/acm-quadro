import QuadroKit

/// What a confirmed write sends: one pass per report, in order.
public struct WritePlan: Equatable, Sendable {
  public var passes: [WriteStage]
  public var isRestore: Bool

  public init(passes: [WriteStage], isRestore: Bool) {
    self.passes = passes
    self.isRestore = isRestore
  }
}
