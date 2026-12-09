import AppKit
import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// The sensors a controller can read, as the entries of its source picker.
enum SourceOptions {
  /// "None", then every sensor: "Sensor 1 — Water in · 32.7 °C", or
  /// "Sensor 4 · Not connected". The temperature is the device's reading in
  /// `live`, never one computed from the draft. A sensor that is not
  /// connected can be chosen: the draft then warns.
  ///
  /// The entries carry no reading unless the readings are renewed: not
  /// before the first report, not while the device is not connected, and
  /// not once its reports have stopped. A reading in the menu has no time
  /// beside it and would pass for the device's now.
  static func options(
    in content: DraftContent, live: StatusReport?, isAttached: Bool, liveIsStale: Bool,
    locale: Locale
  ) -> [DraftPicker.Option] {
    let renewed = isAttached && !liveIsStale ? live : nil
    let none = DraftPicker.Option(
      value: .source(ControllerSource.none), title: FieldLabels.source(.none))
    let sensors = content.config.sensorOffsets.indices.map { sensor in
      var name = ""
      if case .text(let text) = content.value(of: .sensorName(sensor)) { name = text }
      var reading: String?
      if let renewed, renewed.temperatures.indices.contains(sensor) {
        reading = renewed.temperatures[sensor].map { shown($0, locale: locale) } ?? "Not connected"
      }
      return DraftPicker.Option(
        value: .source(.sensor(sensor)),
        title: title(sensor: FieldLabels.sensor(sensor), name: name, reading: reading))
    }
    return [none] + sensors
  }

  /// The room a title has in the picker's button at its widest: the
  /// button's width less its arrows and its insets.
  static let titleRoom = Metrics.pickerMaxWidth - 44

  /// How wide the button draws `title`.
  static func drawnWidth(_ title: String) -> CGFloat {
    (title as NSString).size(
      withAttributes: [.font: NSFont.menuFont(ofSize: NSFont.systemFontSize)]
    ).width.rounded(.up)
  }

  /// "Sensor 1 — Water in · 32.7 °C". A title too wide for the button is
  /// cut at its end by the system, which takes the reading first: the name
  /// is shortened instead, "Sensor 1 — Radiator outl… · 32.7 °C", by as
  /// much as it takes. `width` says how wide a title is drawn.
  static func title(
    sensor: String, name: String, reading: String?, room: CGFloat = titleRoom,
    width: (String) -> CGFloat = drawnWidth
  ) -> String {
    func composed(_ name: String) -> String {
      sensor + (name.isEmpty ? "" : " — \(name)") + (reading.map { " · \($0)" } ?? "")
    }
    let whole = composed(name)
    guard !name.isEmpty, width(whole) > room else { return whole }
    // The longest beginning of the name that fits, and at least its
    // first character, so that the sensor still has a name.
    for kept in stride(from: name.count - 1, through: 1, by: -1) {
      let cut = composed(name.prefix(kept).trimmingCharacters(in: .whitespaces) + "…")
      if width(cut) <= room || kept == 1 { return cut }
    }
    return whole
  }

  /// "32.7 °C": a reading to one decimal, with the one minus sign of shown
  /// text, U+2212, where the format writes a hyphen.
  private static func shown(_ raw: Int, locale: Locale) -> String {
    let number = ReadingFormat.temperature(raw, locale: locale)
    return ShownNumber.with(ShownNumber.signed(number), "°C")
  }
}

/// An entry of the controller speed picker.
enum SpeedChoice: Hashable, Sendable {
  case named(ControllerSpeed)
  case userDefined
}

/// The controller speed of Target Temperature mode: a named set of the five
/// controller values, or "User defined".
///
/// The speed is no setting of the device. It is read from the five values,
/// so a change of speed is counted and marked at the values that differ and
/// not at the picker.
enum SpeedPicker {
  static let label = "Controller speed"
  static let choices: [SpeedChoice] =
    ControllerSpeed.allCases.map(SpeedChoice.named) + [.userDefined]
  /// The five values a speed sets, in the order of their rows.
  static let valueFields: [FanField] = [.p, .i, .d, .resetTime, .hysteresis]

  static func title(_ choice: SpeedChoice) -> String {
    switch choice {
    case .named(.fastest): "Fastest"
    case .named(.faster): "Faster"
    case .named(.normal): "Normal"
    case .named(.slower): "Slower"
    case .named(.slowest): "Slowest"
    case .userDefined: "User defined"
    }
  }

  /// What the picker shows: the speed whose five values the controller
  /// holds, else "User defined". `isPinnedUserDefined` is the person having
  /// chosen "User defined" over values that are still a named speed's.
  static func selection(for controller: Controller, isPinnedUserDefined: Bool) -> SpeedChoice {
    guard !isPinnedUserDefined, let speed = ControllerSpeed.matching(PIDSettings(controller))
    else { return .userDefined }
    return .named(speed)
  }

  static func caption(_ choice: SpeedChoice) -> String {
    choice == .userDefined
      ? "The five values below are editable." : "A fixed set of the five values below."
  }

  /// The title of the group of the five values.
  static func valuesTitle(_ choice: SpeedChoice) -> String {
    choice == .userDefined
      ? "Controller values" : "Controller values — set by “\(title(choice))”"
  }

