import LightingPreview
import QuadroAppCore
import QuadroKit

/// One colour of a zone as its popover edits it. Every edit is one edit of
/// the draft, and only the part that was changed is rewritten: moving
/// Saturation keeps the hue to the bit, also one outside the turn.
@MainActor struct ColourEditing {
  let draft: Draft
  let zone: Int
  let slot: Int
  /// The colour last seen, for a popover that is open when the draft has
  /// none to give: it goes on showing that colour, and edits nothing.
  var last: HSV?

  /// The colour as the draft has it; `nil` without a device or such a slot.
  var stored: HSV? {
    guard let records = draft.content?.config.lighting?.records, records.indices.contains(zone),
      records[zone].colours.indices.contains(slot)
    else { return nil }
    return records[zone].colours[slot]
  }

  /// What is shown: the draft's colour, or without one the last seen.
  var shown: HSV? { stored ?? last }

  var value: ColourValue? { shown.map(ColourValue.init) }

  /// Where the three sliders stand: degrees, and two percentages. A hue
  /// outside the turn has no place on its slider.
  var degrees: Int? {
    shown.flatMap { (0..<HSV.hueTurn).contains($0.hue) ? ColourDisplay.degrees(hue: $0.hue) : nil }
  }
  var saturationPercent: Int { ColourDisplay.percent(byte: shown?.saturation ?? 0) }
  var brightnessPercent: Int { ColourDisplay.percent(byte: shown?.value ?? 0) }

  /// One part of a colour.
  enum Part: Equatable { case hue, saturation, brightness }

  /// A slider moved to `shown`: degrees for the hue, percent for the other
  /// two. The moves of one drag are one undo step; `endDrag()` ends it.
  /// - A slider that stands where the stored part shows changes nothing, so
  ///   a hue no whole degree gives is not rewritten by a touch. A hue
  ///   outside the turn has no degrees and its slider rests at 0: touched
  ///   there it is kept, and moved away it becomes a hue.
  /// - `origin` is the colour the popover opened with. A slider brought
  ///   back to where that colour's part shows gives the part itself again,
  ///   and not the byte the percent would store: 218 shows as 85 %, and
  ///   back at 85 it is 218.
  /// - Without `isDrag`, as for a step by an arrow key, the move is an undo
  ///   step of its own.
  @discardableResult func slide(
    _ part: Part, to shown: Int, from origin: HSV? = nil, isDrag: Bool = true
  ) -> EditRejection? {
    guard var colour = stored else { return .noDevice }
    let start = origin.map(ColourEditing.Shown.init)
    switch part {
    case .hue:
      guard shown != (degrees ?? 0) else { return nil }
      colour.hue = shown == start?.degrees ? origin?.hue ?? 0 : ColourDisplay.hue(degrees: shown)
    case .saturation:
      guard shown != saturationPercent else { return nil }
      colour.saturation =
        shown == start?.saturation
        ? origin?.saturation ?? 0 : ColourDisplay.byte(percent: shown)
    case .brightness:
      guard shown != brightnessPercent else { return nil }
      colour.value =
        shown == start?.brightness ? origin?.value ?? 0 : ColourDisplay.byte(percent: shown)
    }
    return set(colour, coalescing: isDrag)
  }

  /// Where a colour's three sliders stand.
  private struct Shown {
    var degrees: Int?
    var saturation: Int
    var brightness: Int

    init(_ colour: HSV) {
      degrees =
        (0..<HSV.hueTurn).contains(colour.hue) ? ColourDisplay.degrees(hue: colour.hue) : nil
      saturation = ColourDisplay.percent(byte: colour.saturation)
      brightness = ColourDisplay.percent(byte: colour.value)
    }
  }

  /// What assistive technology reads as a slider's value: "197 degrees",
  /// "85 percent". A hue outside the turn has none.
  func spokenValue(_ part: Part) -> String {
    switch part {
    case .hue:
      guard let degrees else { return "" }
      return "\(degrees) \(degrees == 1 ? "degree" : "degrees")"
    case .saturation: return "\(saturationPercent) percent"
    case .brightness: return "\(brightnessPercent) percent"
    }
  }

  func endDrag() {
    draft.endCoalescing()
  }

  /// Text entered into the Hex field. `nil` when it was taken or changed
  /// nothing; otherwise the sentence that says why it was not entered.
  func enter(hex text: String) -> String? {
    guard let value else { return nil }
    switch value.entering(hex: text) {
    case .unchanged: return nil
    case .refused(let sentence): return sentence
    case .changed(let colour): return set(colour, coalescing: false).map(Self.sentence)
    }
  }

  private func set(_ colour: HSV, coalescing: Bool) -> EditRejection? {
    do {
      try draft.setColour(zone: zone, slot: slot, colour, coalescing: coalescing)
      return nil
    } catch {
      return error
    }
  }

