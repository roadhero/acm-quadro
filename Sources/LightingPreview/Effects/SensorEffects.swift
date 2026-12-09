import QuadroKit

/// The effects that show a sensor's value: Colour switch and Bar graph.
/// How each looks is this app's picture of it.
enum SensorEffects {
  /// Whether a blinking zone is in the dark half of its blink.
  private static func isBlinkedOut(_ tick: Int) -> Bool {
    tick % PreviewTiming.sensorBlink >= PreviewTiming.sensorBlink / 2
  }

  /// The limits in use, in hundredths of the source's unit, each no lower
  /// than the one before it.
  private static func limits(_ view: EffectView, count: Int) -> [Int] {
    var limits: [Int] = []
    for index in 0..<count {
      limits.append(max((view.inRange(.limit(index)) ?? 0) * 100, limits.last ?? Int.min))
    }
    return limits
  }

  /// Colour switch: the whole zone has the colour of the step the value is
  /// in. A step begins at its limit; the lowest has none. With "Fade
  /// between colours" a step's colour stands at its limit and runs into the
  /// next step's up to that one's. With "Blink" the zone is dark for half
  /// of every second. Without a reading the value counts as below every
  /// limit.
  static func colourSwitch(_ view: EffectView, count: Int, tick: Int, level: Int?) -> [Cell] {
    if view.isOn(.blink) == true, isBlinkedOut(tick) {
      return Array(repeating: .dark, count: count)
    }
    let steps = (view.inRange(.stepCount) ?? 1) + 1
    let limits = limits(view, count: steps - 1)
    let colours = (0..<steps).map { view.colour(.step($0)).map(Cell.init) ?? .unknown }
    let level = level ?? Int.min
    let step = limits.count { level >= $0 }
    var cell = colours[step]
    if view.isOn(.fade) == true, step > 0, step < steps - 1, limits[step] > limits[step - 1] {
      cell = .mixed(
        cell, colours[step + 1],
        weight: (level - limits[step - 1]) * full / (limits[step] - limits[step - 1]))
    }
    return Array(repeating: cell, count: count)
  }

  /// Bar graph: a bar from the zone's first LED, as long as the value is
  /// of the way from "Empty at" to "Full at", over the background.
  /// - The scale is in parts that end at the limits, each with its colour.
  ///   With "Show parts" every LED of the bar has the colour of the part it
  ///   stands in; without, the whole bar has the colour of the part the
  ///   value is in. "Fade parts" runs one part's colour into the next.
  /// - Without "Show bar" only the bar's last LED is lit.
  /// - "Show peak" marks the highest value of late with the peak colour.
  /// - "Blink": at "Full at" and over, the zone is dark for half of every
  ///   second.
  /// - "Rotation" moves the whole picture round the zone by that share of
  ///   it.
  static func barGraph(
    _ view: EffectView, count: Int, tick: Int, level: Int?, peak: Int?
  ) -> [Cell] {
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    guard count > 0 else { return [] }
    let empty = (view.inRange(.emptyAt) ?? 0) * 100
    let fullAt = (view.inRange(.fullAt) ?? 0) * 100
    /// How many LEDs a value lights.
    func length(_ value: Int?) -> Int {
      guard let value, fullAt > empty else { return 0 }
      return Colour.rounded(
        min(max(value - empty, 0), fullAt - empty) * count, over: fullAt - empty)
    }
    let lit = length(level)
    if view.isOn(.blink) == true, let level, level >= fullAt, isBlinkedOut(tick) {
      return Array(repeating: .dark, count: count)
    }

    let parts = (view.inRange(.partCount) ?? 0) + 1
    let limits = limits(view, count: parts - 1)
    let colours = (0..<parts).map { view.colour(.part($0)).map(Cell.init) ?? .unknown }
    /// The colour of the scale at `value`.
    func colour(at value: Int) -> Cell {
      let part = limits.count { value >= $0 }
      guard view.isOn(.fadeParts) == true, part < parts - 1 else { return colours[part] }
      let from = part > 0 ? limits[part - 1] : empty
      guard limits[part] > from else { return colours[part] }
      return .mixed(
        colours[part], colours[part + 1],
        weight: min(max(value - from, 0), limits[part] - from) * full / (limits[part] - from))
    }

    var cells = [Cell](repeating: background, count: count)
    let wholeBar = view.isOn(.showBar) == true
    for led in 0..<lit where wholeBar || led == lit - 1 {
      // The value at the LED's middle, or the bar's own for a bar in one colour.
      let here = empty + (fullAt - empty) * (2 * led + 1) / (2 * count)
      cells[led] = colour(at: view.isOn(.showParts) == true ? here : level ?? empty)
    }
    if view.isOn(.showPeak) == true, length(peak) > 0 {
      cells[length(peak) - 1] = view.colour(.peak).map(Cell.init) ?? .unknown
    }
    if view.isOn(.reverse) == true { cells.reverse() }
    let turn = (view.inRange(.rotation) ?? 0) * count / 100 % count
    return turn == 0 ? cells : Array(cells[(count - turn)...] + cells[..<(count - turn)])
  }
}
