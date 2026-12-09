// What the rules have to say about the lighting of a config. The principle:
// a record the write does not change never blocks. The whole report is
// sent with every write, so a block on what the device already holds would
// stop every write to that device, a fan's too. Such a record draws a
// warning at most.

extension Rules {
  /// The two bits of a record's flags that let the source drive its first
  /// and its second curve.
  private static let followSwitches = 0xC000

  /// The lighting findings by zone: within a zone its blocks, then its
  /// warnings. `device` is the lighting the device holds; a record is
  /// changed when its bytes are not those of the device's record at the
  /// same place, and every record is when there is no `device`.
  static func lightingFindings(
    _ lighting: Lighting, device: Lighting?, status: StatusReport?
  ) -> [Finding] {
    let held = device?.records.map(\.bytes)
    var findings: [Finding] = []
    for (zone, record) in lighting.records.enumerated() {
      let bytes = record.bytes
      let isChanged = held.map { !$0.indices.contains(zone) || $0[zone] != bytes } ?? true
      var blocks: [Finding.Code] = []
      var warnings: [Finding.Code] = []

      if record.isInUse, let fault = rangeFault(of: record) {
        if isChanged {
          blocks.append(.ledRangeOutsideLimit(fault))
        } else {
          warnings.append(.ledRangeOutsideLimitHeld(fault))
        }
      }
      if isChanged, !limitsInUseRise(record) { blocks.append(.lightLimitsNotRising) }
      // Carried, never composed: the record must be one the device holds,
      // at any place, so that a zone can be moved.
      if let fault = nameFault(of: record), !(held?.contains(bytes) ?? false) {
        blocks.append(.lightNotEditable(fault))
      }

      let covering = zonesCovering(zone, in: lighting)
      if !covering.isEmpty { warnings.append(.zoneCovered(by: covering)) }
      if lacksItsSource(record) { warnings.append(.lightSourceMissing) }
      if record.isInUse, case .sensor(let sensor) = record.source,
        let temperatures = status?.temperatures, temperatures.indices.contains(sensor),
        temperatures[sensor] == nil
      {
        warnings.append(.lightSourceNotConnected(sensor: sensor))
      }
      findings += (blocks + warnings).map { Finding(zone: zone, code: $0) }
    }
    return findings
  }

  /// What is wrong with the record's run of LEDs; `nil` when it starts on
  /// the strip, has an LED and ends on the strip. A run without an LED is
  /// that, wherever it starts.
  private static func rangeFault(of record: LEDRecord) -> LEDRangeFault? {
    guard record.ledCount > 0 else { return .noLEDs }
    let isOnStrip =
      (0..<Lighting.ledLimit).contains(record.firstLED)
      && record.firstLED + record.ledCount <= Lighting.ledLimit
    return isOnStrip ? nil : .pastLastLED
  }

  /// The LEDs of the strip the record's run covers; empty for a record
  /// that is not in use.
  private static func ledsOnStrip(_ record: LEDRecord) -> Range<Int> {
    guard record.isInUse, record.ledCount > 0 else { return 0..<0 }
    let first = max(0, record.firstLED)
    let end = min(Lighting.ledLimit, record.firstLED + record.ledCount)
    return first < end ? first..<end : 0..<0
  }

  /// The zones before `zone` that cover an LED of it, when together they
  /// cover every one: where two zones share an LED the one that comes
  /// first shows. Empty when the zone shows on an LED, or has none on the
  /// strip.
  private static func zonesCovering(_ zone: Int, in lighting: Lighting) -> [Int] {
    let own = ledsOnStrip(lighting.records[zone])
    guard !own.isEmpty else { return [] }
    let above = lighting.records.prefix(zone).map(ledsOnStrip)
    guard own.allSatisfy({ led in above.contains { $0.contains(led) } }) else { return [] }
    return above.indices.filter { above[$0].overlaps(own) }
  }

  /// Whether the effect's limits in use rise from one to the next. True for
  /// an effect without limits.
  private static func limitsInUseRise(_ record: LEDRecord) -> Bool {
    guard let view = EffectView(record), let counted = view.spec.counted else { return true }
    let limits = (0..<LEDRecord.parameterCount).compactMap { view[.limit($0)] }
    guard !limits.isEmpty, let length = view.listLength else { return true }
    // One limit between each two of the list.
    let inUse = limits.prefix(max(0, min(length, counted.range.upperBound) - 1))
    return zip(inUse, inUse.dropFirst()).allSatisfy { $0 < $1 }
  }

  /// What of the record has no name here: its effect, or with a named
  /// effect its source; `nil` when both have one. A record without an
  /// effect has a name: "not used".
  private static func nameFault(of record: LEDRecord) -> LightNameFault? {
    guard record.kind == .none || record.kind.isEditable else { return .effect }
    if case .unknown = LightSource(raw: record.source.raw) { return .source }
    return nil
  }

  /// Whether the record's effect shows a sensor's value, or one of its
  /// curves is switched to follow the source, while no source is chosen.
  /// Only an effect that can be edited is judged: what the flags of
  /// another mean is not known.
  private static func lacksItsSource(_ record: LEDRecord) -> Bool {
    guard record.kind.isEditable, record.source == .none else { return false }
    return record.kind.needsSource || record.flags & followSwitches != 0
  }
}
