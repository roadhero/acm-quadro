import Observation
import QuadroAppCore
import QuadroKit

/// The editor of one zone, from the draft and the effect catalogue: what
/// the zone is, the entries of its effect picker, and the controls of its
/// effect in the order the catalogue gives them. One table drives every
/// effect's form, so the form cannot disagree with what is written.
struct ZoneEditorModel: Equatable {
  enum State: Equatable {
    /// No effect: one card that offers to set the zone up.
    case notUsed
    /// An effect the app only carries: its name can be edited and the
    /// effect replaced, and `note` says why nothing else can.
    case kept(note: String)
    case editable
  }

  /// One colour of the effect with a well of its own.
  struct Colour: Equatable, Identifiable {
    /// Which of the record's six colours.
    var slot: Int
    var id: Int { slot }
    /// "Colour", "Background", "Start colour".
    var label: String
    /// A hue outside the turn, kept as stored.
    var note: String
  }

  /// One control of the effect's form.
  struct Control: Equatable, Identifiable {
    enum Kind: Equatable {
      /// A slider with its number field, over the stored range.
      case slider(ClosedRange<Int>)
      case number
      case toggle
    }

    var field: FieldID
    var id: FieldID { field }
    var label: String
    var kind: Kind
    /// A value outside what can be entered, kept as stored.
    var note: String
    /// One step of the arrow keys and the stepper in stored units; `nil`
    /// for the field's usual one.
    var step: Int?
  }

  /// The zone, counted from 0.
  var zone: Int
  /// "Zone 2".
  var title: String
  var state: State
  /// What the zone's effect is called.
  var effect: String
  /// The effect's line under the picker; empty for what cannot be chosen.
  var effectCaption: String
  /// The effect's colours that stand alone, each a well of its own.
  var colours: [Colour] = []
  /// The effect has a list of colours, with "+" and "−".
  var hasColourList = false
  /// A colour of the list with a hue outside the turn, kept as stored.
  var colourListNote = ""
  /// "Colour" for one well, "Colours" for more.
  var colourGroup: String {
    LightingCopy.colourGroup(count: hasColourList ? 2 : colours.count)
  }
  /// Where each colour of the list but the last ends: one field for each
  /// limit in use. Empty for an effect whose list has no limits.
  var limits: [Control] = []
  var motion: [Control]
  var options: [Control]
  /// The zone's LEDs as stored, counted from 1; `nil` without an LED.
  var first: Int?
  var last: Int?
  /// Under First and Last.
  var ledsCaption: String
  /// First and Last take input: not on a zone whose effect the app only
  /// carries.
  var ledsAreEditable: Bool {
    if case .kept = state { false } else { true }
  }

