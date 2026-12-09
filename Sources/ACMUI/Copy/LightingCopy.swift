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

  // MARK: The header's switch

  public static func stripSwitchSpoken(isOn: Bool) -> String { isOn ? "Strip, on" : "Strip, off" }
  public static let stripSwitchHelp = "Turns every LED on or off. Saved on the device."

  // MARK: Preview

  public static let preview = "Preview"
  /// Stands under every preview, always.
  public static let previewIsAnApproximation =
    "An approximation of what the LEDs will do. They change when you write."
  public static let previewShownSlower = "Shown slower than the LEDs."
  public static let stripIsOff = "The strip is off."
  public static let noZoneHasAnEffect = "No zone has an effect."
  public static let play = "Play"
  public static let pause = "Pause"

  // MARK: Zones card

  public static let zonesTitle = "Zones"
  public static let upperZoneShows = "The upper zone shows where zones overlap."
  public static let numberColumn = "#"
  public static let effectColumn = "Effect"
  public static let ledsColumn = "LEDs"
  public static let setUpZone = "Set Up Zone"
  public static let remove = "Remove"
  public static let moveZoneUp = "Move Zone Up"
  public static let moveZoneDown = "Move Zone Down"

  // MARK: Lanes

  public static let lanesHint =
    "Drag a zone or its ends, or focus it and use the arrow keys. Space switches between the"
    + " zone, its first LED and its last LED."

  /// Where a zone that is being moved has come to an end of the strip.
  public enum LaneEnd: Sendable { case first, last }

  /// What a lane says of its zone: "LEDs 16–40 · 25 LEDs". At an end of
  /// the strip it says that in place of the count: "LEDs 66–90 · at the
  /// last LED".
  public static func lane(first: Int, last: Int, at end: LaneEnd? = nil) -> String {
    let place: String =
      switch end {
      case .first: "at the first LED"
      case .last: "at the last LED"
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
    "\(range(first: first, last: last)) are past the \(leds(onTheStrip)) set for this strip."
  }

  /// "2", "2 and 3", "2, 3 and 4".
  static func listed(_ items: [String]) -> String {
    guard let last = items.last, items.count > 1 else { return items.first ?? "" }
    return "\(items.dropLast().joined(separator: ", ")) and \(last)"
  }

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
    "Stored: hue \(hue) · saturation \(saturation) · brightness \(value)"
  }
  public static let addColour = "Add Colour"
  public static func removeColour(_ number: Int) -> String { "Remove Colour \(number)" }
  public static func takesUpTo(colours: Int) -> String {
    "This effect takes up to \(colours) colours."
  }
  public static let hexNotEntered =
    "Not entered: a colour is six of 0–9 and A–F, like #00B4FF."

  // MARK: Follow a sensor

  public static let sensor = "Sensor"
  public static let noSensor = "None"
  public static let flow = "Flow"
  /// A stored source the app has no name for.
  public static func source(_ id: Int) -> String { "Source \(id)" }
  public static let followASensorCaption =
    "Speed or brightness can follow a sensor connected to the QUADRO."

  /// A curve in one sentence: "Speed 10 at 20 °C, rising to 100 at 70 °C."
  /// `what` is the word of what it drives; `from` and `to` are the source's
  /// values at either end, worded with their unit.
  public static func curve(
    _ what: String, low: Int, at from: String, high: Int, at to: String
  ) -> String {
    "\(what) \(low) at \(from), \(high < low ? "falling" : "rising") to \(high) at \(to)."
  }

  public static let from = "From"
  public static let to = "To"
  public static let smoothing = "Smoothing"
  public static let rising = "Rising"
  public static let falling = "Falling"
  public static let smoothingCaption = "Higher values follow the sensor more slowly."
  public static let previewAt = "Preview at"
  public static let previewAtCaption = "For the preview only. Not stored."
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

  // MARK: After a write

  public static let cannotSeeTheLEDs =
    "This app cannot see the LEDs. Look at the strip to check the lighting."
}
