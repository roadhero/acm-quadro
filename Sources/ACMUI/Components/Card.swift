import SwiftUI

/// A surface that groups content: the card colour, rounded, with a hairline
/// around it.
struct Card<Content: View>: View {
  private let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius)
    content
      .background(Theme.card, in: shape)
      .overlay { shape.strokeBorder(.separator, lineWidth: 1) }
  }
}