  /// `content` is the draft's; `onTheStrip` how many LEDs the strip is
  /// said to have. `held` is what the device has, as last read: a value
  /// outside its range is "kept as stored" only where the device has that
  /// value, and said as outside its range where a preset or an edit
  /// brought it. Without `held` nothing is said to be stored. `nil` for a
  /// zone a device does not have.
  static func make(
    zone: Int, content: DraftContent, held: DraftContent?, onTheStrip: Int
  ) -> ZoneEditorModel? {
    guard let records = content.config.lighting?.records, records.indices.contains(zone) else {
      return nil
    }
    let record = records[zone]
    let kind = record.kind
    var model = ZoneEditorModel(
      zone: zone, title: LightingCopy.zone(zone + 1), state: .editable,
      effect: EffectLabels.listed(kind), effectCaption: EffectLabels.caption(kind) ?? "",
      motion: [], options: [], first: nil, last: nil, ledsCaption: "")
    guard record.isInUse else {
      model.state = .notUsed
      return model
    }
    if record.ledCount > 0 {
      model.first = record.firstLED + 1
      model.last = record.firstLED + record.ledCount
    }
    model.ledsCaption = ledsCaption(of: zone, in: records, onTheStrip: onTheStrip)
    switch kind {
    case .unknown: model.state = .kept(note: LightingCopy.unknownEffectNote())
    case .computerFed:
      model.state = .kept(note: LightingCopy.needsComputerNote(EffectLabels.name(kind)))
    default: break
    }
    guard let spec = EffectCatalogue.spec(kind) else { return model }

    /// Whether the device has the draft's value of `field`, under the
    /// same effect: another effect reads the same place in its own way.
    func deviceHas(_ field: FieldID) -> Bool {
      guard let held, let value = content.value(of: field),
        let records = held.config.lighting?.records, records.indices.contains(zone),
        records[zone].kind == kind
      else { return false }
      return held.value(of: field) == value
    }
    func note(_ field: FieldID) -> String {
      for case .outsideRange(let value, let range) in LightNotes.notes(for: field, in: content) {
        return deviceHas(field)
          ? LightingCopy.keptOutsideRange(value, in: range) : LightingCopy.outsideItsRange(value)
      }
      return ""
    }
    func hueNote(_ slot: Int) -> String? {
      let field = FieldID.light(zone, .hue(slot: slot))
      for case .hueOutsideTurn(let hue) in LightNotes.notes(for: field, in: content) {
        return LightingCopy.hueNote(hue, deviceHasIt: deviceHas(field))
      }
      return nil
    }
    for (slot, role) in spec.colours.enumerated() {
      switch role {
      case .colour, .background, .start, .peak:
        guard let label = EffectLabels.label(role) else { continue }
        model.colours.append(Colour(slot: slot, label: label, note: hueNote(slot) ?? ""))
      // The colours of a list are the list's; a step's and a part's
      // have their own rows in "Steps" and "Parts".
      case .listed(let index):
        model.hasColourList = true
        if model.colourListNote.isEmpty, let said = hueNote(slot) {
          model.colourListNote = "\(ColourList.label(index)): \(said)"
        }
      case .step, .part, .fixed: break
      }
    }
    // The limits of a list of colours, as far as the list is long. A
    // step's and a part's limits are in the rows of their own group.
    if model.hasColourList, let counted = spec.counted, let view = EffectView(record) {
      let length = min(
        max(view.listLength ?? counted.range.lowerBound, counted.range.lowerBound),
        counted.range.upperBound)
      let limits = spec.parameters.filter {
        if case .limit = $0.parameter { true } else { false }
      }
      for parameter in limits.prefix(max(0, length - 1)) {
        guard let label = EffectLabels.label(parameter.parameter, of: kind) else { continue }
        let field = FieldID.light(zone, .parameter(slot: parameter.slot))
        // Shown in whole percent of the zone: stored in tenths.
        var kept = ""
        for case .outsideRange(let value, let range) in LightNotes.notes(for: field, in: content) {
          kept =
            deviceHas(field)
            ? LightingCopy.keptOutsideRange(
              value / Self.tenthsPerPercent,
              in: (range.lowerBound / Self.tenthsPerPercent)...(range.upperBound
                / Self.tenthsPerPercent))
            : LightingCopy.outsideItsRange(value / Self.tenthsPerPercent)
        }
        model.limits.append(
          Control(
            field: field, label: label, kind: .number, note: kept,
            step: Self.tenthsPerPercent))
      }
    }
    for parameter in spec.parameters where isMotion(parameter.parameter) {
      guard let label = EffectLabels.label(parameter.parameter, of: kind) else { continue }
      let field = FieldID.light(zone, .parameter(slot: parameter.slot))
      model.motion.append(
        Control(
          field: field, label: label,
          kind: parameter.parameter == .drops ? .number : .slider(parameter.range),
          note: note(field)))
    }
    for option in spec.options {
      // An option is one bit of the flags; bits an effect needs set have
      // no control.
      guard let label = EffectLabels.label(option.option, of: kind),
        option.mask.nonzeroBitCount == 1
      else { continue }
      model.options.append(
        Control(
          field: .light(zone, .option(bit: option.mask.trailingZeroBitCount)), label: label,
          kind: .toggle, note: ""))
    }
    return model
  }

  /// A percent of a zone in the tenths a share of it is stored in.
  static let tenthsPerPercent = 10

