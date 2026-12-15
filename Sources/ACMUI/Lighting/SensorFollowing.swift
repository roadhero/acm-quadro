import Foundation
import LightingPreview
import QuadroAppCore
import QuadroKit

/// What a zone can follow, and what the preview is told of it.
@MainActor enum SensorFollowing {
  /// The entries of a zone's sensor picker: None, the four temperature
  /// sensors with name and reading, and the flow. Nothing else can be
  /// chosen; a stored source the app does not know is added by the picker
  /// as its value.
  nonisolated static func options(in content: DraftContent, live: StatusReport?, locale: Locale)
    -> [DraftPicker.Option]
  {
    let none = DraftPicker.Option(
      value: .lightSource(.none), title: FieldLabels.lightSource(.none))
    let sensors = content.config.sensorOffsets.indices.map { sensor -> DraftPicker.Option in
      var name = ""
      if case .text(let text) = content.value(of: .sensorName(sensor)) { name = text }
      var reading: String?
      if let live, live.temperatures.indices.contains(sensor) {
        reading =
          live.temperatures[sensor].map {
            ShownNumber.with(FieldFormat.temperature.string($0, locale: locale), "°C")
          } ?? "Not connected"
      }
      let head = FieldLabels.lightSource(.sensor(sensor))
      let named = name.isEmpty || name == head ? head : "\(head) — \(name)"
      return DraftPicker.Option(
        value: .lightSource(.sensor(sensor)),
        title: reading.map { "\(named) · \($0)" } ?? named)
    }
    let flow = DraftPicker.Option(
      value: .lightSource(.flow), title: FieldLabels.lightSource(.flow))
    return [none] + sensors + [flow]
  }

  /// The unit a source's values are entered in.
  nonisolated static func unit(of source: LightSource) -> String {
    switch source {
    case .sensor: "°C"
    case .flow: "l/h"
    case .none, .unknown: ""
    }
  }

  /// The ends a curve's input is given when a source is chosen for a zone
  /// that had none: 20 and 70 for a temperature, 0 and 300 for the flow.
  nonisolated static func usualEnds(for source: LightSource) -> (low: Int, high: Int)? {
    switch source {
    case .sensor: (20, 70)
    case .flow: (0, 300)
    case .none, .unknown: nil
    }
  }

  /// The ends a curve has in a record that never had a source.
  nonisolated static let endsWithoutASource = (low: 0, high: 1000)

  /// Chooses what zone `zone` follows, as one step of the draft. A curve
  /// the effect uses whose input ends are still those of a record without
  /// a source is given the source's usual ends with it; a curve it does
  /// not use is left. A choice the draft does not take is said in the
  /// window. Nothing is sent.
  @discardableResult static func choose(
    _ source: LightSource, zone: Int, in draft: Draft, window: WindowState
  ) -> Bool {
    window.commitPendingEdit()
    do {
      try draft.editLighting(.field(.light(zone, .source))) { lighting, _ in
        guard lighting.records.indices.contains(zone) else { return }
        var record = lighting.records[zone]
        record.source = source
        if let ends = usualEnds(for: source), let spec = EffectCatalogue.spec(record.kind) {
          let used = [
            (\LEDRecord.firstCurve, spec.curves.0), (\LEDRecord.secondCurve, spec.curves.1),
          ]
          for (path, use) in used where use != .unused {
            let curve = record[keyPath: path]
            if curve.inputLow == endsWithoutASource.low,
              curve.inputHigh == endsWithoutASource.high
            {
              record[keyPath: path].inputLow = ends.low
              record[keyPath: path].inputHigh = ends.high
            }
          }
        }
        lighting.records[zone] = record
      }
      return true
    } catch {
      window.notice = .refused(
        error == .locked ? FieldCommit.notStoredWhileWriting : LightingCopy.sensorNotChosen)
      return false
    }
  }

  /// What the preview is told of the sensors: the last readings, and in
  /// place of one the value "Preview at" asks for.
  static func inputs(live: StatusReport?, window: WindowState, serial: String) -> PreviewInputs {
    var temperatures = live?.temperatures ?? []
    for sensor in 0..<4 {
      guard let asked = window.previewValue(of: .sensor(sensor), on: serial) else { continue }
      while temperatures.count <= sensor { temperatures.append(nil) }
      // Whole degrees, as the status gives hundredths.
      temperatures[sensor] = asked * 100
    }
    return PreviewInputs(
      temperatures: temperatures, flow: window.previewValue(of: .flow, on: serial))
  }
}