  /// The five values can be edited under "User defined" only.
  static func valuesAreEditable(_ choice: SpeedChoice) -> Bool { choice == .userDefined }

  /// "Named speeds use 500–4000.": what the named speeds set `field` to.
  /// Empty for a field that is none of the five.
  static func hint(for field: FanField, fan: Int, locale: Locale) -> String {
    let values = ControllerSpeed.allCases.compactMap { value(of: field, in: $0.settings) }
    guard let lowest = values.min(), let highest = values.max() else { return "" }
    let range = Wording(locale: locale).range(lowest...highest, of: .fan(fan, field))
    return "Named speeds use \(range)."
  }

  /// Chooses an entry, and says whether "User defined" is pinned from then
  /// on. A named speed sets the five values as one edit of the draft;
  /// "User defined" changes nothing and opens the values for editing.
  @MainActor static func choose(
    _ choice: SpeedChoice, fan: Int, in draft: Draft, window: WindowState
  ) -> Bool {
    guard case .named(let speed) = choice else { return true }
    window.commitPendingEdit()
    do {
      try draft.edit(.speed(fan: fan)) { config in
        guard config.fans.indices.contains(fan) else { return }
        config.fans[fan].controller.apply(speed)
      }
    } catch {
      // A draft that takes no edit now leaves the picker on its values.
    }
    return false
  }

  private static func value(of field: FanField, in settings: PIDSettings) -> Int? {
    switch field {
    case .p: settings.p
    case .i: settings.i
    case .d: settings.d
    case .resetTime: settings.resetTime
    case .hysteresis: settings.hysteresis
    default: nil
    }
  }
}

/// The row that says which sensor a fan's controller reads, directly under
/// the mode picker in Target Temperature mode and in Curve mode: one row
/// for both, so that the two say and do the same.
struct SourceRow: View {
  static let hint = "The sensor this controller reads."

  let fan: Int
  let device: DeviceModel
  @Environment(\.locale) private var locale

  /// The entries of the row's menu for `device` as it is now: with its
  /// readings only while it is attached and they are renewed.
  @MainActor static func options(
    of device: DeviceModel, content: DraftContent, locale: Locale
  ) -> [DraftPicker.Option] {
    SourceOptions.options(
      in: content, live: device.live, isAttached: device.isAttached,
      liveIsStale: device.liveIsStale, locale: locale)
  }

  var body: some View {
    if let content = device.draft.content {
      DraftPicker(
        .fan(fan, .source), device: device, label: FieldLabels.label(.fan(fan, .source)),
        hint: Self.hint, options: Self.options(of: device, content: content, locale: locale))
    }
  }
}

/// The settings of Target Temperature mode. It shows no prediction: what
/// the device's controller will ask for cannot be computed from the draft.
struct TargetForm: View {
  static let groupTitle = "Target temperature"
  /// That the controller does so has not been observed: "intended".
  static let targetHint = "The controller is intended to keep the sensor at this temperature."

  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  /// "User defined" chosen over values that are still a named speed's.
  @State private var isPinnedUserDefined = false

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  var body: some View {
    if let content = device.draft.content, content.config.fans.indices.contains(fan) {
      let choice = SpeedPicker.selection(
        for: content.config.fans[fan].controller, isPinnedUserDefined: isPinnedUserDefined)
      FormGroup(Self.groupTitle) {
        DraftField(
          .fan(fan, .targetTemperature), device: device,
          label: FieldLabels.label(.fan(fan, .targetTemperature)), hint: Self.targetHint)
        FormRow(label: SpeedPicker.label, caption: SpeedPicker.caption(choice)) {
          speedPicker(choice)
        }
      }
      FormGroup(SpeedPicker.valuesTitle(choice)) {
        ForEach(SpeedPicker.valueFields, id: \.self) { value in
          DraftField(
            .fan(fan, value), device: device, label: FieldLabels.label(.fan(fan, value)),
            // A factor has no unit. A blank one keeps the unit's place, so
            // the five fields end on one line.
            unit: FieldLabels.unit(.fan(fan, value)) ?? " ",
            hint: SpeedPicker.hint(for: value, fan: fan, locale: locale)
          )
          .disabled(!SpeedPicker.valuesAreEditable(choice))
        }
      }
    }
  }

  private func speedPicker(_ choice: SpeedChoice) -> some View {
    Picker(SpeedPicker.label, selection: speed(choice)) {
      ForEach(SpeedPicker.choices, id: \.self) { entry in
        Text(SpeedPicker.title(entry)).tag(entry)
      }
    }
    .labelsHidden()
    .pickerStyle(.menu)
    .fixedSize()
    .disabled(device.draft.isLocked || !device.isAttached)
    // The picker's title is its label; one more would be said twice.
    .accessibilityValue(SpeedPicker.title(choice))
    .accessibilityHint(SpeedPicker.caption(choice))
  }

  private func speed(_ choice: SpeedChoice) -> Binding<SpeedChoice> {
    Binding(
      get: { choice },
      set: { entry in
        isPinnedUserDefined = SpeedPicker.choose(
          entry, fan: fan, in: device.draft, window: root.window)
      })
  }
}
