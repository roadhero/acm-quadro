import QuadroAppCore
import SwiftUI

/// A control a page is asked to move the keyboard focus to.
public enum FocusTarget: Hashable, Sendable {
  case field(FieldID)
  case chart
  case tableCell(point: Int, isOutput: Bool)
  case mode, backups, label
}

/// The point commands of the Curve menu. The chart publishes it while it has
/// the focus, so the commands are available only then.
public struct CurveNavigator {
  public var next: @MainActor () -> Void
  public var previous: @MainActor () -> Void
  public var first: @MainActor () -> Void
  public var last: @MainActor () -> Void

  public init(
    next: @escaping @MainActor () -> Void,
    previous: @escaping @MainActor () -> Void,
    first: @escaping @MainActor () -> Void,
    last: @escaping @MainActor () -> Void
  ) {
    self.next = next
    self.previous = previous
    self.first = first
    self.last = last
  }
}

extension FocusedValues {
  @Entry public var curveNavigator: CurveNavigator?
}