/// The group "Follow a sensor" of a zone whose effect does not need one:
/// the sensor, and for each curve the effect uses a switch with the curve's
/// four numbers.
struct FollowSensorModel: Equatable {
  struct Curve: Equatable, Identifiable {
    /// The switch: `.firstFollows` or `.secondFollows`.
    var follows: FieldID
    var id: FieldID { follows }
    /// "Speed follows the sensor".
    var title: String
    var isOn: Bool
    /// "Speed 10 at 20 °C, rising to 100 at 70 °C."
    var sentence: String
    var inputLow: FieldID
    var inputHigh: FieldID
    var outputLow: FieldID
    var outputHigh: FieldID
    /// "Speed", for the two output fields.
    var word: String
  }

  var zone: Int
  var source: LightSource
  /// Under the picker while no source is chosen, or while the stored one
  /// is a source the app does not know: then the note that says so.
  var caption: String
  /// For a source the app does not know: what follows it, as text. The
  /// switches and the curves are the device's and are kept; they cannot
  /// be edited against a source without a name or a unit.
  var kept: [String] = []
  var curves: [Curve]
  /// Whether the rest of the group shows: a source the app can name is
  /// chosen.
  var isOpen: Bool
  var unit: String
  /// "Preview at": the span of its slider and where it stands; `nil`
  /// while no curve is on.
  var preview: Preview?

  struct Preview: Equatable {
    var range: ClosedRange<Int>
    /// What was asked for; `nil` while the reading is used.
    var asked: Int?
    /// The source's reading in whole units; `nil` without one.
    var reading: Int?
  }

  /// `nil` for a zone that is not used, one the app only carries, and for
  /// the two effects that show a sensor's value, whose sensor stands in
  /// their own group.
  static func make(
    zone: Int, content: DraftContent, live: StatusReport?,
    previewAt: (LightSource) -> Int? = { _ in nil }
  ) -> FollowSensorModel? {
    guard let records = content.config.lighting?.records, records.indices.contains(zone),
      let spec = EffectCatalogue.spec(records[zone].kind), !spec.kind.needsSource
    else { return nil }
    return model(zone: zone, record: records[zone], spec: spec, live: live, previewAt: previewAt)
  }

  static func model(
    zone: Int, record: LEDRecord, spec: EffectSpec, live: StatusReport?,
    previewAt: (LightSource) -> Int?
  ) -> FollowSensorModel {
    let source = LightSource(raw: record.source.raw)
    let unit = SensorFollowing.unit(of: source)
    var isOpen = false
    switch source {
    case .sensor, .flow: isOpen = true
    case .none, .unknown: break
    }
    func at(_ value: Int) -> String { unit.isEmpty ? "\(value)" : ShownNumber.with("\(value)", unit) }
    var curves: [Curve] = []
    let uses = [spec.curves.0, spec.curves.1]
    let flags = [0x4000, 0x8000]
    for (index, use) in uses.enumerated() {
      guard let word = EffectLabels.word(use), let title = EffectLabels.follows(use) else {
        continue
      }
      let curve = index == 0 ? record.firstCurve : record.secondCurve
      // The second curve's output is a byte shown as a percentage.
      let low = index == 0 ? curve.outputLow : ColourDisplay.percent(byte: curve.outputLow)
      let high = index == 0 ? curve.outputHigh : ColourDisplay.percent(byte: curve.outputHigh)
      curves.append(
        Curve(
          follows: .light(zone, index == 0 ? .firstFollows : .secondFollows), title: title,
          isOn: record.flags & flags[index] != 0,
          // Said from the lower value of the sensor to the higher, also
          // for a curve stored with "From" above "To".
          sentence: curve.inputLow > curve.inputHigh
            ? LightingCopy.curve(
              word, low: high, at: at(curve.inputHigh), high: low, at: at(curve.inputLow))
            : LightingCopy.curve(
              word, low: low, at: at(curve.inputLow), high: high, at: at(curve.inputHigh)),
          inputLow: .light(zone, index == 0 ? .firstInputLow : .secondInputLow),
          inputHigh: .light(zone, index == 0 ? .firstInputHigh : .secondInputHigh),
          outputLow: .light(zone, index == 0 ? .firstOutputLow : .secondOutputLow),
          outputHigh: .light(zone, index == 0 ? .firstOutputHigh : .secondOutputHigh),
          word: word))
    }
    var preview: Preview?
    let on = curves.indices.filter { curves[$0].isOn }
    if isOpen, !on.isEmpty || spec.kind.needsSource {
      var ends: [Int] = []
      for index in on {
        let curve = index == 0 && uses[0] != .unused ? record.firstCurve : record.secondCurve
        ends += [curve.inputLow, curve.inputHigh]
      }
      if ends.isEmpty, let usual = SensorFollowing.usualEnds(for: source) {
        ends = [usual.low, usual.high]
      }
      var reading: Int?
      if case .sensor(let sensor) = source, let live, live.temperatures.indices.contains(sensor) {
        reading = live.temperatures[sensor].map { Int((Double($0) / 100).rounded()) }
      }
      if let low = ends.min(), let high = ends.max() {
        // The From–To span, widened by 10 either way.
        preview = Preview(range: (low - 10)...(high + 10), asked: previewAt(source), reading: reading)
      }
    }
    var isUnknown = false
    if case .unknown = source { isUnknown = true }
    return FollowSensorModel(
      zone: zone, source: source,
      caption: isUnknown
        ? LightingCopy.unknownSourceNote
        : spec.kind.needsSource
          ? LightingCopy.showsASensor
          : LightingCopy.canFollow(curves.map(\.word)),
      kept: isUnknown ? curves.filter(\.isOn).map { "\($0.title): \($0.sentence)" } : [],
      curves: curves, isOpen: isOpen, unit: unit, preview: preview)
  }
}

