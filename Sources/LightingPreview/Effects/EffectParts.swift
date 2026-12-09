import QuadroKit

/// Whole-number positions and levels run from 0 to this.
let full = 1000

extension Cell {
  static let dark = Cell.lit(.black)

  /// The cell `weight` of `full` along the way from `first` to `second`.
  /// Where both have a part in it and one cannot be drawn, neither can the
  /// mix.
  static func mixed(_ first: Cell, _ second: Cell, weight: Int) -> Cell {
    if weight <= 0 { return first }
    if weight >= full { return second }
    guard case .lit(let from) = first, case .lit(let to) = second else { return .unknown }
    return .lit(Colour.mixed(from, to, weight: weight, of: full))
  }
}

extension EffectView {
  /// The colours of the effect's list that are in use, in order: as many
  /// as the stored count says, taken inside its range. Never empty: an
  /// effect without a list has one cell that cannot be drawn.
  var list: [Cell] {
    guard let counted = spec.counted else { return [.unknown] }
    let length = (inRange(counted.parameter) ?? 0) + counted.offset
    return (0..<max(length, 1)).map { colour(.listed($0)).map(Cell.init) ?? .unknown }
  }

  /// Which colour of a list of `length` the `turn`-th cycle shows: the
  /// next in order, or with "Random colour" any of them.
  func listIndex(turn: Int, length: Int, state: EffectState) -> Int {
    guard isOn(.randomColour) == true else { return turn % length }
    var random = state.chance(forTurn: turn)
    return random.next(below: length)
  }
}

/// A point in a cycle that repeats every `period` ticks.
struct Beat {
  /// How many whole cycles have passed.
  var turn: Int
  /// How far the current one has come, 0 up to `full`.
  var progress: Int

  init(tick: Int, period: Int) {
    let period = max(period, 1)
    turn = tick / period
    progress = (tick % period) * full / period
  }
}

enum Sweep {
  /// How much of LED `led` of `count` a front has covered that moves from
  /// the zone's first LED to its last as `progress` goes from 0 to `full`:
  /// 0 ahead of it, `full` behind it. `smoothness`, 0 to 100, is how much
  /// of the zone the front's soft edge spans. With `reversed` the front
  /// comes from the last LED.
  static func cover(
    led: Int, count: Int, progress: Int, smoothness: Int, reversed: Bool
  ) -> Int {
    let place = (reversed ? count - 1 - led : led) * full
    let edge = max(smoothness * count * full / 100, 1)
    // The front starts before the first LED and ends an edge past the last.
    let front = progress * (count * full + edge) / full
    return min(max((front - place) * full / edge, 0), full)
  }
}

enum Hue {
  /// `colour` with its hue moved on by `shift`, round the turn. A colour
  /// whose own hue is outside the turn cannot be drawn.
  static func moved(_ colour: HSV?, by shift: Int) -> Cell {
    guard let colour, (0..<HSV.hueTurn).contains(colour.hue) else { return .unknown }
    let hue = ((colour.hue + shift) % HSV.hueTurn + HSV.hueTurn) % HSV.hueTurn
    return Cell(HSV(hue: hue, saturation: colour.saturation, value: colour.value))
  }

  /// A rise and fall: 0 at 0, `full` at half of `full`, 0 again at `full`.
  static func thereAndBack(_ progress: Int) -> Int {
    let place = ((progress % full) + full) % full
    return place <= full / 2 ? place * 2 : (full - place) * 2
  }
}
