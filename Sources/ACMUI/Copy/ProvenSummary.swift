import QuadroAppCore
import QuadroKit

/// Which settings of a channel are confirmed, as one sentence, and why a
/// marked field is not.
///
/// Everything here is read from the `ProvenRegistry` it is given, per
/// channel: a bench result changes the sentences, and no list of fields is
/// written out here. "Verified" is kept for what was read back after a
/// write, so these sentences say "confirmed".
public enum ProvenSummary: Equatable, Sendable {
  /// Every field of the channel is proven: there is no notice.
  case allConfirmed
  /// Few fields are unproven: each carries the marker, and the sentence
  /// lists them.
  case markers(sentence: String)
  /// More than half of the channel's settings are unproven: the sentence
  /// lists the proven ones, and the fields carry no marker.
  case mostUnverified(sentence: String)

  /// The head of the marker's popover.
  public static let markerTitle = "Not yet confirmed."

  /// The second half of the marker's popover for a field that is open both
  /// ways: by the registry, and in what the device does with it.
  public static let behaviourAlso = "What the device does with it has not been observed either."

  /// What the marker's popover says of a field whose place and value are
  /// confirmed while its effect on the device is not.
  public static let behaviourDetail =
    "Its value is confirmed; what the device does with it has not been observed."

  /// Whether what the device does with `field` has not been observed while
  /// the fan is in `mode`, whatever the registry holds of the field's place
  /// and value.
  ///
  /// Hold minimum power: its effect is a hypothesis; Power preset applies
  /// its value as it is and does not use it. Fallback power: its use is
  /// not established in any mode. Minimum and maximum power: the scaling
  /// is confirmed in curve mode only.
  public static func behaviourUnobserved(_ field: FanField, in mode: FanMode) -> Bool {
    switch field {
    case .holdMinPower: mode.normalized != .powerPreset
    case .fallbackPower: true
    case .minPower, .maxPower: mode.normalized == .targetTemperature
    default: false
    }
  }

  /// `mode` is the fan's mode in the draft. With it the sentence also lists
  /// the settings whose effect is not observed in that mode; without it,
  /// only what the registry holds as unproven.
  public static func make(
    fan: Int, registry: ProvenRegistry, mode: FanMode? = nil
  ) -> ProvenSummary {
    make(fan: fan, registry: registry, mode: mode, limit: nil)
  }

  /// The same notice for a line too narrow for its whole list: the first
  /// `limit` items by name, at least one, and the rest counted, "Maximum
  /// power, Fallback power and 3 more". With no more items than `limit`
  /// it is the whole sentence. Whoever shows it offers the whole sentence
  /// as well.
  public static func make(
    fan: Int, registry: ProvenRegistry, mode: FanMode? = nil, listing limit: Int
  ) -> ProvenSummary {
    make(fan: fan, registry: registry, mode: mode, limit: limit)
  }

  private static func make(
    fan: Int, registry: ProvenRegistry, mode: FanMode?, limit: Int?
  ) -> ProvenSummary {
    let settings = fanSettings.map { FieldID.fan(fan, $0) }
    let unproven = settings.filter { !registry.isProven($0) }
    /// Proven by the registry, and nothing open about its effect.
    func isConfirmed(_ field: FieldID) -> Bool {
      guard registry.isProven(field) else { return false }
      guard let mode, case .fan(_, let setting) = field else { return true }
      return !behaviourUnobserved(setting, in: mode)
    }
    let points = 0...15
    let unprovenCurve = points.contains { point in
      !registry.isProven(.fan(fan, .curveTemperature(point: point)))
        || !registry.isProven(.fan(fan, .curveOutput(point: point)))
    }
    guard !settings.allSatisfy(isConfirmed) || unprovenCurve else { return .allConfirmed }

    // The curve's 32 fields are one setting to the person: they do not
    // decide which of the two forms the channel gets. Neither does an
    // effect that is not observed: the form follows the registry alone.
    let mostly = unproven.count * 2 > settings.count
    // Listed are the fewer: the confirmed ones of a channel that is mostly
    // unproven, else the ones with something open.
    let listed = settings.filter { isConfirmed($0) == mostly }.map(listLabel)
    let items = listed + curveItems(fan: fan, proven: mostly, registry: registry)
    let list = Self.list(items, naming: limit)
    if mostly {
      let head = "Most settings on this channel are not yet confirmed."
      return .mostUnverified(sentence: items.isEmpty ? head : "\(head) Confirmed: \(list).")
    }
    return .markers(sentence: "Not yet confirmed, marked with this symbol: \(list).")
  }

