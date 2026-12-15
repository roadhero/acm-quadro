import QuadroAppCore
import SwiftUI

/// The switch that turns the strip on and off, in the header of the
/// Lighting page where a fan page has the name field. It edits the draft:
/// the LEDs change when the draft is written.
struct StripSwitch: View {
  private static let field = FieldID.strip(.isOn)

  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(device: DeviceModel) {
    self.device = device
  }

  var body: some View {
    let shown = FieldPresentation.make(
      Self.field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: LightingCopy.stripSwitchHelp, locale: locale)
    let isOn = device.draft.value(of: Self.field) == .flag(true)
    HStack(spacing: 0) {
      toggle(shown, isOn: isOn)
      // A lighting setting like the others, and marked as they are.
      if shown.showsUnproven { FieldMarker(field: Self.field) }
    }
  }

  private func toggle(_ shown: FieldPresentation, isOn: Bool) -> some View {
    Toggle(isOn: binding) {
      Text(LightingCopy.stripSwitch(isOn: isOn))
        // "Off" takes the room of "On": the controls after it stay put.
        .frame(minWidth: 24, alignment: .leading)
    }
    .toggleStyle(.switch)
    .controlSize(.small)
    .disabled(!shown.isEditable)
    .help(LightingCopy.stripSwitchHelp)
    .takesPendingFocus(for: Self.field, isEditable: shown.isEditable)
    .accessibilityLabel(LightingCopy.stripSwitchSpoken(isOn: isOn))
    .accessibilityHint(LightingCopy.stripSwitchHelp)
    .fixedSize()
  }

  private var binding: Binding<Bool> {
    Binding(
      get: { device.draft.value(of: Self.field) == .flag(true) },
      set: { isOn in
        // A draft that takes no edit now leaves the switch on its value.
        _ = FieldCommit.choose(
          .flag(isOn), for: Self.field, in: device.draft, window: root.window)
      })
  }
}
