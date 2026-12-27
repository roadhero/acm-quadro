import QuadroKit

/// The sentences and labels of the Lighting page that need nothing but a
/// number or a name to be said. A zone is "Zone n", counted from 1; the
/// strip is "the strip".
public enum LightingCopy {
  // MARK: Counting

  /// "1 zone", "4 zones".
  public static func zones(_ count: Int) -> String {
    count == 1 ? "1 zone" : "\(count) zones"
  }

  /// "1 LED", "25 LEDs".
  public static func leds(_ count: Int) -> String {
    count == 1 ? "1 LED" : "\(count) LEDs"
  }

  /// "Zone 2".
  public static func zone(_ number: Int) -> String { "Zone \(number)" }

  /// A run of LEDs: "LEDs 16–40", and "LED 7" for one.
  public static func range(first: Int, last: Int) -> String {
    first == last ? "LED \(first)" : "LEDs \(first)–\(last)"
  }

  // MARK: The sidebar's row

  /// In the name's place while the strip is off.
  public static let off = "Off"
  /// And while it is on with no zone that has an effect.
  public static let noZones = "No zones"

  // MARK: The header's switch

  /// The switch's own words, beside it.
  public static func stripSwitch(isOn: Bool) -> String { isOn ? "On" : "Off" }

  public static func stripSwitchSpoken(isOn: Bool) -> String { isOn ? "Strip, on" : "Strip, off" }
  public static let stripSwitchHelp =
    "Should turn every LED on or off. Written with your other changes."

  // MARK: Preview

  public static let preview = "Preview"
  /// Stands under every preview, always.
  public static let previewIsAnApproximation =
    "An approximation of what the LEDs will do. They should change when you write."
  public static let stripIsOff = "The strip is off."
  public static let noZoneHasAnEffect = "No zone has an effect."
  public static let play = "Play"
  public static let pause = "Pause"
  /// Added to the preview's sentence while a zone follows the flow: the
  /// app has no flow reading to draw it with.
  public static let previewWithoutFlow =
    "A zone that follows the flow is drawn without a reading."
  public static let stripPreview = "Strip preview"
  public static let playPreview = "Play preview"
  public static let pausePreview = "Pause preview"

  /// One run of the preview as it is spoken: "LEDs 1 to 15, Zone 1, Colour
  /// switch." With `cannotDraw`, the preview has no picture of it.
  public static func previewRun(
    first: Int, last: Int, zone number: Int, effect: String, cannotDraw: Bool
  ) -> String {
    let leds = first == last ? "LED \(first)" : "LEDs \(first) to \(last)"
    return "\(leds), \(zone(number)), \(effect)\(cannotDraw ? ", not drawn" : "")."
  }

  /// The preview as one value: how many LEDs, then its runs.
  public static func previewSpoken(count: Int, runs: [String]) -> String {
    (["An approximation.", leds(count) + "."] + runs).joined(separator: " ")
  }

  // MARK: Zones card

  public static let zonesTitle = "Zones"
  public static let upperZoneShows = "The upper zone shows where zones overlap."
  /// The same while it is not confirmed which of two zones shows.
  public static let upperZoneShouldShow =
    "The upper zone should show where zones overlap. Not yet confirmed."
  /// Why: the help tag of that sentence.
  public static let zoneOrderNotSeen =
    "Which of two zones shows where they overlap has not been seen on a strip."
  /// What the Zones card says of an overlap, by whether the order of the
  /// zones is confirmed.
  public static func whichZoneShows(isConfirmed: Bool) -> String {
    isConfirmed ? upperZoneShows : upperZoneShouldShow
  }
  public static let numberColumn = "#"
  public static let effectColumn = "Effect"
  public static let ledsColumn = "LEDs"
  public static let setUpZone = "Set Up Zone"
  public static let remove = "Remove"
  public static let moveZoneUp = "Move Zone Up"
  public static let moveZoneDown = "Move Zone Down"

  /// The LEDs of a zone in its row: "16–40", "7" for one, "none" for a
  /// zone that has no LED.
  public static func ledsOfARow(first: Int, last: Int) -> String {
    last < first ? "none" : first == last ? "\(first)" : "\(first)–\(last)"
  }