  /// "A, B, C", or with fewer named than there are, "A, B and 1 more".
  private static func list(_ items: [String], naming limit: Int?) -> String {
    guard let limit, items.count > max(limit, 1) else { return items.joined(separator: ", ") }
    let named = items.prefix(max(limit, 1))
    return "\(named.joined(separator: ", ")) and \(items.count - named.count) more"
  }

  /// The one-line notice of the Sensors page: which names and offsets are
  /// not yet confirmed.
  public static func makeSensors(registry: ProvenRegistry) -> ProvenSummary {
    let sensors = Array(0...3)
    let names = sensors.filter { !registry.isProven(.sensorName($0)) }
    let offsets = sensors.filter { !registry.isProven(.sensorOffset($0)) }
    var items: [String] = []
    if !names.isEmpty { items.append("the \(plural("name", names)) of \(sensorList(names))") }
    if !offsets.isEmpty {
      items.append("the \(plural("offset", offsets)) of \(sensorList(offsets))")
    }
    // No field of that page carries the marker, so the sentence names none.
    return items.isEmpty
      ? .allConfirmed : .markers(sentence: "Not yet confirmed: \(items.joined(separator: ", ")).")
  }

  /// Why `field` is marked, one of two reasons for a field that is not yet
  /// confirmed: its place is confirmed but its value is not, or it was read
  /// by position and not confirmed on this channel. A field with a bench
  /// result says so.
  ///
  /// `mode` is the mode of the field's fan in the draft. In a mode in which
  /// the field's effect is not observed, a field the registry holds as
  /// proven says that instead (`behaviourDetail`), and one it does not
  /// adds it to its reason (`behaviourAlso`).
  public static func detail(
    for field: FieldID, registry: ProvenRegistry, mode: FanMode? = nil
  ) -> String {
    let reason = registryDetail(for: field, registry: registry)
    guard let mode, case .fan(_, let setting) = field, behaviourUnobserved(setting, in: mode)
    else { return reason }
    return registry.isProven(field) ? behaviourDetail : "\(reason) \(behaviourAlso)"
  }

  /// Why the registry does or does not hold `field` as proven.
  private static func registryDetail(for field: FieldID, registry: ProvenRegistry) -> String {
    switch registry.basis(field) {
    case .bench:
      return registry.isProven(field)
        ? "Confirmed on a device."
        : "Tested on a device and not confirmed."
    case .map(.confirmed):
      return "Layout confirmed."
    case .map(.unconfirmed):
      // An effect is drawn by the preview too, whose timing is no more
      // than a guess until the effect was seen.
      if case .light(_, .effect) = field {
        return "This effect has not been seen on a strip. The preview’s timing is a guess."
      }
      return "This setting has not been seen on a strip."
    case .map(.partial):
      switch field {
      case .sensorOffset(0...1), .sensorName(0):
        return locationOnly
      case .sensorOffset, .sensorName:
        return "Read by position, not yet confirmed on this sensor."
      case .strip, .light:
        return "This setting has not been seen on a strip."
      // The place is confirmed and the value is not: the rest of fan 1,
      // and on fans 3 and 4 the curve and the startup temperature.
      case .fan(0, _), .fan(2...3, .curveTemperature), .fan(2...3, .curveOutput),
        .fan(2...3, .startupTemperature):
        return locationOnly
      // The rest of fan 2 and of fans 3 and 4.
      case .fan:
        return "Read by position, not yet confirmed on this channel."
      }
    }
  }

