import SwiftUI

/// A wrapping notice across the page. Its text is never cut short. A
/// warning is spoken as one ("Warning: …"): its tone is otherwise symbol
/// and colour only.
struct Banner: View {
  private let tone: Tone
  private let text: String

  init(tone: Tone = .warning, text: String) {
    self.tone = tone
    self.text = text
  }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
      ToneSymbol(tone: tone)
      Text(text)
        .fontWeight(.semibold)
        .accessibilityLabel(Spoken.toned(text, tone))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .font(Typography.secondary)
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, minHeight: Metrics.row, alignment: .leading)
    .tintedSurface(tone)
  }
}
