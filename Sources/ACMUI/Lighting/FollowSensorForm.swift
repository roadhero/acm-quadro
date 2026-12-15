import QuadroAppCore
import QuadroKit
import SwiftUI

/// The picker of what a zone follows. Choosing goes through
/// `SensorFollowing.choose`, so that a curve gets the source's usual ends
/// with it, in one step.
struct ZoneSensorPicker: View {
  let device: DeviceModel
  let model: FollowSensorModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  private var field: FieldID { .light(model.zone, .source) }

  var body: some View {
    let content = device.draft.content
    let options =
      content.map { SensorFollowing.options(in: $0, live: device.live, locale: locale) } ?? []
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: model.isOpen ? "" : model.caption, locale: locale)
    let entries = DraftPicker.entries(
      options, current: device.draft.value(of: field),
      currentTitle: FieldLabels.lightSource(model.source))
    FormRow(label: LightingCopy.sensor, field: field, presentation: shown) {
      // As wide as its entry and no wider than a picker may be, so that it
      // ends where the row's other controls end.
      HuggingUpTo(width: Metrics.pickerMaxWidth) {
        Picker(shown.spokenLabel, selection: selection(entries)) {
          ForEach(Array(entries.enumerated()), id: \.offset) { index, option in
            Text(option.title).tag(Optional(index)).disabled(!option.isEnabled)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
      }
      .disabled(!shown.isEditable)
      .takesPendingFocus(for: field, isEditable: shown.isEditable)
      .accessibilityHint(shown.spokenHint)
    }
  }

  private func selection(_ entries: [DraftPicker.Option]) -> Binding<Int?> {
    Binding(
      get: { DraftPicker.selected(entries, current: device.draft.value(of: field)) },
      set: { index in
        guard let index, entries.indices.contains(index), entries[index].isEnabled,
          case .lightSource(let source) = entries[index].value
        else { return }
        SensorFollowing.choose(source, zone: model.zone, in: device.draft, window: root.window)
      })
  }
}

/// The rows of one curve: its switch, and while it is on the sentence
/// that states the curve over its four numbers.
struct CurveRows: View {
  let device: DeviceModel
  let curve: FollowSensorModel.Curve
  let unit: String

  var body: some View {
    DraftToggle(curve.follows, device: device, label: curve.title, hint: curve.isOn ? curve.sentence : "")
    if curve.isOn {
      DraftField(curve.inputLow, device: device, label: LightingCopy.from, unit: unit)
      DraftField(
        curve.outputLow, device: device, label: "\(curve.word) \(LightingCopy.atFrom)")
      DraftField(curve.inputHigh, device: device, label: LightingCopy.to, unit: unit)
      DraftField(
        curve.outputHigh, device: device, label: "\(curve.word) \(LightingCopy.atTo)")
    }
  }
}

/// "Smoothing" and "Preview at", under the curves of a zone that follows
/// a sensor.
struct SmoothingAndPreviewRows: View {
  let device: DeviceModel
  let model: FollowSensorModel
  @Environment(AppRoot.self) private var root

  var body: some View {
    DraftField(
      .light(model.zone, .smoothingRising), device: device,
      label: "\(LightingCopy.smoothing), \(LightingCopy.rising.lowercased())",
      hint: LightingCopy.smoothingCaption)
    DraftField(
      .light(model.zone, .smoothingFalling), device: device,
      label: "\(LightingCopy.smoothing), \(LightingCopy.falling.lowercased())")
    if let preview = model.preview {
      PreviewAtRow(device: device, source: model.source, preview: preview, unit: model.unit)
    }
  }
}

/// What a number typed into "Preview at" asks for.
enum PreviewAtEntry: Equatable {
  /// Nothing typed, or the number that stands there.
  case unchanged
  case set(Int)
  /// Not a whole number, or outside the slider's span: said, and the
  /// preview stays as it is.
  case refused(String)

