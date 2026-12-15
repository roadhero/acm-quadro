import QuadroAppCore
import SwiftUI

/// What a slider over a whole-number field of the draft stores.
enum FieldSliderValue {
  /// The value to store when the slider over `range` is moved to
  /// `position`: the nearest whole value. `nil` when that is shown as the
  /// value stored now, which is then left alone: the slider does not
  /// rewrite what the device holds into another value that reads the same.
  /// Back on the text of the device's value it is that value, so sliding
  /// away and back is no change.
  static func raw(
    at position: Double, in range: ClosedRange<Int>, current: Int, device: Int?,
    format: FieldFormat
  ) -> Int? {
    guard position.isFinite else { return nil }
    let moved = min(max(position, Double(range.lowerBound)), Double(range.upperBound))
    let next = Int(moved.rounded())
    if format.displaysSame(next, current) { return nil }
    if let device, format.displaysSame(next, device) { return device }
    return next
  }

  /// Where the thumb stands for `raw`: a stored value outside the range is
  /// shown at the nearer end.
  static func position(of raw: Int, in range: ClosedRange<Int>) -> Double {
    Double(min(max(raw, range.lowerBound), range.upperBound))
  }

  /// Stores what the slider at `position` stands for. During a drag the
  /// moves are one run, which the end of the drag closes: one undo step. A
  /// move outside a drag, by an arrow key or by assistive technology, is a
  /// step of its own, and closes its run itself.
  @MainActor static func move(
    to position: Double, in range: ClosedRange<Int>, field: FieldID, draft: Draft,
    isDragging: Bool
  ) {
    defer { if !isDragging { draft.endCoalescing() } }
    guard case .number(let current) = draft.value(of: field),
      let format = draft.content.map({ $0.format(of: field) }) ?? field.format
    else { return }
    // The device's value counts only where its number in that place is of
    // the same kind: another effect's number there is not this one's.
    var held: Int?
    if case .number(let raw) = draft.device?.value(of: field),
      draft.device?.format(of: field) == format
    {
      held = raw
    }
    guard
      let raw = raw(at: position, in: range, current: current, device: held, format: format)
    else { return }
    // A draft that takes no edit now leaves the slider on its value.
    try? draft.set(.number(raw), for: field, coalescing: true)
  }
}

/// A form row for a whole-number field of the draft with a slider beside
/// its number field: both show one value, and either edits it.
struct SliderFieldRow: View {
  private let field: FieldID
  private let range: ClosedRange<Int>
  private let device: DeviceModel
  private let label: String
  private let hint: String
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  /// Between the press and the release of the slider's knob.
  @State private var isDragging = false

  /// `range` is what the slider spans, in the field's stored values.
  init(
    _ field: FieldID, in range: ClosedRange<Int>, device: DeviceModel, label: String,
    hint: String = ""
  ) {
    self.field = field
    self.range = range
    self.device = device
    self.label = label
    self.hint = hint
  }

  var body: some View {
    DraftField(field, device: device, label: label, hint: hint)
      // The row is the field's own, and has no place for a second control:
      // the slider is laid over it, before the room of the field beneath.
      .overlay(alignment: .topTrailing) {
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
  }

  private var slider: some View {
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: true, hint: hint, locale: locale)
    return Slider(
      value: position, in: Double(range.lowerBound)...Double(range.upperBound)
    ) { isEditing in
      // What was typed into a field came first. A drag is one undo step.
      if isEditing { root.window.commitPendingEdit() }
      isDragging = isEditing
      device.draft.endCoalescing()
    }
    .disabled(!shown.isEditable)
    // The number field beside it says the setting and takes its steps:
    // said twice, one setting would sound like two.
    .accessibilityHidden(true)
  }

  private var position: Binding<Double> {
    Binding(
      get: {
        guard case .number(let raw) = device.draft.value(of: field) else {
          return Double(range.lowerBound)
        }
        return FieldSliderValue.position(of: raw, in: range)
      },
      set: {
        FieldSliderValue.move(
          to: $0, in: range, field: field, draft: device.draft, isDragging: isDragging)
      })
  }
}