  /// A row as it is spoken: "Zone 4, Back, Rotating rainbow, LEDs 31 to
  /// 60." and "Zone 5, not used." Where zones above cover some of it,
  /// `shows` are the runs it still shows on and `coveredBy` the numbers of
  /// those zones: "…, LEDs 31 to 60, shows on LEDs 41 to 45, covered by
  /// Zones 2 and 3 elsewhere."
  public static func zoneRowSpoken(
    number: Int, name: String, effect: String, first: Int, last: Int, isInUse: Bool,
    shows: [(first: Int, last: Int)] = [], coveredBy: [Int] = []
  ) -> String {
    guard isInUse else { return "\(zone(number)), not used." }
    func run(_ first: Int, _ last: Int) -> String {
      first == last ? "LED \(first)" : "LEDs \(first) to \(last)"
    }
    let leds = last < first ? "no LEDs" : run(first, last)
    let named = name.isEmpty ? "" : ", \(name)"
    var cover = ""
    if !coveredBy.isEmpty {
      let by = coveredBy.count == 1 ? zone(coveredBy[0]) : "Zones \(listed(coveredBy.map(String.init)))"
      cover =
        shows.isEmpty
        ? ", covered by \(by)"
        : ", shows on \(listed(shows.map { run($0.first, $0.last) })), covered by \(by) elsewhere"
    }
    return "\(zone(number))\(named), \(effect), \(leds)\(cover)."
  }

  /// The actions of a row.
  public static let moveUp = "Move up"
  public static let moveDown = "Move down"
  public static let setUp = "Set up"
  public static let lanes = "Zone ranges"

  /// What the lanes say of the selected zone and of what the arrow keys
  /// move: "Zone 2, LEDs 16 to 40, moving the zone".
  public enum LaneGrip: Sendable { case zone, first, last }
  public static func lanesSpoken(number: Int, first: Int, last: Int, moving grip: LaneGrip)
    -> String
  {
    let what: String =
      switch grip {
      case .zone: "the zone"
      case .first: "its first LED"
      case .last: "its last LED"
      }
    return "\(zone(number)), LEDs \(first) to \(last), moving \(what)"
  }

  /// Said once when two zones have been exchanged: "Zone 2 is now Zone 1."
  /// Zones are counted from 1 here.
  public static func zoneMovedSpoken(from number: Int, to other: Int) -> String {
    "\(zone(number)) is now \(zone(other))."
  }

  /// Said once when a zone that was not used has been given an effect:
  /// "Zone 3 is set up with Single colour." It speaks of the settings in
  /// the window, as the other three do, and of nothing a strip shows.
  public static func zoneSetUpSpoken(number: Int, effect: String) -> String {
    "\(zone(number)) is set up with \(effect)."
  }

  /// Said once when a zone has been removed: "Zone 3 is not used."
  public static func zoneRemovedSpoken(number: Int) -> String {
    "\(zone(number)) is not used."
  }

  /// Said once when a lighting preset has been applied to the settings in
  /// the window: "Lighting preset “Evening” applied. Not yet written."
  public static func presetAppliedSpoken(name: String) -> String {
    "Lighting preset “\(name)” applied. Not yet written."
  }

  // MARK: Lanes

  public static let lanesHint =
    "Drag a zone or its ends, or focus it and use the arrow keys. Space switches between the"
    + " zone, its first LED and its last LED."

  /// The end that stops a zone that is being moved: LED 1; the last LED
  /// a zone can reach where that is the strip's last; or that LED on a
  /// strip set shorter, where it is not the strip's last.
  public enum LaneEnd: Sendable { case first, last, farthest }

  /// What a lane says of its zone: "LEDs 16–40 · 25 LEDs". Stopped by an
  /// end it says that in place of the count: "LEDs 66–90 · at the last
  /// LED", or on a shorter strip "LEDs 66–90 · at LED 90, the last a zone
  /// can reach".
  public static func lane(first: Int, last: Int, at end: LaneEnd? = nil) -> String {
    let place: String =
      switch end {
      case .first: "at the first LED"
      case .last: "at the last LED"
      case .farthest: "at LED \(Lighting.ledLimit), the last a zone can reach"
      case nil: leds(last - first + 1)
      }
    return "\(range(first: first, last: last)) · \(place)"
  }

  // MARK: Editor groups

  public static func colourGroup(count: Int) -> String { count == 1 ? "Colour" : "Colours" }
  public static let motionGroup = "Motion"
  public static let optionsGroup = "Options"
  public static let stepsGroup = "Steps"
  public static let barGroup = "Bar"
  public static let followASensorGroup = "Follow a sensor"
  public static let stripGroup = "Strip"
  public static func zoneIsNotUsed(_ number: Int) -> String { "\(zone(number)) is not used." }

  // MARK: The LEDs row

  /// Under First and Last: "25 LEDs." With `covering`, the numbers of the
  /// zones above that show on some of them, and `covered`, the LEDs they
  /// take: "25 LEDs. Zones 2 and 3 cover LEDs 31–60."
  public static func ledsCaption(
    count: Int, covering: [Int] = [], covered: (first: Int, last: Int)? = nil
  ) -> String {
    guard let covered, !covering.isEmpty else { return "\(leds(count))." }
    let who =
      covering.count == 1
      ? "\(zone(covering[0])) covers" : "Zones \(listed(covering.map(String.init))) cover"
    return "\(leds(count)). \(who) \(range(first: covered.first, last: covered.last))."
  }