  /// `text` typed over `shown`, for a source whose values are in `unit`,
  /// within `range`.
  static func enter(_ text: String, over shown: Int, in range: ClosedRange<Int>, unit: String)
    -> PreviewAtEntry
  {
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty else { return .unchanged }
    // A minus as the app shows one is a minus as a keyboard types one.
    let plain = typed.replacingOccurrences(of: ShownNumber.minus, with: "-")
    let isWhole =
      !plain.isEmpty
      && plain.dropFirst(plain.hasPrefix("-") ? 1 : 0).allSatisfy { ("0"..."9").contains($0) }
      && plain != "-"
    guard isWhole, let number = Int(plain) else {
      return .refused("“\(typed)” is not a whole number. \(notChanged)")
    }
    guard number != shown else { return .unchanged }
    guard range.contains(number) else {
      func said(_ value: Int) -> String { ShownNumber.signed(String(value)) }
      func with(_ number: String) -> String {
        unit.isEmpty ? number : ShownNumber.with(number, unit)
      }
      let low = said(range.lowerBound)
      let high = said(range.upperBound)
      // A dash after a minus sign reads as a second one.
      let span = range.lowerBound < 0 ? "\(low) to \(high)" : "\(low)–\(high)"
      return .refused("\(with(said(number))) is out of range: enter \(with(span)). \(notChanged)")
    }
    return .set(number)
  }

  private static let notChanged = "The preview was not changed."

  /// Gives the window what was typed: a number for the preview, or the
  /// sentence of a refusal in the page's row. No part of the draft.
  @MainActor static func apply(
    _ entry: PreviewAtEntry, to source: LightSource, on serial: String, in window: WindowState
  ) {
    switch entry {
    case .unchanged: break
    case .set(let number): window.setPreviewValue(number, of: source, on: serial)
    case .refused(let sentence): window.notice = .refused(sentence, ofTypedValue: true)
    }
  }
}

/// "Preview at": the value the preview shows the zone's sensor at. The
/// window's own: no changed dot, no undo, in no review, never sent. It
/// works while the device is away.
struct PreviewAtRow: View {
  let device: DeviceModel
  let source: LightSource
  let preview: FollowSensorModel.Preview
  let unit: String
  @Environment(AppRoot.self) private var root
  @State private var text = ""
  @FocusState private var isFocused: Bool

  /// Where the slider stands: what was asked for, else the reading, else
  /// the middle of the span; inside the span.
  nonisolated static func position(of preview: FollowSensorModel.Preview) -> Int {
    let middle = (preview.range.lowerBound + preview.range.upperBound) / 2
    return min(
      max(preview.asked ?? preview.reading ?? middle, preview.range.lowerBound),
      preview.range.upperBound)
  }

  var body: some View {
    let value = Self.position(of: preview)
    let shown = unit.isEmpty ? "\(value)" : ShownNumber.with("\(value)", unit)
    FormRow(label: LightingCopy.previewAt, caption: LightingCopy.previewAtCaption) {
      HStack(spacing: Metrics.gap) {
        Slider(
          value: Binding(
            get: { Double(value) },
            set: {
              guard $0.isFinite else { return }
              root.window.setPreviewValue(Int($0.rounded()), of: source, on: device.id)
            }),
          in: Double(preview.range.lowerBound)...Double(preview.range.upperBound)
        )
        .frame(width: Metrics.slider)
        .accessibilityLabel(LightingCopy.previewAt)
        .accessibilityValue(shown)
        // The same number, typed: for a value the slider does not stop on,
        // and for the keyboard.
        HStack(spacing: 3) {
          TextField(LightingCopy.previewAt, text: $text)
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: Metrics.numberField)
            .focused($isFocused)
            .onSubmit { enter(over: value) }
            .onExitCommand { text = String(value) }
            .onChange(of: isFocused) { _, focused in if !focused { enter(over: value) } }
            .accessibilityLabel(LightingCopy.previewAt)
            .accessibilityHint(LightingCopy.previewAtCaption)
          if !unit.isEmpty {
            Text(unit)
              .foregroundStyle(.secondary)
              // Whole: the unit does not give way to the row's other controls.
              .fixedSize()
              .accessibilityHidden(true)
          }
        }
        Button(LightingCopy.useNow) {
          root.window.setPreviewValue(nil, of: source, on: device.id)
        }
        .controlSize(.small)
        .disabled(preview.asked == nil)
      }
    }
    .onChange(of: value, initial: true) { _, value in text = String(value) }
  }

