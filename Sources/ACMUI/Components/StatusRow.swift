import SwiftUI

/// A tinted row with a head, a sentence and trailing buttons.
///
/// To assistive technology the sentence is one element that says the
/// row's tone in words (`Spoken.statusRow`), and the buttons are their
/// own. The row needs no label around it: one would say the sentence a
/// second time.
public struct StatusRow<Trailing: View>: View {
  private let tone: Tone
  private let head: String
  private let text: String
  private let trailing: Trailing
  @Environment(\.accessibilitySettings) private var settings

  public init(tone: Tone, head: String, text: String, @ViewBuilder trailing: () -> Trailing) {
    self.tone = tone
    self.head = head
    self.text = text
    self.trailing = trailing()
  }

  public var body: some View {
    HStack(spacing: Metrics.gap) {
      ToneSymbol(tone: tone)
      sentence
        .accessibilityLabel(Spoken.statusRow(head: head, text: text, tone: tone))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
      trailing
      Spacer(minLength: 0)
    }
    .font(Typography.secondary)
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, minHeight: Metrics.row, alignment: .leading)
    .tintedSurface(tone)
  }

  /// Head and text as one run, so a long row wraps as one sentence.
  private var sentence: Text {
    let head = Text(head)
      .fontWeight(tone == .clear ? .regular : .semibold)
      .foregroundStyle(tone == .blocked ? Theme.blocked(settings) : Color.primary)
    if self.head.isEmpty { return Text(text) }
    if text.isEmpty { return head }
    return Text("\(head) \(Text(text))")
  }
}

extension StatusRow where Trailing == EmptyView {
  public init(tone: Tone, head: String, text: String) {
    self.init(tone: tone, head: head, text: text) { EmptyView() }
  }
}