  private static func sentence(_ rejection: EditRejection) -> String {
    switch rejection {
    case .locked: FieldCommit.notStoredWhileWriting
    case .noDevice, .wrongKind, .followsLeader, .wrongShape, .name, .parse, .notEditable,
      .carriedWhole:
      "Not entered: this colour cannot be changed."
    }
  }
}

/// The colours of an effect's list, as the row of wells shows them.
@MainActor struct ColourListEditing {
  let draft: Draft
  let zone: Int

  private var record: LEDRecord? {
    guard let records = draft.content?.config.lighting?.records, records.indices.contains(zone)
    else { return nil }
    return records[zone]
  }

  private var spec: EffectSpec? { record.flatMap { EffectCatalogue.spec($0.kind) } }

  /// The colour slots of the list, in order, as far as the stored count
  /// says, taken inside its range. An effect whose list has no count has
  /// every colour of it, always. Empty for an effect without a list.
  var slots: [Int] { record.flatMap { EffectView($0) }?.listSlots ?? [] }

  /// How many the list holds, as stored.
  private var length: Int? {
    guard let record, let view = EffectView(record) else { return nil }
    return view.listLength
  }

  /// The slot of the parameter that holds the count.
  private var countField: FieldID? {
    guard let spec, let counted = spec.counted,
      let slot = spec.parameters.first(where: { $0.parameter == counted.parameter })?.slot
    else { return nil }
    return .light(zone, .parameter(slot: slot))
  }

  var most: Int { spec?.counted?.range.upperBound ?? 0 }
  var canAdd: Bool { spec?.counted.map { slots.count < $0.range.upperBound } ?? false }
  var canRemove: Bool { spec?.counted.map { slots.count > $0.range.lowerBound } ?? false }

  /// One colour more: the next slot's, as it is. The limit that comes into
  /// use with it kept what it had when it went out of use; where that does
  /// not lie above the limit before it, it is put above it in the same
  /// step, since limits that do not rise cannot be written.
  @discardableResult func add() -> Bool {
    guard canAdd else { return false }
    return setCount(slots.count + 1, lifting: limitToLift(forLength: slots.count + 1))
  }

  /// How far above the limit before it a limit is put that comes into use
  /// at or below it.
  static let liftedBy = 10

  /// The limit that comes into use when the list is `length` long, and the
  /// value that puts it above the one before it; `nil` when it lies above
  /// already, when there is none before it, and when nothing lies above.
  private func limitToLift(forLength length: Int) -> (slot: Int, value: Int)? {
    guard let spec, let record else { return nil }
    let limits = spec.parameters.filter {
      if case .limit = $0.parameter { true } else { false }
    }
    // One limit between each two of the list.
    guard length >= 3, limits.indices.contains(length - 2) else { return nil }
    let coming = limits[length - 2]
    let before = record.parameters[limits[length - 3].slot]
    guard record.parameters[coming.slot] <= before else { return nil }
    let lifted = min(before + Self.liftedBy, coming.range.upperBound)
    return lifted > before ? (coming.slot, lifted) : nil
  }

  /// One colour fewer: the list's last. The slot keeps what it holds, so
  /// adding again brings the colour back.
  /// The limit that goes out of use with it takes the value the effect
  /// starts with there, in the same step: what is written for a limit not
  /// in use is the effect's own, and adding again brings back no number
  /// from before.
  @discardableResult func removeLast() -> Bool {
    guard canRemove else { return false }
    return setCount(slots.count - 1, lifting: limitToReset(atLength: slots.count))
  }

  /// The limit in use last while the list is `length` long, with the value
  /// the effect starts with; `nil` for a list without limits.
  private func limitToReset(atLength length: Int) -> (slot: Int, value: Int)? {
    guard let spec else { return nil }
    let limits = spec.parameters.filter {
      if case .limit = $0.parameter { true } else { false }
    }
    guard length >= 2, limits.indices.contains(length - 2) else { return nil }
    return (limits[length - 2].slot, limits[length - 2].initial)
  }

  /// `limit` is a limit that is set with the count: one put above the limit
  /// before it, or one given the effect's starting value.
  private func setCount(_ count: Int, lifting limit: (slot: Int, value: Int)? = nil) -> Bool {
    guard let countField, let offset = spec?.counted?.offset else { return false }
    do {
      if let limit, case .light(_, .parameter(let counter)) = countField {
        // The count and the limit, as one step.
        try draft.editLighting(.field(countField)) { [zone] lighting, _ in
          lighting.records[zone].parameters[counter] = count - offset
          lighting.records[zone].parameters[limit.slot] = limit.value
        }
      } else {
        try draft.set(.number(count - offset), for: countField)
      }
      return true
    } catch {
      return false
    }
  }
}
