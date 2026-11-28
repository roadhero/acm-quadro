import QuadroAppCore
import SwiftUI

/// The slider of the preset's output power, in raw device units.
enum PresetSlider {
  /// 0 to 100 %. A stored value outside it is shown at the nearer end.
  static let range = 0.0...10000.0

  static func position(of raw: Int) -> Double {
    min(max(Double(raw), range.lowerBound), range.upperBound)
  }

  /// The value to store when the slider is moved to `position`: a whole
  /// percentage. `nil` when that is shown as the value stored now, which is
  /// then left alone: the slider does not round what the device holds. Back
  /// on the text of the device's value it is that value, so sliding away
  /// and back is no change.
  static func raw(at position: Double, current: Int, device: Int?) -> Int? {
    let format = FieldFormat.percent
    let moved = min(max(position, range.lowerBound), range.upperBound)
    let next = Int((moved / Double(format.rawPerUnit)).rounded()) * format.rawPerUnit
    if format.displaysSame(next, current) { return nil }
    if let device, format.displaysSame(next, device) { return device }
    return next
  }

  /// Stores what the slider at `position` stands for. During a drag the
  /// moves are one run, which the end of the drag closes: one undo step. A
  /// move outside a drag, by an arrow key or by assistive technology, is a
  /// step of its own, and closes its run itself.
  @MainActor static func move(
    to position: Double, field: FieldID, in draft: Draft, isDragging: Bool
  ) {
    defer { if !isDragging { draft.endCoalescing() } }
    guard case .number(let current) = draft.value(of: field) else { return }
    var held: Int?
    if case .number(let raw) = draft.device?.value(of: field) { held = raw }
    guard let raw = raw(at: position, current: current, device: held) else { return }
    // A draft that takes no edit now leaves the slider on its value.
    try? draft.set(.number(raw), for: field, coalescing: true)
  }
}

/// The room a row's number field takes with its stepper and its unit, as
/// `DraftField` lays them out, and nothing drawn in it.
struct NumberFieldPlace: View {
  var body: some View {
    HStack(spacing: 3) {
      Color.clear.frame(width: Metrics.numberField)
      Stepper("", onIncrement: nil, onDecrement: nil).labelsHidden()
      Color.clear.frame(width: 32)
    }
    .frame(height: FormRowMetrics.line)
    .hidden()
    .allowsHitTesting(false)
  }
}

/// The settings of Power Preset mode.
struct PresetForm: View {
  static let groupTitle = "Power preset"
  static let hint = "Applied as is. Minimum and maximum power are not used."

  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  /// Between the press and the release of the slider's knob.
  @State private var isDragging = false

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  private var field: FieldID { .fan(fan, .presetPower) }

  var body: some View {
    FormGroup(Self.groupTitle) {
      DraftField(field, device: device, label: FieldLabels.label(field), hint: Self.hint)
        .overlay(alignment: .topTrailing) { sliderBesideTheField }
    }
  }

  /// The slider, on the line of the row's field and to its left.
  ///
  /// The row is the field's own, and has no place for a second control. So
  /// the slider is laid over it, before the room of the field beneath.
  private var sliderBesideTheField: some View {
    HStack(spacing: Metrics.gap) {
      slider
        .frame(width: Metrics.slider)
      NumberFieldPlace()
    }
    .frame(height: FormRowMetrics.line)
    .padding(.trailing, FormRowMetrics.horizontalPadding)
    // A form row's own padding above its line.
    .padding(.top, Metrics.formRowVerticalPadding)
  }

  private var slider: some View {
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: true, hint: Self.hint, locale: locale)
    return Slider(value: position, in: PresetSlider.range) { isEditing in
      // What was typed into a field came first. A drag is one undo step.
      if isEditing { root.window.commitPendingEdit() }
      isDragging = isEditing
      device.draft.endCoalescing()
    }
    .disabled(!shown.isEditable)
    .accessibilityLabel(shown.spokenLabel)
    .accessibilityValue(shown.spokenValue)
    .accessibilityHint(shown.spokenHint)
  }

  private var position: Binding<Double> {
    Binding(
      get: {
        guard case .number(let raw) = device.draft.value(of: field) else { return 0 }
        return PresetSlider.position(of: raw)
      },
      set: {
        PresetSlider.move(to: $0, field: field, in: device.draft, isDragging: isDragging)
      })
  }
}
