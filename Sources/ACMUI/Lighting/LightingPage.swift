import QuadroAppCore
import QuadroKit
import SwiftUI

/// The Lighting page of one device: the strip and its zones.
///
/// A scrolling page under the header and the rows about the device. It
/// stays as it is while the device is read again, and takes no input while
/// the device is away or being written. Every control edits the draft; the
/// LEDs change when the draft is written.
struct LightingPage: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.isPagePaused) private var isPagePaused

  init(device: DeviceModel) {
    self.device = device
  }

  var body: some View {
    VStack(spacing: 0) {
      // Pinned: it stays while the page under it scrolls.
      StripPreview(device: device, onTheStrip: root.model.stripLengths.length(for: device.id))
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.top, Metrics.pageTopPadding)
      page
    }
    // Another device's page starts with a state of its own.
    .id(Route(serial: device.id, page: .lighting))
  }

  private var page: some View {
    ScrollViewReader { proxy in
      ScrollView {
        content
          // On the content, not on the scroll view around it: asked in the
          // same pass as the fields, which also read the request.
          .onChange(of: root.window.pendingFocus, initial: true) { before, target in
            guard case .field(let field) = target, FieldLabels.page(of: field) == .lighting
            else { return }
            let window = root.window
            // A zone's field stands only in the editor of the selected
            // zone: its zone is selected first.
            // Through the zones' own action, which enters what is typed
            // first.
            var selected = false
            if case .light(let zone, _) = field {
              // No such zone: nothing to show, and nothing to ask again.
              guard (0..<Lighting.recordCount).contains(zone) else {
                window.pendingFocus = nil
                return
              }
              if window.lightingSelection(of: device.id).zone != zone {
                ZoneActions.select(zone, of: device, in: window)
                selected = window.lightingSelection(of: device.id).zone == zone
              }
            }
            // Asked for before the page or the zone's editor appeared: a
            // field that is not laid out takes no keyboard. Asked again in
            // the next turn, when it is.
            if before == target || selected {
              let route = window.route
              window.pendingFocus = nil
              RunLoop.main.perform {
                MainActor.assumeIsolated {
                  // Still this page: a request left behind would be
                  // answered by whatever page shows next.
                  if window.route == route, window.pendingFocus == nil {
                    window.pendingFocus = target
                  }
                }
              }
              return
            }
            // A field carries itself as its id. The preview is pinned
            // above the scroll view, so a field in view is clear of it.
            proxy.scrollTo(field)
            // Cleared after that pass, when every field has seen it.
            Task { @MainActor in
              if window.pendingFocus == target { window.pendingFocus = nil }
            }
          }
      }
    }
  }

  private var content: some View {
    VStack(alignment: .leading, spacing: Metrics.groupGap) {
      if LightingNotice.isShown(registry: root.model.proven, content: device.draft.content) {
        LightingNotice()
      }
      ZonesCard(device: device, onTheStrip: root.model.stripLengths.length(for: device.id))
      ZoneEditor(device: device, onTheStrip: root.model.stripLengths.length(for: device.id))
      StripGroup(device: device)
      legend
    }
    .padding(.horizontal, Metrics.pagePadding)
    .padding(.top, Metrics.pageTopPadding)
    .padding(.bottom, Metrics.pageBottomPadding)
    .frame(maxWidth: .infinity, alignment: .leading)
    .disabled(isPagePaused)
  }

  private var legend: some View {
    HStack(spacing: 4) {
      ChangedDot()
      Text(FanPage.legend)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.leading, FormRowMetrics.horizontalPadding)
  }
}

/// The line that says the lighting settings are not yet confirmed, and
/// with which symbol they are marked.
struct LightingNotice: View {
  /// The symbol's width and the gap after it.
  private static let symbolSlot: CGFloat = 18

  /// Whether the line stands: while a setting of the strip or of a zone is
  /// not confirmed, by the registry, each judged by what it is in the
  /// zone's effect. Without settings there is no page to say it on.
  @MainActor static func isShown(registry: ProvenRegistry, content: DraftContent?) -> Bool {
    guard let content, content.config.lighting != nil else { return false }
    return FieldID.all.contains { field in
      switch field {
      case .strip, .light: !registry.isProven(field, in: content)
      case .fan, .sensorOffset, .sensorName: false
      }
    }
  }

  var body: some View {
    Text(LightingCopy.notYetConfirmed)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.leading, Self.symbolSlot)
      .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
        Image(symbol: Symbols.unproven)
          .accessibilityHidden(true)
      }
      .font(Typography.caption)
      .foregroundStyle(.secondary)
      .padding(.leading, FormRowMetrics.horizontalPadding)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(LightingCopy.notYetConfirmed)
  }
}

/// The settings of the strip as a whole.
struct StripGroup: View {
  /// A byte: what "Strip brightness" stores, shown as a percentage.
  nonisolated static let brightness = 0...255

  private let device: DeviceModel

  init(device: DeviceModel) {
    self.device = device
  }

  var body: some View {
    FormGroup(LightingCopy.stripGroup) {
      SliderFieldRow(
        .strip(.brightness), in: Self.brightness, device: device,
        label: LightingCopy.stripBrightness, hint: LightingCopy.stripBrightnessCaption)
      StripLengthRow(device: device)
    }
  }
}