/// The steps of Colour switch and the parts of Bar graph: the sensor first,
/// then one row for each step with its limit and its colour.
struct StepsModel: Equatable {
  struct Row: Equatable, Identifiable {
    var index: Int
    var id: Int { index }
    /// "Below", "From 30 °C, below", "From 38 °C".
    var label: String
    /// The limit the step begins at; `nil` for the lowest, which has none.
    var limit: FieldID?
    /// The colour's slot.
    var slot: Int
  }

  var zone: Int
  var kind: EffectKind
  /// "Steps" or "Bar".
  var title: String
  var sensor: FollowSensorModel
  /// Bar graph's "Empty at" and "Full at".
  var ends: [(label: String, field: FieldID)]
  var rows: [Row]
  var canAdd: Bool
  var canRemove: Bool
  var addTitle: String
  var removeTitle: String

  static func == (a: StepsModel, b: StepsModel) -> Bool {
    a.zone == b.zone && a.kind == b.kind && a.title == b.title && a.sensor == b.sensor
      && a.ends.map(\.field) == b.ends.map(\.field) && a.rows == b.rows && a.canAdd == b.canAdd
      && a.canRemove == b.canRemove
  }

  /// `nil` for every effect but the two that show a sensor's value.
  static func make(
    zone: Int, content: DraftContent, live: StatusReport? = nil,
    previewAt: (LightSource) -> Int? = { _ in nil }
  ) -> StepsModel? {
    guard let records = content.config.lighting?.records, records.indices.contains(zone),
      let view = EffectView(records[zone]), view.spec.kind.needsSource,
      let counted = view.spec.counted
    else { return nil }
    let spec = view.spec
    let record = records[zone]
    let sensor = FollowSensorModel.model(
      zone: zone, record: record, spec: spec, live: live, previewAt: previewAt)
    let length = min(
      max(view.listLength ?? counted.range.lowerBound, counted.range.lowerBound),
      counted.range.upperBound)
    let slots = spec.colours.indices.filter {
      switch spec.colours[$0] {
      case .step, .part: true
      case .listed, .colour, .background, .start, .peak, .fixed: false
      }
    }
    func parameter(_ wanted: EffectParameter) -> ParameterSpec? {
      spec.parameters.first { $0.parameter == wanted }
    }
    func shown(_ value: Int) -> String {
      sensor.unit.isEmpty ? "\(value)" : ShownNumber.with("\(value)", sensor.unit)
    }
    var rows: [Row] = []
    for index in 0..<min(length, slots.count) {
      // The limit a step begins at is the one before it in the list.
      let from = index > 0 ? parameter(.limit(index - 1)) : nil
      let value = from.map { record.parameters[$0.slot] }
      let label: String
      if let value {
        label = index == length - 1
          ? LightingCopy.from(shown(value)) : LightingCopy.fromBelow(shown(value))
      } else {
        label = LightingCopy.below
      }
      rows.append(
        Row(
          index: index, label: label,
          limit: from.map { .light(zone, .parameter(slot: $0.slot)) }, slot: slots[index]))
    }
    let isBar = spec.kind == .barGraph
    var ends: [(label: String, field: FieldID)] = []
    if isBar {
      for (label, wanted) in [(LightingCopy.emptyAt, EffectParameter.emptyAt),
        (LightingCopy.fullAt, .fullAt)]
      {
        if let found = parameter(wanted) {
          ends.append((label, .light(zone, .parameter(slot: found.slot))))
        }
      }
    }
    return StepsModel(
      zone: zone, kind: spec.kind,
      title: isBar ? LightingCopy.barGroup : LightingCopy.stepsGroup, sensor: sensor,
      ends: ends, rows: rows, canAdd: length < counted.range.upperBound,
      canRemove: length > counted.range.lowerBound,
      addTitle: isBar ? LightingCopy.addPart : LightingCopy.addStep,
      removeTitle: isBar ? LightingCopy.removePart : LightingCopy.removeStep)
  }
}