  /// What is typed goes to the window, never to the draft; what is not a
  /// number of the span is said in the page's row, and the field shows
  /// again where the preview stands.
  private func enter(over value: Int) {
    PreviewAtEntry.apply(
      PreviewAtEntry.enter(text, over: value, in: preview.range, unit: unit), to: source,
      on: device.id, in: root.window)
    text = String(Self.position(of: Self.asked(preview, in: root.window, source, device.id)))
  }

  /// `preview` with what the window has been asked for since.
  private static func asked(
    _ preview: FollowSensorModel.Preview, in window: WindowState, _ source: LightSource,
    _ serial: String
  ) -> FollowSensorModel.Preview {
    var now = preview
    now.asked = window.previewValue(of: source, on: serial)
    return now
  }
}

/// The group "Follow a sensor", at the end of the editor of a still or an
/// animated effect.
struct FollowSensorForm: View {
  let device: DeviceModel
  let model: FollowSensorModel

  var body: some View {
    FormGroup(LightingCopy.followASensorGroup) {
      ZoneSensorPicker(device: device, model: model)
      if model.isOpen {
        ForEach(model.curves) { curve in
          CurveRows(device: device, curve: curve, unit: model.unit)
        }
        SmoothingAndPreviewRows(device: device, model: model)
      }
      KeptFollowingRows(lines: model.kept)
    }
  }
}

/// What follows a source the app does not know, as text: the device has
/// it and it is written back as it is.
struct KeptFollowingRows: View {
  let lines: [String]

  var body: some View {
    ForEach(lines, id: \.self) { line in
      FormRow(label: "") {
        Text(line)
          .font(Typography.secondary)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// The group "Steps" of Colour switch and "Bar" of Bar graph: the sensor,
/// the bar's two ends, one row for each step or part with its limit and
/// its colour, and the effect's own curve.
struct StepsForm: View {
  let device: DeviceModel
  let model: StepsModel
  @Environment(AppRoot.self) private var root

  var body: some View {
    FormGroup(model.title) {
      ZoneSensorPicker(device: device, model: model.sensor)
      ForEach(model.ends, id: \.field) { end in
        DraftField(end.field, device: device, label: end.label, unit: model.sensor.unit)
      }
      ForEach(model.rows) { row in StepRow(device: device, zone: model.zone, row: row, unit: model.sensor.unit) }
      FormRow(label: "") {
        HStack(spacing: Metrics.gap) {
          Button(model.addTitle) { ColourListEditing(draft: device.draft, zone: model.zone).add() }
            .disabled(!model.canAdd)
          Button(model.removeTitle) {
            ColourListEditing(draft: device.draft, zone: model.zone).removeLast()
          }
          .disabled(!model.canRemove)
        }
        .controlSize(.small)
        .disabled(device.draft.isLocked || !device.isAttached)
      }
      if model.sensor.isOpen {
        ForEach(model.sensor.curves) { curve in
          CurveRows(device: device, curve: curve, unit: model.sensor.unit)
        }
        SmoothingAndPreviewRows(device: device, model: model.sensor)
      }
    }
  }
}

/// One step or part: the limit it begins at, and its colour.
struct StepRow: View {
  let device: DeviceModel
  let zone: Int
  let row: StepsModel.Row
  let unit: String
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @State private var isOpen = false

  var body: some View {
    let field = row.limit ?? FieldID.light(zone, .hue(slot: row.slot))
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: false, hint: "", locale: locale)
    let editing = ColourEditing(draft: device.draft, zone: zone, slot: row.slot)
    FormRow(
      label: row.label, caption: shown.caption, tone: shown.tone,
      isChanged: shown.isChanged
        || ZoneColourRow.isChanged(zone: zone, slot: row.slot, in: device.draft),
      unproven: shown.showsUnproven ? field : nil
    ) {
      HStack(spacing: Metrics.gap) {
        if let limit = row.limit {
          DraftField(
            limit, device: device, label: "\(row.label), \(LightingCopy.limit.lowercased())",
            unit: unit, style: .control)
        }
        if let value = editing.value {
          // It opens also where the zone takes no edit, as every well
          // does; its popover then takes none.
          ColourWell(label: row.label, colour: value, showsHex: false) { isOpen = true }
            .rootedPopover(isPresented: $isOpen, arrowEdge: .bottom) {
              ColourPopover(title: row.label, device: device, zone: zone, slot: row.slot)
            }
        }
      }
    }
  }
}
