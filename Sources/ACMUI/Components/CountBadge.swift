import SwiftUI

/// A count of unwritten changes. Nothing is drawn for none. Hidden from
/// accessibility: the sidebar row it stands in speaks the count.
struct CountBadge: View {
  private let count: Int

  init(count: Int) {
    self.count = count
  }

  var body: some View {
    if count > 0 {
      Text(count, format: .number)
        .font(Typography.caption.bold())
        // Colours by name: in a sidebar the styles that follow the
        // surroundings are drawn through it, and the count is lost.
        .foregroundStyle(Theme.card)
        .padding(.horizontal, 5)
        .frame(minWidth: 16, minHeight: 16)
        .background(Color(nsColor: .labelColor), in: Capsule())
        .accessibilityHidden(true)
    }
  }
}