  /// The settings of the Motion group: every setting but those of a list
  /// of colours, steps or parts and of what follows a sensor, which have
  /// groups of their own.
  static func isMotion(_ parameter: EffectParameter) -> Bool {
    switch parameter {
    // A count and a limit are a list's; "Empty at" and "Full at" stand
    // with the sensor they are read against.
    case .colourCount, .partCount, .stepCount, .limit, .emptyAt, .fullAt, .fixed: false
    case .speed, .intensity, .pauseAtBrightest, .pauseAtDimmest, .colourRange,
      .colourChangeSpeed, .totalArea, .smoothness, .width, .pauseAfter, .pauseBefore,
      .startDelay, .shortestInterval, .longestInterval, .dropSpeed, .drops, .dropSize,
      .dropSmoothness, .runTime, .pointSpeed, .pointSmoothness, .pointSize, .rotation:
      true
    }
  }

  /// "25 LEDs.", with the zones above that cover some of them, and after
  /// it what of the zone is past the LEDs set for the strip.
  static func ledsCaption(of zone: Int, in records: [LEDRecord], onTheStrip: Int) -> String {
    let record = records[zone]
    guard record.ledCount > 0 else { return LightingCopy.noLEDs }
    let ranges: [ZoneRange?] = records.map { $0.isInUse ? ZoneRange(of: $0)?.clamped : nil }
    let covered = ZoneCover.parts(of: zone, in: ranges).filter(\.isCovered)
    var caption = LightingCopy.ledsCaption(
      count: record.ledCount, covering: ZonesModel.covering(zone, in: ranges).map { $0 + 1 },
      covered: covered.first.flatMap { first in
        covered.last.map { (first.leds.lowerBound, $0.leds.upperBound) }
      })
    let first = record.firstLED + 1
    let last = record.firstLED + record.ledCount
    if last > onTheStrip {
      caption +=
        " "
        + LightingCopy.pastTheStrip(
          first: max(first, onTheStrip + 1), last: last, onTheStrip: onTheStrip)
    }
    return caption
  }

  // MARK: - The effect picker

  /// The entries of the picker: the three sections with their titles, and
  /// in them exactly the effects that run with no computer. A title cannot
  /// be chosen. A stored effect that is not among them is added by the
  /// picker as its value, and cannot be chosen again once replaced.
  static var effectOptions: [DraftPicker.Option] {
    EffectLabels.Section.allCases.flatMap { section in
      [DraftPicker.Option(value: .text(section.title), title: section.title, isEnabled: false)]
        + section.effects.map {
          DraftPicker.Option(value: .effect($0), title: EffectLabels.name($0))
        }
    }
  }
}

/// What First and Last take: whole LEDs, as a range a zone can have.
enum ZoneLEDsEntry {
  enum Outcome: Equatable {
    case range(ZoneRange)
    case unchanged
    case refused(String)
  }

  private static func led(_ text: String) -> Int? {
    guard let number = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
      (1...ZoneRange.limit).contains(number)
    else { return nil }
    return number
  }

  /// The range a record stores as it is, counted from 1, though no strip
  /// is that long; `nil` for a record without an LED.
  static func stored(_ record: LEDRecord) -> ZoneRange? {
    record.ledCount > 0
      ? ZoneRange(first: record.firstLED + 1, last: record.firstLED + record.ledCount) : nil
  }

  /// `text` entered as the zone's first LED. The last LED stays, so a
  /// first LED past it is refused: the zone keeps at least one LED. A zone
  /// stored past the last LED a zone can reach is brought inside with it.
  /// A zone without an LED gets that one.
  static func first(_ text: String, of current: ZoneRange?) -> Outcome {
    guard let first = led(text) else { return .refused(LightingCopy.ledNotEntered) }
    guard let current else { return .range(ZoneRange(first: first, last: first)) }
    let last = min(current.last, ZoneRange.limit)
    guard first <= last else { return .refused(LightingCopy.lastBeforeFirst) }
    let entered = ZoneRange(first: first, last: last)
    return entered == current ? .unchanged : .range(entered)
  }

