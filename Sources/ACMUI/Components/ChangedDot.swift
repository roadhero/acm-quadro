import SwiftUI

/// The dot beside a value that differs from the device's. It keeps its
/// place when the value is unchanged, so rows do not shift.
struct ChangedDot: View {
  private let isChanged: Bool

  init(isChanged: Bool = true) {
    self.isChanged = isChanged
  }

  var body: some View {
    Circle()
      .fill(.primary)
      .frame(width: 6, height: 6)
      .opacity(isChanged ? 1 : 0)
      .accessibilityHidden(true)
  }
}
