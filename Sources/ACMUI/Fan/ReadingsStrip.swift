import SwiftUI

/// What the device reports for one fan now.
///
/// It shows readings and nothing else: no tone and no symbol, so a channel
/// without a fan, at 0 rpm, does not look like a fault. To assistive
/// technology it is one group of readings, which is not announced as they
/// change.
struct ReadingsStrip: View {
  private let model: ReadingsModel

  init(model: ReadingsModel) {
    self.model = model
  }

  var body: some View {
    Card {
      HStack(spacing: 0) {
        // Two lines at most: a head that needs a third in its column
        // ("Waiting for the first report") takes a wider one, so the strip
        // is as high in every state.
        ViewThatFits(in: .vertical) {
          ForEach(Self.headWidths, id: \.self) { width in
            Text(model.head)
              .fixedSize(horizontal: false, vertical: true)
              .frame(width: width, alignment: .leading)
          }
        }
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .frame(height: Self.headHeight)
        // The group's label says it.
        .accessibilityHidden(true)
        ForEach(model.cells) { cell in
          if cell.id == Self.firstPlainCell { Divider().padding(.vertical, 6) }
          ReadingCell(cell: cell)
            .opacity(model.isDimmed ? Self.dimmed : 1)
            .padding(.leading, FormRowMetrics.horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .padding(.leading, FormRowMetrics.horizontalPadding)
      .frame(maxWidth: .infinity, minHeight: Metrics.readingsStrip, alignment: .leading)
      // The hairline would take all the height it is offered.
      .fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(model.spokenGroupLabel)
  }

  /// The head's column, and the wider ones a longer head takes.
  nonisolated static let headWidths: [CGFloat] = [Metrics.readingsHead, 96, 168]
  /// Room for two lines of the head and not for three.
  private static let headHeight: CGFloat = 32

  /// A hairline parts the two key readings from the rest.
  private static let firstPlainCell = ReadingsModel.Cell.Kind.voltage
  /// Readings that are no longer renewed.
  static let dimmed = 0.5
}

private struct ReadingCell: View {
  let cell: ReadingsModel.Cell

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(cell.label)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(cell.value)
          .font(cell.isKey ? Typography.title : Typography.secondary)
        if let unit = cell.unit {
          Text(unit)
            .font(Typography.caption)
            .foregroundStyle(.secondary)
        }
      }
    }
    .lineLimit(1)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(cell.spoken)
  }
}
