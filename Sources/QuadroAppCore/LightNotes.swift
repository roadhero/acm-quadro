import QuadroKit

/// Something to say at a lighting field about a value the app carries
/// without being able to make sense of it. A note is not a finding of the
/// rules and not an issue of the draft: it blocks nothing and is shown at
/// its field only.
public enum LightNote: Equatable, Sendable {
  /// A setting of the effect holds a value outside what can be entered.
  case outsideRange(value: Int, range: ClosedRange<Int>)
  /// A colour in use has a hue outside the turn.
  case hueOutsideTurn(Int)
  case unknownEffect(code: Int)
  /// An effect that only shows something while a computer feeds it.
  case needsComputer(EffectKind)
  case unknownSource(id: Int)
}

public enum LightNotes {
  /// The notes of one zone with the field each stands at, in the order of
  /// the fields. A zone that is not used has none, whatever its record
  /// holds.
  public static func notes(
    ofZone zone: Int, in content: DraftContent
  ) -> [(field: FieldID, note: LightNote)] {
    guard let records = content.config.lighting?.records, records.indices.contains(zone) else {
      return []
    }
    let record = records[zone]
    guard record.isInUse else { return [] }
    var notes: [(field: FieldID, note: LightNote)] = []
    switch record.kind {
    case .unknown(let code):
      notes.append((.light(zone, .effect), .unknownEffect(code: Int(code))))
    case .computerFed:
      notes.append((.light(zone, .effect), .needsComputer(record.kind)))
    default:
      break
    }
    if case .unknown(let id) = LightSource(raw: record.source.raw) {
      notes.append((.light(zone, .source), .unknownSource(id: Int(id))))
    }
    // The settings and colours of an effect that has them.
    guard let view = EffectView(record) else { return notes }
    for parameter in view.spec.parameters where record.parameters.indices.contains(parameter.slot) {
      let value = record.parameters[parameter.slot]
      if !parameter.range.contains(value) {
        notes.append(
          (
            .light(zone, .parameter(slot: parameter.slot)),
            .outsideRange(value: value, range: parameter.range)
          ))
      }
    }
    for slot in slotsInUse(view) where record.colours.indices.contains(slot) {
      let hue = record.colours[slot].hue
      if !(0..<HSV.hueTurn).contains(hue) {
        notes.append((.light(zone, .hue(slot: slot)), .hueOutsideTurn(hue)))
      }
    }
    return notes
  }

  /// The notes that stand at `field`.
  public static func notes(for field: FieldID, in content: DraftContent) -> [LightNote] {
    guard case .light(let zone, _) = field else { return [] }
    return notes(ofZone: zone, in: content).filter { $0.field == field }.map(\.note)
  }

  /// Every note of the lighting, zone by zone.
  public static func notes(in content: DraftContent) -> [(field: FieldID, note: LightNote)] {
    FieldID.zones.flatMap { notes(ofZone: $0, in: content) }
  }

  /// The colour slots the effect shows: every slot with a role but the
  /// fixed ones, and of a list as many as it is long.
  private static func slotsInUse(_ view: EffectView) -> [Int] {
    let length = view.listLength
    return view.spec.colours.indices.filter { slot in
      switch view.spec.colours[slot] {
      case .fixed: return false
      case .colour, .background, .start, .peak: return true
      case .listed(let index), .step(let index), .part(let index):
        guard view.spec.counted != nil else { return true }
        guard let length else { return false }
        return index < length
      }
    }
  }
}