  /// A zone that reaches past what the person says is on the strip.
  public static func pastTheStrip(first: Int, last: Int, onTheStrip: Int) -> String {
    "\(range(first: first, last: last)) \(first == last ? "is" : "are") past the"
      + " \(leds(onTheStrip)) set for this strip."
  }

  /// "2", "2 and 3", "2, 3 and 4".
  static func listed(_ items: [String]) -> String {
    guard let last = items.last, items.count > 1 else { return items.first ?? "" }
    return "\(items.dropLast().joined(separator: ", ")) and \(last)"
  }

  // MARK: The zone's group

  public static let name = "Name"
  public static let effect = "Effect"
  public static let leds = "LEDs"
  public static let first = "First"
  public static let last = "Last"
  public static let lastBeforeFirst = "Last cannot be before First."
  public static let ledNotEntered = "Not entered: an LED is a whole number from 1 to 90."
  /// First or Last entered on a zone whose effect the app only carries.
  public static let ledsOfAKeptEffect =
    "The LEDs were not changed: this zone’s effect is kept as stored. Choose an effect first."
  /// The draft takes no edit now.
  public static let ledsNotChanged = "The LEDs were not changed."
  /// A zone whose record holds no LED.
  public static let noLEDs = "No LEDs."

  // MARK: What is kept as stored

  /// At a setting whose value is outside what can be entered.
  public static func keptOutsideRange(_ value: Int, in range: ClosedRange<Int>) -> String {
    "Kept as stored: \(value) is outside \(range.lowerBound)–\(range.upperBound)."
  }
  /// The same for a value the device does not have: one a preset or an
  /// edit brought. It is not "kept", since the device never had it.
  public static func outsideItsRange(_ value: Int) -> String {
    "Outside its range: \(value)."
  }
  /// A hue outside the turn that a preset or an edit brought, where the
  /// device has another: "Outside its range: hue 2000."
  public static func hueOutsideItsRange(_ hue: Int) -> String {
    "Outside its range: hue \(hue)."
  }
  /// The note at a hue outside the turn: `hueIsKept` where the device has
  /// that hue itself, and "Outside its range: …" where it does not.
  public static func hueNote(_ hue: Int, deviceHasIt: Bool) -> String {
    deviceHasIt ? hueIsKept(hue) : hueOutsideItsRange(hue)
  }
  /// Under the sensor of a zone whose stored source this app has no name
  /// for.
  public static let unknownSourceNote =
    "This app does not know this source. It is kept as stored. Choose a sensor to replace it."
  public static func unknownEffectNote() -> String {
    "This app does not know this effect. It is kept as stored. Choose an effect to replace it."
  }
  public static func needsComputerNote(_ effect: String) -> String {
    "\(effect) needs a computer to feed it, and this app does not support that."
      + " It is kept as stored. Choose an effect to replace it."
  }

  // MARK: Following a sensor

  public static let value = "Value"
  public static let atFrom = "at From"
  public static let atTo = "at To"
  public static let limit = "Limit"
  public static let emptyAt = "Empty at"
  public static let fullAt = "Full at"
  public static let partsGroup = "Parts"
  /// The caption of the sensor's row by what the effect's curves drive:
  /// "Speed or brightness can follow a sensor connected to the QUADRO."
  public static func canFollow(_ words: [String]) -> String {
    guard let first = words.first else { return "" }
    let rest = words.dropFirst().map { $0.lowercased() }
    let what = ([first] + rest).joined(separator: " or ")
    return "\(what) can follow a sensor connected to the QUADRO."
  }
  /// For an effect that shows a sensor's value.
  public static let showsASensor = "The sensor whose value the zone shows."

  // MARK: Choosing an effect

  /// Under the picker for the one edit that chose another effect, with
  /// both names: "Breathing starts from its usual settings. Undo brings
  /// Wave’s back."
  public static func effectChosen(_ new: String, inPlaceOf old: String) -> String {
    "\(new) starts from its usual settings. Undo brings \(old)’s back."
  }

  // MARK: Colours

