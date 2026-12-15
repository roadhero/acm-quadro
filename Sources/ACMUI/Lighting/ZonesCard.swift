import QuadroAppCore
import QuadroKit
import SwiftUI

/// The eight zones of the strip, one row each in record order, with a lane
/// for each on the LED axis. A zone is selected here, set up, removed and
/// moved, and its range dragged or moved with the keyboard. Everything
/// edits the draft; the LEDs change when the draft is written.
struct ZonesCard: View {
  /// The card's inset at either side, which the axis's width allows for.
  nonisolated static let inset = CGFloat(LEDAxis.cardInset)
  nonisolated static let numberColumn: CGFloat = 16
  nonisolated static let ledsColumn: CGFloat = 56
  /// What the page takes of the window beside the card at the default
  /// size: under the window width where the label column narrows, the
  /// card is this much narrower than the window.
  nonisolated static let windowBesideTheCard: CGFloat = 280

  /// The label column for a card `width` wide.
  nonisolated static func labelColumn(cardWidth width: CGFloat) -> CGFloat {
    Metrics.zoneLabelColumn(windowWidth: width + windowBesideTheCard)
  }

  /// The axis of a card `width` wide for a strip of `count` LEDs.
  nonisolated static func axis(cardWidth width: CGFloat, count: Int) -> LEDAxis {
    LEDAxis(
      width: LEDAxis.width(
        inCard: Double(width), labelColumn: Double(labelColumn(cardWidth: width))),
      count: count)
  }

  private let device: DeviceModel
  private let onTheStrip: Int
  @Environment(AppRoot.self) private var root
  private var say: ZoneActions.Announce { root.environment.announce }

  /// `onTheStrip` is how many LEDs the strip is said to have.
  init(device: DeviceModel, onTheStrip: Int) {
    self.device = device
    self.onTheStrip = onTheStrip
  }

