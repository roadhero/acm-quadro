import SwiftUI

/// A titled group of form rows on one card, with a hairline between rows.
/// It is as wide as what holds it: the groups of a page share its edges.
struct FormGroup<Content: View>: View {
  private let title: String
  private let content: Content

  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: Metrics.groupTitleGap) {
      Text(title)
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, FormRowMetrics.horizontalPadding)
        .accessibilityAddTraits(.isHeader)
      Card {
        VStack(spacing: 0) {
          Group(subviews: content) { rows in
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
              if index > 0 { Divider() }
              row
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