  public static let hue = "Hue"
  public static let saturation = "Saturation"
  public static let brightness = "Brightness"
  public static let hex = "Hex"
  /// The colour as the device holds it, in its own numbers.
  public static func stored(hue: Int, saturation: Int, value: Int) -> String {
    "Saves as hue \(hue) · saturation \(saturation) · brightness \(value)"
  }
  /// Beside a colour whose hue is outside the turn: it is kept, and what
  /// it holds is said.
  public static func hueIsKept(_ hue: Int) -> String {
    "Kept as stored: hue \(hue) is outside 0–\(HSV.hueTurn - 1)."
  }
  public static let addColour = "Add Colour"
  public static func removeColour(_ number: Int) -> String { "Remove Colour \(number)" }
  /// The help tag of "−": only the last colour of a list can be removed,
  /// by the button or by ⌫ with the keyboard on that colour.
  public static func removeColourHelp(_ number: Int) -> String {
    "Remove Colour \(number), the last colour"
  }
  public static func takesUpTo(colours: Int) -> String {
    "This effect takes up to \(colours) colours."
  }
  public static let hexNotEntered =
    "Not entered: a colour is six of 0–9 and A–F, like #00B4FF. Small letters are taken,"
    + " and the # can be left out."

  // MARK: Follow a sensor

  public static let sensor = "Sensor"
  public static let noSensor = "None"
  public static let flow = "Flow"
  /// A stored source the app has no name for.
  public static func source(_ id: Int) -> String { "Source \(id)" }
  /// What of an effect can follow a sensor, from what its two curves
  /// drive: "Speed or brightness can follow a sensor connected to the
  /// QUADRO."; for an effect with one, "Intensity can follow …".
  public static func followASensorCaption(_ curves: (CurveUse, CurveUse)) -> String {
    let words = [curves.0, curves.1].compactMap(EffectLabels.word)
    let what =
      words.count == 2 ? "\(words[0]) or \(words[1].lowercased())" : words.first ?? "Nothing"
    return "\(what) can follow a sensor connected to the QUADRO."
  }

  /// A curve in one sentence: "Speed 10 at 20 °C, rising to 100 at 70 °C."
  /// `what` is the word of what it drives; `from` and `to` are the source's
  /// values at either end, worded with their unit.
  public static func curve(
    _ what: String, low: Int, at from: String, high: Int, at to: String
  ) -> String {
    guard high != low else { return "\(what) \(low) from \(from) to \(to)." }
    return "\(what) \(low) at \(from), \(high < low ? "falling" : "rising") to \(high) at \(to)."
  }

  /// A sensor that was chosen for a zone and not taken by the draft.
  public static let sensorNotChosen = "Not chosen: this zone’s sensor cannot be changed."

  public static let from = "From"
  public static let to = "To"
  public static let smoothing = "Smoothing"
  public static let rising = "Rising"
  public static let falling = "Falling"
  public static let smoothingCaption = "Higher values follow the sensor more slowly."
  public static let previewAt = "Preview at"
  public static let previewAtCaption = "For the preview only. Not saved."
  public static let useNow = "Use Now"

  // MARK: Steps and parts

  /// The lowest step: everything under the first limit.
  public static let below = "Below"
  /// A step between two limits, from its own: "From 30 °C, below".
  public static func fromBelow(_ limit: String) -> String { "From \(limit), below" }
  /// The highest step: "From 38 °C".
  public static func from(_ limit: String) -> String { "From \(limit)" }
  public static let addStep = "Add Step"
  public static let removeStep = "Remove Step"
  public static let addPart = "Add Part"
  public static let removePart = "Remove Part"

  // MARK: The strip

  public static let stripBrightness = "Strip brightness"
  public static let stripBrightnessCaption = "Applies to every zone."
  public static let ledsOnTheStrip = "LEDs on the strip"
  public static let ledsOnTheStripCaption =
    "Kept by this app, for the preview only. This app cannot tell how many LEDs are connected."

  /// A number the row does not take.
  public static let ledsOnTheStripRefused = "Not entered: a strip has 1 to 90 LEDs."
  public static let ledsOnTheStripNotSaved = "The number of LEDs was not saved"

  /// The line over the page's groups while no lighting setting is
  /// confirmed.
  public static let notYetConfirmed =
    "Lighting settings are not yet confirmed, marked with this symbol."

  // MARK: Presets

  public static let applyPresetHelp = "Apply to this QUADRO’s lighting"
  public static let saveAsPreset = "Save Lighting as Preset…"
  public static let saveAsPresetTitle = "Save this QUADRO’s lighting as a preset"
  public static let saveAsPresetCaption =
    "Saves the strip’s settings and all eight zones with their names."
  public static let factoryLightingHelp = "The lighting a QUADRO is delivered with."

  // MARK: After a write

  public static let cannotSeeTheLEDs =
    "This app cannot see the LEDs. Look at the strip to check the lighting."

  /// Said with what the device has after settings that changed the
  /// lighting were sent and their save was not confirmed.
  public static let lightsMayShowTheOld = "The lights may still show the settings from before."
}