  var body: some View {
    if let content = device.draft.content, content.config.lighting != nil {
      let model = ZonesModel.make(
        content: content, selected: root.window.lightingSelection(of: device.id).zone,
        onTheStrip: onTheStrip, isEditable: !device.draft.isLocked && device.isAttached)
      VStack(alignment: .leading, spacing: Metrics.groupTitleGap) {
        Text(LightingCopy.zonesTitle)
          .font(Typography.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.leading, FormRowMetrics.horizontalPadding)
          .accessibilityAddTraits(.isHeader)
        Card {
          GeometryReader { space in
            card(model, width: space.size.width)
          }
          .frame(height: Self.height(rows: model.rows.count))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// Buttons, column heads, the rows and the hint's two lines.
  nonisolated static func height(rows: Int) -> CGFloat {
    2 * 12 + 24 + 24 + CGFloat(rows) * Metrics.zoneRow + 8 + 2 * 14
  }

  private func card(_ model: ZonesModel, width: CGFloat) -> some View {
    let labels = Self.labelColumn(cardWidth: width)
    let axis = Self.axis(cardWidth: width, count: onTheStrip)
    return VStack(alignment: .leading, spacing: 0) {
      toolbar(model)
        .frame(height: 24)
      HStack(spacing: 0) {
        heads
          .frame(width: labels, alignment: .leading)
        Color.clear.frame(width: Metrics.ledAxisGap)
        ruler(axis)
      }
      .frame(height: 24)
      HStack(alignment: .top, spacing: 0) {
        VStack(spacing: 0) {
          ForEach(model.rows) { row in label(row, model: model) }
        }
        .frame(width: labels)
        Color.clear.frame(width: Metrics.ledAxisGap, height: 1)
        ZoneLanes(device: device, model: model, axis: axis)
      }
      Text(LightingCopy.lanesHint)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }
    .padding(.horizontal, Self.inset)
    .padding(.vertical, 12)
  }

  private func toolbar(_ model: ZonesModel) -> some View {
    HStack(spacing: Metrics.gap) {
      Button(LightingCopy.setUpZone) { ZoneActions.setUp(device, in: root.window, saying: say) }
        .disabled(!model.canSetUp)
      Button(LightingCopy.remove) { ZoneActions.remove(device, in: root.window, saying: say) }
        .disabled(!model.canRemove)
      SmallButton(symbol: Symbols.moveUp, label: LightingCopy.moveZoneUp) {
        ZoneActions.move(.up, device, in: root.window, saying: say)
      }
      .disabled(!model.canMoveUp)
      SmallButton(symbol: Symbols.moveDown, label: LightingCopy.moveZoneDown) {
        ZoneActions.move(.down, device, in: root.window, saying: say)
      }
      .disabled(!model.canMoveDown)
      Spacer(minLength: Metrics.gap)
      // Which of two zones shows is a setting like the others: said as a
      // fact only once it is confirmed, and marked until then.
      let isConfirmed = root.model.proven.isProven(.zoneOrder)
      let says = LightingCopy.whichZoneShows(isConfirmed: isConfirmed)
      HStack(spacing: 4) {
        if !isConfirmed {
          Image(symbol: Symbols.unproven).accessibilityHidden(true)
        }
        Text(says).lineLimit(1)
      }
      .font(Typography.caption)
      .foregroundStyle(.secondary)
      .help(isConfirmed ? says : "\(says) \(LightingCopy.zoneOrderNotSeen)")
      .accessibilityElement(children: .combine)
    }
    .controlSize(.small)
  }

  private var heads: some View {
    HStack(spacing: Metrics.gap) {
      Text(LightingCopy.numberColumn).frame(width: Self.numberColumn, alignment: .leading)
      Text(LightingCopy.effectColumn)
      Spacer(minLength: 0)
      Text(LightingCopy.ledsColumn).frame(width: Self.ledsColumn, alignment: .trailing)
    }
    .font(Typography.caption)
    .foregroundStyle(.secondary)
    .accessibilityHidden(true)
  }

  /// The LEDs whose number the ruler over the lanes carries: the preview's,
  /// so that the last LED's number is not drawn on its neighbour's.
  nonisolated static func rulerNumbers(on axis: LEDAxis) -> [Int] {
    PreviewRuler.numbers(on: axis)
  }

  /// The numbers of the ruler over the lanes, each at its LED.
  private func ruler(_ axis: LEDAxis) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(Self.rulerNumbers(on: axis), id: \.self) { led in
        Text(verbatim: "\(led)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
          .fixedSize()
          .offset(x: axis.leadingEdge(of: led))
      }
    }
    .frame(width: axis.width, height: Metrics.ledRuler, alignment: .topLeading)
    .accessibilityHidden(true)
  }

  private func label(_ row: ZonesModel.Row, model: ZonesModel) -> some View {
    HStack(spacing: Metrics.gap) {
      Text(verbatim: "\(row.zone + 1)")
        .monospacedDigit()
        .frame(width: Self.numberColumn, alignment: .leading)
      names(row)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(row.leds)
        .monospacedDigit()
        .frame(width: Self.ledsColumn, alignment: .trailing)
    }
    .frame(height: Metrics.zoneRow)
    .padding(.leading, 6)
    .background {
      if row.isSelected {
        RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.15))
      }
    }
    .overlay(alignment: .leading) {
      // Selection is more than a colour: a bar at the row's start.
      if row.isSelected {
        Rectangle().fill(Color.accentColor).frame(width: 3)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture { ZoneActions.select(row.zone, of: device, in: root.window) }
    .help(row.spoken)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken)
    .accessibilityAddTraits(row.isSelected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction { ZoneActions.select(row.zone, of: device, in: root.window) }
    .modifier(
      RowActions(
        row: row, device: device, count: model.rows.count, isEditable: model.takesEdits))
  }
}

extension ZonesCard {
  /// The least of a zone's name that is worth showing: a few letters and
  /// the mark that it is cut. With less room the name is left out.
  nonisolated static let leastName: CGFloat = 40

  /// The effect and, after it, the zone's name, in what the row has left
  /// between the number and the LEDs. The name gives way first: it is cut,
  /// then left out. Only where the effect's name alone is too long for the
  /// row is that cut too; the row's help tag has both whole.
  @ViewBuilder fileprivate func names(_ row: ZonesModel.Row) -> some View {
    let effect = Text(row.effect).foregroundStyle(row.isInUse ? .primary : .secondary)
    let name = Text(row.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
    if row.name.isEmpty {
      effect.lineLimit(1).truncationMode(.tail)
    } else {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: Metrics.gap) {
          effect.fixedSize()
          name.fixedSize()
        }
        // The name cut: it is offered at its least and takes what is left.
        HStack(spacing: Metrics.gap) {
          effect.fixedSize()
          name.frame(minWidth: Self.leastName, idealWidth: Self.leastName, alignment: .leading)
        }
        effect.fixedSize()
        effect.lineLimit(1).truncationMode(.tail)
          .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}

/// Which actions a row offers, by their names.
enum ZoneRowActions {
  static func names(zone: Int, isInUse: Bool, count: Int, isEditable: Bool) -> [String] {
    guard isEditable else { return [] }
    // No place above the first row, none below the last.
    return (zone > 0 ? [LightingCopy.moveUp] : [])
      + (zone < count - 1 ? [LightingCopy.moveDown] : [])
      + [isInUse ? LightingCopy.remove : LightingCopy.setUp]
  }
}

/// The actions of a row for assistive technology: each selects the row
/// and does what the card's button does. Offered only where the button of
/// that row could be pressed.
private struct RowActions: ViewModifier {
  let row: ZonesModel.Row
  let device: DeviceModel
  let count: Int
  let isEditable: Bool
  @Environment(AppRoot.self) private var root

  private func act(
    _ action: @MainActor (DeviceModel, WindowState, ZoneActions.Announce) -> Void
  ) {
    ZoneActions.select(row.zone, of: device, in: root.window)
    action(device, root.window, root.environment.announce)
  }

  func body(content: Content) -> some View {
    let offered = ZoneRowActions.names(
      zone: row.zone, isInUse: row.isInUse, count: count, isEditable: isEditable)
    content
      .modifier(
        NamedAction(name: LightingCopy.moveUp, isOffered: offered.contains(LightingCopy.moveUp)) {
          act { ZoneActions.move(.up, $0, in: $1, saying: $2) }
        }
      )
      .modifier(
        NamedAction(
          name: LightingCopy.moveDown, isOffered: offered.contains(LightingCopy.moveDown)
        ) {
          act { ZoneActions.move(.down, $0, in: $1, saying: $2) }
        }
      )
      .modifier(
        NamedAction(
          name: row.isInUse ? LightingCopy.remove : LightingCopy.setUp, isOffered: isEditable
        ) {
          act {
            row.isInUse
              ? ZoneActions.remove($0, in: $1, saying: $2)
              : ZoneActions.setUp($0, in: $1, saying: $2)
          }
        })
  }
}

/// One named action for assistive technology, there only while it does
/// something.
private struct NamedAction: ViewModifier {
  let name: String
  let isOffered: Bool
  let action: () -> Void

  func body(content: Content) -> some View {
    if isOffered {
      content.accessibilityAction(named: Text(verbatim: name), action)
    } else {
      content
    }
  }
}
