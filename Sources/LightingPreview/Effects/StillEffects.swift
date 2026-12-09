import QuadroKit

/// One LED of a zone as its effect draws it, before the strip's brightness.
enum Cell: Equatable, Sendable {
  case lit(RGB8)
  /// The preview has no picture of it.
  case unknown

  init(_ colour: HSV) {
    self = colour.rgb.map(Cell.lit) ?? .unknown
  }
}

extension EffectView {
  /// A parameter at the nearest value inside its range: what the preview
  /// draws for a stored value outside it.
  func inRange(_ parameter: EffectParameter) -> Int? {
    guard let stored = self[parameter],
      let range = spec.parameters.first(where: { $0.parameter == parameter })?.range
    else { return nil }
    return min(max(stored, range.lowerBound), range.upperBound)
  }
}

enum StillEffects {
  /// Single colour: its one colour on every LED.
  static func singleColour(_ view: EffectView, count: Int) -> [Cell] {
    Array(repeating: view.colour(.colour).map(Cell.init) ?? .unknown, count: count)
  }

  /// Colour gradient: each colour of the list has a part of the zone, and
  /// the parts end at the limits. A colour stands pure at the middle of its
  /// part, the first from the zone's start and the last to its end, and
  /// between two middles one colour runs into the next. With a rotation the
  /// whole moves through the zone and comes round.
  static func colourGradient(_ view: EffectView, count: Int, tick: Int) -> [Cell] {
    let span = 1000
    // One colour more than the stored count, which is taken inside its range.
    let length = (view.inRange(.colourCount) ?? 1) + 1
    let colours = (0..<length).map { view.colour(.listed($0)).map(Cell.init) ?? .unknown }
    // The limits in use, each no lower than the one before it.
    var limits: [Int] = []
    for index in 0..<(length - 1) {
      limits.append(max(view.inRange(.limit(index)) ?? span, limits.last ?? 0))
    }
    let edges = [0] + limits + [span]
    let stops = (0..<length).map { (edges[$0] + edges[$0 + 1]) / 2 }

    let rotation = view.inRange(.rotation) ?? 0
    var shift = 0
    if rotation > 0 {
      let period = PreviewTiming.colourGradient.period(atSpeed: rotation)
      shift = (tick % period) * span / period
      if shift > 0, view.isOn(.reverseRotation) == true { shift = span - shift }
    }
    let reversed = view.isOn(.reverse) == true

    return (0..<count).map { led in
      var place = count > 1 ? led * span / (count - 1) : 0
      if reversed { place = span - place }
      if shift > 0 { place = (place + shift) % span }
      guard let next = stops.firstIndex(where: { $0 >= place }) else { return colours[length - 1] }
      guard next > 0, stops[next] > place else { return colours[next] }
      let width = stops[next] - stops[next - 1]
      let weight = place - stops[next - 1]
      guard case .lit(let first) = colours[next - 1], case .lit(let second) = colours[next]
      else { return .unknown }
      return .lit(Colour.mixed(first, second, weight: weight, of: width))
    }
  }
}