  /// `text` entered as the zone's last LED: from First to 90. A zone
  /// without an LED gets that one.
  static func last(_ text: String, of current: ZoneRange?) -> Outcome {
    guard let last = led(text) else { return .refused(LightingCopy.ledNotEntered) }
    guard let current else { return .range(ZoneRange(first: last, last: last)) }
    guard last >= current.first else { return .refused(LightingCopy.lastBeforeFirst) }
    return last == current.last ? .unchanged : .range(ZoneRange(first: current.first, last: last))
  }

  /// Stores what was entered as one step of the draft; the refusal, if
  /// there is one, the draft's own too. Nothing is sent.
  @MainActor static func store(_ outcome: Outcome, zone: Int, in draft: Draft) -> String? {
    switch outcome {
    case .unchanged: return nil
    case .refused(let sentence): return sentence
    case .range(let range):
      do throws(EditRejection) {
        try draft.setRange(
          zone: zone, first: range.stored.firstLED, count: range.stored.ledCount)
        return nil
      } catch .notEditable {
        return LightingCopy.ledsOfAKeptEffect
      } catch {
        return LightingCopy.ledsNotChanged
      }
    }
  }
}

/// First and Last while they are typed into. The field with the keyboard is
/// registered with the window, so what was typed is entered before a
/// review opens, before another zone is selected and before the page is
/// left.
@MainActor @Observable final class ZoneLEDsEditor {
  enum End { case first, last }

  struct Context {
    var zone: Int
    var device: DeviceModel
    var window: WindowState
  }

  var first = ""
  var last = ""
  @ObservationIgnored private var editing: End?
  @ObservationIgnored private var token: WindowState.EditToken?

  /// The zone's range as its record stores it.
  static func range(_ context: Context) -> ZoneRange? {
    guard let records = context.device.draft.content?.config.lighting?.records,
      records.indices.contains(context.zone)
    else { return nil }
    return ZoneLEDsEntry.stored(records[context.zone])
  }

  /// The fields show what is stored.
  func show(_ context: Context) {
    let range = Self.range(context)
    first = range.map { String($0.first) } ?? ""
    last = range.map { String($0.last) } ?? ""
    context.window.noteTyping()
  }

  func focus(_ end: End, _ context: Context) {
    // Registering displaces the field that had the keyboard before, this
    // row's other field too: what is being edited is set after it.
    token = context.window.registerEdit(
      // Called before a page switch, a command or a review, which a
      // refusal that appears during the commit would call off: the refusal
      // is said once that action has gone ahead.
      commit: { [weak self] in self?.enter(context, refusingLater: true) },
      hasTypedText: { [weak self] in self?.holdsTypedText(context) ?? false },
      displaced: { [weak self] in
        self?.editing = nil
        self?.token = nil
      })
    editing = end
  }

  func typed(_ context: Context) {
    context.window.noteTyping()
  }

  /// The field lost the keyboard: what it holds is entered.
  func blur(_ context: Context) {
    enter(context)
    if let token { context.window.unregisterEdit(token) }
    token = nil
    editing = nil
  }

  /// Whether the field with the keyboard holds text that is not the
  /// stored LED.
  func holdsTypedText(_ context: Context) -> Bool {
    guard let editing else { return false }
    let range = Self.range(context)
    let typed = (editing == .first ? first : last).trimmingCharacters(in: .whitespaces)
    let stored = range.map { String(editing == .first ? $0.first : $0.last) } ?? ""
    return typed != stored
  }

  /// Return, or the keyboard leaving the field. Text that is the stored
  /// LED is no edit.
  func enter(_ context: Context, refusingLater: Bool = false) {
    guard let editing, holdsTypedText(context) else { return }
    let range = Self.range(context)
    let outcome =
      editing == .first
      ? ZoneLEDsEntry.first(first, of: range) : ZoneLEDsEntry.last(last, of: range)
    let refusal = ZoneLEDsEntry.store(outcome, zone: context.zone, in: context.device.draft)
    show(context)
    guard let refusal else { return }
    if refusingLater {
      Task { @MainActor in context.window.notice = .refused(refusal) }
    } else {
      context.window.notice = .refused(refusal)
    }
  }

}
