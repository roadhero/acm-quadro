import QuadroAppCore
import QuadroKit
import SwiftUI

/// The app's own editor of one colour of a zone, as a popover's content:
/// the colour, its hue in degrees, its saturation and brightness in
/// percent, its hex, and the three numbers it saves as. It works wholly
/// from the keyboard. Every change is one edit of the draft, and only the
/// part that was changed is rewritten.
struct ColourPopover: View {
  /// What the colour is called: "Colour 2", "Background".
  let title: String
  let device: DeviceModel
  let zone: Int
  let slot: Int

  @State private var hexText = ""
  @State private var hexRefusal: String?
  @FocusState private var hexHasFocus: Bool
  /// The colour the popover opened with: where a slider goes back to.
  @State private var origin: HSV?
  @State private var hexToken: WindowState.EditToken?
  @Environment(AppRoot.self) private var root
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.locale) private var locale

  /// Whether the colour takes edits now, asked each time: not while a
  /// write runs, not with the device gone, not on a zone the app only
  /// carries. The popover may be open when that changes. Without edits it
  /// shows its numbers, and no control of it takes input.
  private var takesEdits: Bool {
    FieldPresentation.make(
      .light(zone, .hue(slot: slot)), draft: device.draft, isAttached: device.isAttached,
      proven: root.model.proven, suppressMarkers: true, hint: "", locale: locale
    ).isEditable
  }

  /// Whether the popover carries "Not yet confirmed": by what the registry
  /// says of the colours of the zone's effect.
  static func showsMarker(
    _ registry: ProvenRegistry, zone: Int, slot: Int, content: DraftContent?
  ) -> Bool {
    !registry.isProven(.light(zone, .hue(slot: slot)), in: content)
  }

  /// The colour as it last was, shown on while the draft has none: the
  /// sliders do not fall to 0 when the settings go.
  @State private var last: HSV?
  private var editing: ColourEditing {
    ColourEditing(draft: device.draft, zone: zone, slot: slot, last: last)
  }

  var body: some View {
    let editing = editing
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline)
      swatch(editing.value)
      part(
        LightingCopy.hue, .hue, field: .light(zone, .hue(slot: slot)),
        shown: editing.degrees, range: 0...359, hasField: editing.degrees != nil)
      if let stored = editing.stored, editing.degrees == nil {
        // "Kept as stored" only of a hue the device has; one a preset or
        // an edit brought is said as outside its range.
        Text(
          LightingCopy.hueNote(
            stored.hue,
            deviceHasIt: device.draft.device?.value(of: .light(zone, .hue(slot: slot)))
              == .number(stored.hue)))
          .font(.caption).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      part(
        LightingCopy.saturation, .saturation, field: .light(zone, .saturation(slot: slot)),
        shown: editing.saturationPercent, range: 0...100)
      part(
        LightingCopy.brightness, .brightness, field: .light(zone, .value(slot: slot)),
        shown: editing.brightnessPercent, range: 0...100)
      hex(editing)
      if let value = editing.value {
        Text(value.numbers)
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      if Self.showsMarker(
        root.model.proven, zone: zone, slot: slot, content: device.draft.content)
      {
        HStack(spacing: 4) {
          Image(symbol: Symbols.unproven).foregroundStyle(.secondary).accessibilityHidden(true)
          Text(UnprovenMarker.title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
      }
    }
    // With no settings to edit, what is shown is the last colour, and
    // nothing takes an edit.
    .disabled(editing.stored == nil)
    .padding(12)
    .frame(width: Metrics.colourPopover, alignment: .leading)
    .onAppear {
      hexText = editing.value?.hex ?? ""
      origin = editing.stored
      last = editing.stored
    }
    // A drag that never heard that it ended must not run on into the next.
    .onDisappear {
      editing.endDrag()
      unregisterHex()
    }
    .onChange(of: editing.stored) { _, now in
      if let now { last = now }
      // What the sliders and fields did shows in the hex, unless it is
      // being typed into.
      if !hexHasFocus { hexText = editing.value?.hex ?? "" }
    }
  }

  private func swatch(_ value: ColourValue?) -> some View {
    let shape = RoundedRectangle(cornerRadius: 4)
    return ZStack {
      if let rgb = value?.rgb {
        shape.fill(Color(rgb))
      } else {
        Hatch().stroke(.secondary, lineWidth: settings.increaseContrast ? 2 : 1).clipShape(shape)
      }
      shape.strokeBorder(
        Theme.ledOutline(settings),
        lineWidth: settings.increaseContrast ? 2 : 1)
    }
    .frame(height: 24)
    .accessibilityHidden(true)
  }

  /// The labels' column, as wide as "Saturation" and "Brightness" need.
  static let labelColumn: CGFloat = 70
  /// A part's number has three digits at most.
  static let partField: CGFloat = 44

  /// One part: its label, a slider and the draft's own field for it.
  private func part(
    _ label: String, _ part: ColourEditing.Part, field: FieldID, shown: Int?,
    range: ClosedRange<Int>, hasField: Bool = true
  ) -> some View {
    HStack(spacing: 8) {
      Text(label).frame(width: Self.labelColumn, alignment: .leading)
      // As wide as the row leaves it: the label and the field are fixed.
      ColourTrack(
        label: label, spokenValue: editing.spokenValue(part),
        stops: ColourTrackStops.stops(part, of: editing.shown),
        value: shown ?? range.lowerBound, range: range,
        slide: { value, isDrag in
          editing.slide(part, to: value, from: origin, isDrag: isDrag)
        },
        ended: { editing.endDrag() }
      )
      .disabled(!takesEdits)
      if hasField {
        DraftField(
          field, device: device, label: label, width: Self.partField, style: .control)
      }
    }
  }

  private func hex(_ editing: ColourEditing) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 8) {
        Text(LightingCopy.hex).frame(width: Self.labelColumn, alignment: .leading)
        Spacer(minLength: 0)
        TextField(LightingCopy.hex, text: $hexText)
          .textFieldStyle(.roundedBorder)
          .font(.body.monospaced())
          .frame(width: 96)
          .focused($hexHasFocus)
          .onSubmit { enterHex() }
          .onExitCommand { dropHex() }
          .onChange(of: hexHasFocus) { _, has in
            if has {
              registerHex()
            } else {
              enterHex()
              unregisterHex()
            }
          }
          .onChange(of: hexText) { _, _ in root.window.noteTyping() }
          .disabled(!takesEdits)
          .accessibilityLabel(LightingCopy.hex)
      }
      if let hexRefusal {
        Text(hexRefusal)
          .font(.caption).foregroundStyle(Theme.blocked(settings))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  /// The Hex field is the window's field being edited while it has the
  /// keyboard, as every field is: what is typed is entered before a command
  /// or a navigation acts on the draft.
  private func registerHex() {
    hexToken = root.window.registerEdit(
      commit: { enterHex() }, hasTypedText: { hexIsTyped })
  }

  private func unregisterHex() {
    if let hexToken { root.window.unregisterEdit(hexToken) }
    hexToken = nil
  }

  /// Whether the field holds text that is not the colour's own hex.
  private var hexIsTyped: Bool { hexText != (editing.value?.hex ?? "") }

  /// Escape: what was typed goes, and the field shows the colour again.
  private func dropHex() {
    hexText = editing.value?.hex ?? ""
    hexRefusal = nil
    root.window.noteTyping()
  }

  private func enterHex() {
    // What was typed while the colour took edits is dropped, not entered,
    // once it takes none: the device has gone, or a write has begun.
    guard takesEdits else {
      dropHex()
      return
    }
    hexRefusal = editing.enter(hex: hexText)
    // Taken or unchanged: the field shows what is saved, which can be the
    // colour next to the one typed.
    if hexRefusal == nil { hexText = editing.value?.hex ?? "" }
    root.window.noteTyping()
  }
}
