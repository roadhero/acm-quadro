import QuadroAppCore
import QuadroKit
import SwiftUI

/// The editor of the selected zone: its name, its effect and its LEDs, and
/// the settings of the effect as the catalogue lists them. Every control
/// edits the draft; the LEDs change when the draft is written.
struct ZoneEditor: View {
  private let device: DeviceModel
  private let onTheStrip: Int
  @Environment(AppRoot.self) private var root

  init(device: DeviceModel, onTheStrip: Int) {
    self.device = device
    self.onTheStrip = onTheStrip
  }

  var body: some View {
    ZoneEditorForZone(
      device: device, zone: root.window.lightingSelection(of: device.id).zone,
      onTheStrip: onTheStrip)
  }
}

/// The editor of zone `zone`, whichever the window has selected.
struct ZoneEditorForZone: View {
  let device: DeviceModel
  let zone: Int
  var onTheStrip = Lighting.ledLimit
  @Environment(AppRoot.self) private var root
  private var say: ZoneActions.Announce { root.environment.announce }
  /// The effect the zone had before the last choice, for the picker's
  /// caption while that choice is the step Undo takes back.
  @State private var replaced: (zone: Int, effect: String)?

  /// The steps or parts of the zone's effect as the editor shows them:
  /// with the readings, and with what "Preview at" asks for in the place
  /// of one, so that the row stands on the value the preview is fed.
  @MainActor static func steps(
    zone: Int, content: DraftContent, device: DeviceModel, window: WindowState
  ) -> StepsModel? {
    StepsModel.make(
      zone: zone, content: content, live: device.live,
      previewAt: { window.previewValue(of: $0, on: device.id) })
  }

  var body: some View {
    if let content = device.draft.content,
      let model = ZoneEditorModel.make(
        zone: zone, content: content, held: device.draft.device, onTheStrip: onTheStrip)
    {
      VStack(alignment: .leading, spacing: Metrics.groupGap) {
        switch model.state {
        case .notUsed: notUsed(model)
        case .kept(let note):
          zoneGroup(model, note: note)
        case .editable:
          zoneGroup(model, note: "")
          // An effect that shows a sensor's value begins with that sensor.
          if let steps = Self.steps(
            zone: model.zone, content: content, device: device, window: root.window)
          {
            StepsForm(device: device, model: steps)
          }
          if !model.colours.isEmpty || model.hasColourList {
            FormGroup(model.colourGroup) {
              ForEach(model.colours) { colour in
                ZoneColourRow(zone: model.zone, device: device, colour: colour)
              }
              if model.hasColourList {
                ZoneColourListRow(zone: model.zone, device: device, note: model.colourListNote)
              }
              ForEach(model.limits) { control in row(control) }
            }
          }
          if !model.motion.isEmpty {
            FormGroup(LightingCopy.motionGroup) {
              ForEach(model.motion) { control in row(control) }
            }
          }
          if !model.options.isEmpty {
            FormGroup(LightingCopy.optionsGroup) {
              ForEach(model.options) { control in row(control) }
            }
          }
          if let follow = FollowSensorModel.make(
            zone: model.zone, content: content, live: device.live,
            previewAt: { root.window.previewValue(of: $0, on: device.id) })
          {
            FollowSensorForm(device: device, model: follow)
          }
        }
      }
      // Another zone's editor starts with a state of its own.
      .id(zone)
    }
  }

  private func notUsed(_ model: ZoneEditorModel) -> some View {
    FormGroup(model.title) {
      FormRow(label: LightingCopy.zoneIsNotUsed(model.zone + 1)) {
        Button(LightingCopy.setUpZone) { ZoneActions.setUp(device, in: root.window, saying: say) }
          .disabled(device.draft.isLocked || !device.isAttached)
      }
    }
  }

  private func zoneGroup(_ model: ZoneEditorModel, note: String) -> some View {
    FormGroup(model.title) {
      DraftField(
        .light(model.zone, .name), device: device, label: LightingCopy.name,
        hint: FieldLabels.nameHint, width: 220)
      EffectPicker(
        zone: model.zone, device: device,
        caption: caption(model, note: note)
      ) { old in replaced = (model.zone, old) }
      ZoneLEDsRow(zone: model.zone, device: device, model: model)
    }
  }

  /// The picker's line: why the effect is only carried; else, while the
  /// choice of this effect is what Undo takes back, what that choice did;
  /// else what the effect does.
  private func caption(_ model: ZoneEditorModel, note: String) -> String {
    if !note.isEmpty { return note }
    if let replaced, replaced.zone == model.zone,
      device.draft.undoLabel == .chooseEffect(zone: model.zone), replaced.effect != model.effect
    {
      return LightingCopy.effectChosen(model.effect, inPlaceOf: replaced.effect)
    }
    return model.effectCaption
  }

  @ViewBuilder private func row(_ control: ZoneEditorModel.Control) -> some View {
    switch control.kind {
    case .slider(let range):
      SliderFieldRow(
        control.field, in: range, device: device, label: control.label, hint: control.note)
    case .number:
      DraftField(
        control.field, device: device, label: control.label, hint: control.note,
        step: control.step)
    case .toggle:
      DraftToggle(control.field, device: device, label: control.label, hint: "")
    }
  }
}

/// The pop-up of a zone's effect: the three sections and the effects that
/// run with no computer. Choosing one gives the zone that effect's initial
/// settings in one step and keeps its name and its LEDs.
struct EffectPicker: View {
  let zone: Int
  let device: DeviceModel
  let caption: String
  /// Called with the name of the effect the zone had, once another was
  /// chosen.
  let chosen: (String) -> Void

