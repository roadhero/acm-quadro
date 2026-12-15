import QuadroAppCore
import SwiftUI

/// What the list of unwritten changes holds: the groups of the review,
/// without its predictions.
struct ChangesPopoverModel: Equatable {
  /// "3 changes, not yet written".
  var heading: String
  var groups: [ChangeRows.Group]

  /// `changes` are the draft's, from `device` to `draft`.
  static func make(
    device: DraftContent, draft: DraftContent, changes: [FieldChange], locale: Locale
  ) -> ChangesPopoverModel {
    ChangesPopoverModel(
      heading: heading(changes.countedChanges(in: draft)),
      groups: ChangeRows.groups(
        device: device, target: draft, changes: changes, live: nil, locale: locale))
  }

  /// The count as the header's pill says it, and that nothing of it is on
  /// the device yet.
  static func heading(_ count: Int) -> String {
    HeaderModel.pill(count).map { "\($0), not yet written" } ?? "No unwritten changes"
  }

  /// What a row shows in the three columns. A changed curve is "Curve"
  /// with the number of its points as what the draft holds.
  static func columns(of row: ChangeRows.Row) -> (label: String, old: String, new: String) {
    (row.curve == nil ? row.label : "Curve", row.old, row.new)
  }

  /// The control a row's click goes to. A setting the fan's mode does not
  /// show is answered by the page, which goes to the mode picker.
  static func target(of row: ChangeRows.Row) -> FocusTarget {
    switch row.id {
    case .field(.fan(_, .mode)): .mode
    case .field(let field): .field(field)
    case .curve: .chart
    case .point(_, let point): .tableCell(point: point, isOutput: true)
    // The lighting's rows stand for several fields: the first of them.
    case .zoneOrder(let zone, _): .field(.light(zone, .effect))
    case .leds(let zone): .field(.light(zone, .firstLED))
    case .colours(let zone): .field(.light(zone, .effect))
    case .colour(let zone, let slot): .field(.light(zone, .hue(slot: slot)))
    case .followsSensor(let zone, let second):
      .field(.light(zone, second ? .secondFollows : .firstFollows))
    case .detail(let field): .field(field)
    }
  }
}

/// The unwritten changes, from the header's pill.
struct ChangesPopover: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(device: DeviceModel) {
    self.device = device
  }

  /// The narrower value columns of the popover.
  private static let valueColumn: CGFloat = 104
  /// The list scrolls beyond this.
  private static let listMaximum: CGFloat = 420
  private static let sidePadding: CGFloat = 16
  /// The width the scroll view offers the list: less than the popover's
  /// by a scroller that stands beside the list.
  @State private var listWidth: CGFloat = 0

  private var model: ChangesPopoverModel? {
    guard let held = device.draft.device, let draft = device.draft.content else { return nil }
    return ChangesPopoverModel.make(
      device: held, draft: draft, changes: device.draft.changes, locale: locale)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let model {
        columns(model.heading, "On device", "Draft")
          .font(Typography.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(height: 16)
          // Over the list's columns, also when a scroller stands beside the list.
          .padding(
            .trailing,
            ListScrollerInset.width(
              outer: Metrics.changesPopover - 2 * Self.sidePadding, offered: listWidth))
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(model.groups) { group in
              Text(group.title)
                .fontWeight(.semibold)
                .frame(height: Metrics.row)
                .padding(.top, Metrics.gap)
                .accessibilityAddTraits(.isHeader)
              ForEach(group.rows) { row in
                Divider()
                Button {
                  // Showing a page closes what is open over it.
                  root.window.show(
                    group.page, on: device.id, focusing: ChangesPopoverModel.target(of: row))
                } label: {
                  rowLabel(row)
                }
                .buttonStyle(PopoverRowStyle())
                // The rows stand flush with the heading above them.
                .padding(.horizontal, -6)
                .accessibilityLabel(row.spoken)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
          } action: { width in
            listWidth = width
          }
        }
        .frame(maxHeight: Self.listMaximum)
      }
    }
    .padding(.horizontal, Self.sidePadding)
    .padding(.vertical, 12)
    .frame(width: Metrics.changesPopover, alignment: .leading)
    .monospacedDigit()
  }

  /// A row has its two values, a changed curve the number of its points
  /// as its new one, and under them what the row notes.
  @ViewBuilder private func rowLabel(_ row: ChangeRows.Row) -> some View {
    let shown = ChangesPopoverModel.columns(of: row)
    VStack(alignment: .leading, spacing: 0) {
      columns(shown.label, shown.old, shown.new, isRow: true)
      ForEach(Array(row.notes.enumerated()), id: \.offset) { _, note in
        Text(note.text)
          .font(Typography.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .font(Typography.secondary)
  }

  private func columns(
    _ label: String, _ old: String, _ new: String, isRow: Bool = false
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
      Text(label)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(old)
        .frame(width: Self.valueColumn, alignment: .leading)
      Text(new)
        .fontWeight(isRow ? .semibold : nil)
        .frame(width: Self.valueColumn, alignment: .leading)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}
