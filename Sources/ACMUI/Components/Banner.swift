import SwiftUI

/// A wrapping notice across the page, with trailing buttons where it has
/// any. Its text is never cut short. A warning is spoken as one
/// ("Warning: …"): its tone is otherwise symbol and colour only.
struct Banner<Trailing: View>: View {
  private let tone: Tone
  private let text: String
  private let trailing: Trailing

  init(tone: Tone = .warning, text: String, @ViewBuilder trailing: () -> Trailing) {
    self.tone = tone
    self.text = text
    self.trailing = trailing()
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
      ToneSymbol(tone: tone)
      Text(text)
        .fontWeight(.semibold)
        .accessibilityLabel(Spoken.toned(text, tone))
        .fixedSize(horizontal: false, vertical: true)
      trailing
      Spacer(minLength: 0)
    }
    .font(Typography.secondary)
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, minHeight: Metrics.row, alignment: .leading)
    .tintedSurface(tone)
  }
}

extension Banner where Trailing == EmptyView {
  init(tone: Tone = .warning, text: String) {
    self.init(tone: tone, text: text) { EmptyView() }
  }
}