  private var field: FieldID { .light(zone, .effect) }

  var body: some View {
    let before = device.draft.value(of: field)
    DraftPicker(
      field, device: device, label: LightingCopy.effect, hint: caption,
      options: ZoneEditorModel.effectOptions
    )
    .onChange(of: device.draft.value(of: field)) { old, new in
      guard old != new, case .effect(let kind) = old else { return }
      chosen(EffectLabels.listed(kind))
    }
    .id(before == nil)
  }
}

/// "LEDs": First and Last in one row. What is entered is one step of the
/// draft when the field is left, Return is pressed or the window enters
/// what is typed; what is not a range a zone can have is said in the page's
/// row, and the field shows the stored LED again.
struct ZoneLEDsRow: View {
  let zone: Int
  let device: DeviceModel
  let model: ZoneEditorModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @State private var editor = ZoneLEDsEditor()
  @FocusState private var focus: ZoneLEDsEditor.End?

  private var context: ZoneLEDsEditor.Context {
    .init(zone: zone, device: device, window: root.window)
  }

  var body: some View {
    let field = FieldID.light(zone, .firstLED)
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: model.ledsCaption, locale: locale)
    let count = FieldPresentation.make(
      .light(zone, .ledCount), draft: device.draft, isAttached: device.isAttached,
      proven: root.model.proven, suppressMarkers: false, hint: "", locale: locale)
    let editor = Bindable(editor)
    FormRow(
      label: LightingCopy.leds, caption: shown.caption, tone: shown.tone,
      isChanged: shown.isChanged || count.isChanged,
      unproven: shown.showsUnproven ? field : nil
    ) {
      HStack(spacing: Metrics.gap) {
        entry(LightingCopy.first, text: editor.first, end: .first)
        entry(LightingCopy.last, text: editor.last, end: .last)
      }
      .disabled(!shown.isEditable || !model.ledsAreEditable)
    }
    .onChange(of: [model.first, model.last], initial: true) { _, _ in
      self.editor.show(context)
    }
    .onChange(of: focus) { old, new in
      if old != nil { self.editor.blur(context) }
      if let new { self.editor.focus(new, context) }
    }
    .onDisappear { self.editor.blur(context) }
  }

  private func entry(_ label: String, text: Binding<String>, end: ZoneLEDsEditor.End)
    -> some View
  {
    HStack(spacing: 4) {
      Text(label).foregroundStyle(.secondary).accessibilityHidden(true)
      TextField(label, text: text)
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .frame(width: Metrics.numberField)
        .focused($focus, equals: end)
        .onChange(of: text.wrappedValue) { _, _ in editor.typed(context) }
        .onSubmit { editor.enter(context) }
        .onExitCommand { editor.show(context) }
        .accessibilityLabel("\(LightingCopy.zone(zone + 1)), \(label) LED")
    }
  }
}

/// One colour of a zone's effect: its well, which opens the colour's
/// popover. The row is marked changed when any of the colour's three
/// numbers is.
struct ZoneColourRow: View {
  let zone: Int
  let device: DeviceModel
  let colour: ZoneEditorModel.Colour
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @State private var isOpen = false

  /// Whether a part of the colour in `slot` differs from the device's.
  @MainActor static func isChanged(zone: Int, slot: Int, in draft: Draft) -> Bool {
    draft.changes.contains { change in
      switch change.field {
      case .light(zone, .hue(slot)), .light(zone, .saturation(slot)), .light(zone, .value(slot)):
        true
      default: false
      }
    }
  }

  var body: some View {
    let field = FieldID.light(zone, .hue(slot: colour.slot))
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: colour.note, locale: locale)
    let editing = ColourEditing(draft: device.draft, zone: zone, slot: colour.slot)
    FormRow(
      label: colour.label, caption: colour.note,
      isChanged: Self.isChanged(zone: zone, slot: colour.slot, in: device.draft),
      unproven: shown.showsUnproven ? field : nil
    ) {
      if let value = editing.value {
        // The well opens also where the zone takes no edit now, so that
        // what the colour saves as can be read; the popover asks for
        // itself whether its colour takes an edit, and then takes none.
        ColourWell(label: colour.label, colour: value) { isOpen = true }
          .rootedPopover(isPresented: $isOpen, arrowEdge: .bottom) {
            ColourPopover(title: colour.label, device: device, zone: zone, slot: colour.slot)
              .disabled(!shown.isEditable)
          }
      }
    }
  }
}

/// The effect's list of colours as one row.
struct ZoneColourListRow: View {
  let zone: Int
  let device: DeviceModel
  /// A colour of the list that is kept as stored.
  var note = ""
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  var body: some View {
    let list = ColourListEditing(draft: device.draft, zone: zone)
    // The row is marked while any colour of the list is not yet confirmed,
    // not only its first: the marker's field is the first that is not.
    let content = device.draft.content
    let field = FieldID.light(
      zone,
      .hue(
        slot: list.slots.first {
          !root.model.proven.isProven(.light(zone, .hue(slot: $0)), in: content)
        } ?? list.slots.first ?? 0))
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: "", locale: locale)
    FormRow(
      label: LightingCopy.colourGroup(count: 2), caption: note,
      isChanged: list.slots.contains {
        ZoneColourRow.isChanged(zone: zone, slot: $0, in: device.draft)
      },
      unproven: shown.showsUnproven ? field : nil
    ) {
      ColourList(device: device, zone: zone, takesEdits: shown.isEditable)
    }
  }
}