  /// What the marker on the curve table's header says: "Points 2–15", the
  /// points with a temperature or an output that is not proven. `nil` when
  /// every point is.
  public static func curveMarker(fan: Int, registry: ProvenRegistry) -> String? {
    let points = (0...15).filter { point in
      !registry.isProven(.fan(fan, .curveTemperature(point: point)))
        || !registry.isProven(.fan(fan, .curveOutput(point: point)))
    }
    guard !points.isEmpty else { return nil }
    return "Points \(ranges(points).joined(separator: ", "))"
  }

  // MARK: - Private

  private static let locationOnly =
    "Its place in the settings is confirmed, but its value is not yet confirmed on the device."

  /// A fan's settings but its curve points, in the order the sentences
  /// list them: the page's order, the fan setup before the controller.
  static let fanSettings: [FanField] = [
    .mode, .presetPower, .name, .holdMinPower, .startBoost, .minPower, .maxPower, .fallbackPower,
    .chartMaxRPM, .source, .targetTemperature, .p, .i, .d, .resetTime, .hysteresis,
    .startupTemperature,
  ]

  /// The field's label, except that the preset's "Output power" is named
  /// by its mode, since the list is read on every mode's page.
  private static func listLabel(_ field: FieldID) -> String {
    if case .fan(_, .presetPower) = field { return "Power preset output" }
    return FieldLabels.label(field)
  }

  /// The curve points whose proof is `proven`: whole points first, then
  /// the points of which only the temperature or only the output is.
  private static func curveItems(fan: Int, proven: Bool, registry: ProvenRegistry) -> [String] {
    var whole: [Int] = []
    var temperatures: [Int] = []
    var outputs: [Int] = []
    for point in 0...15 {
      let temperature = registry.isProven(.fan(fan, .curveTemperature(point: point))) == proven
      let output = registry.isProven(.fan(fan, .curveOutput(point: point))) == proven
      switch (temperature, output) {
      case (true, true): whole.append(point)
      case (true, false): temperatures.append(point)
      case (false, true): outputs.append(point)
      case (false, false): break
      }
    }
    var items: [String] = []
    if !whole.isEmpty { items.append(curvePoints(whole)) }
    // "controller output", as the field is called: never a bare "output".
    for (part, points) in [("temperature", temperatures), ("controller output", outputs)]
    where !points.isEmpty {
      items.append(
        points.count == 1
          ? "\(curvePoints(points))’s \(part)" : "the \(part)s of \(curvePoints(points))")
    }
    return items
  }

  /// "curve point 9", "curve points 2–15", "curve points 2–4, 9 and 11–15".
  private static func curvePoints(_ points: [Int]) -> String {
    "curve \(plural("point", points)) \(list(ranges(points)))"
  }

  /// "Sensor 4", "Sensors 3–4", "Sensors 2 and 4".
  private static func sensorList(_ sensors: [Int]) -> String {
    "\(plural("Sensor", sensors)) \(list(ranges(sensors)))"
  }

  private static func plural(_ noun: String, _ indices: [Int]) -> String {
    indices.count == 1 ? noun : noun + "s"
  }

  /// 0-based, ascending indices as 1-based runs: [1, 2, 3, 8] is ["2–4", "9"].
  private static func ranges(_ indices: [Int]) -> [String] {
    var runs: [ClosedRange<Int>] = []
    for index in indices {
      if let last = runs.last, last.upperBound + 1 == index {
        runs[runs.count - 1] = last.lowerBound...index
      } else {
        runs.append(index...index)
      }
    }
    return runs.map { run in
      run.count == 1 ? "\(run.lowerBound + 1)" : "\(run.lowerBound + 1)–\(run.upperBound + 1)"
    }
  }

  /// "2–4", "2–4 and 9", "2–4, 9 and 11–15".
  private static func list(_ items: [String]) -> String {
    guard items.count > 1, let last = items.last else { return items.first ?? "" }
    return "\(items.dropLast().joined(separator: ", ")) and \(last)"
  }
}
