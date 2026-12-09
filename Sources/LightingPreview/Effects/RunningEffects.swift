import QuadroKit

/// One run of a light through its zone, and the wait around it.
struct Run {
  /// Which run it is, from 0.
  var turn: Int
  /// How far the run has come, 0 up to `full`; `nil` while the zone waits
  /// for the next.
  var progress: Int?

  /// The run at `tick` of a light that takes `travel` ticks through its
  /// zone. `delay`, `shortest` and `longest` are percentages of that time:
  /// the wait before the first run, and the interval between two runs.
  /// Without `byChance` a run is followed by the longest interval. With it,
  /// a run begins up to the difference of the two late, by the chance of
  /// its turn in `lane`, so that two runs are never closer than the
  /// shortest. `ahead` moves the whole on in time, for lights that run
  /// one behind another.
  init(
    tick: Int, travel: Int, delay: Int = 0, shortest: Int = 0, longest: Int, byChance: Bool,
    state: EffectState, lane: Int = 0, ahead: Int = 0
  ) {
    let travel = max(travel, 1)
    let long = max(shortest, longest) * travel / 100
    let short = min(shortest, longest) * travel / 100
    let since = tick - delay * travel / 100
    guard since >= 0 else {
      turn = 0
      progress = nil
      return
    }
    let slot = travel + long
    let time = since + ahead
    turn = time / slot
    var late = 0
    if byChance, long > short {
      var chance = state.chance(forTurn: turn &* Run.lanes &+ lane)
      late = chance.next(below: long - short + 1)
    }
    let run = time % slot - late
    progress = (0..<travel).contains(run) ? run * full / travel : nil
  }

  /// More lanes than any effect has lights.
  static let lanes = 8
}

enum Light {
  /// How bright a light is at `place` that reaches from `tail` to `head`,
  /// 0 to `full`. All three are in thousandths of an LED. `rise` is how
  /// far in from the head it takes to reach its full, and `fall` the same
  /// from the tail; 0 for a hard end.
  static func level(at place: Int, tail: Int, head: Int, rise: Int, fall: Int) -> Int {
    guard place < head, place + full > tail else { return 0 }
    let fromHead = rise > 0 ? (head - place) * full / rise : full
    let fromTail = fall > 0 ? (place + full - tail) * full / fall : full
    return min(max(min(fromHead, fromTail), 0), full)
  }
}

/// The effects in which a light runs through the zone: Scanner, Laser and
/// Wave. How each moves is this app's picture of it, and every time is a
/// guess.
enum RunningEffects {
  /// Scanner and Laser. A light, "Width" of the zone long, runs over the
  /// background. Scanner's stays inside the zone and turns at either end;
  /// Laser's comes in at the first LED, leaves at the last and comes in
  /// again. With "Circular" the zone is a ring: what leaves at one end is
  /// at the other, and the light goes round one way.
  static func runner(
    _ view: EffectView, turns: Bool, count: Int, tick: Int, state: EffectState
  ) -> [Cell] {
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let speed = view.inRange(.speed) ?? 0
    let row = turns ? PreviewTiming.scanner : PreviewTiming.laser
    // At no speed the light stands where a run begins.
    let run =
      speed > 0
      ? Run(
        tick: tick, travel: row.period(atSpeed: speed), delay: view.inRange(.startDelay) ?? 0,
        shortest: view.inRange(.shortestInterval) ?? 0,
        longest: view.inRange(.longestInterval) ?? 0, byChance: view.isOn(.random) == true,
        state: state)
      : Run(tick: 0, travel: 1, longest: 0, byChance: false, state: state)
    guard let progress = run.progress, count > 0 else {
      return Array(repeating: background, count: count)
    }

    // "Colour change" takes the other colour first on every second run.
    // "Colour mode 2" runs the light from the one at its head into the
    // other at its tail.
    let swapped = view.isOn(.colourChange) == true && run.turn % 2 == 1
    let head = view.colour(.listed(swapped ? 1 : 0)).map(Cell.init) ?? .unknown
    let tail =
      view.isOn(.colourMode2) == true
      ? view.colour(.listed(swapped ? 0 : 1)).map(Cell.init) ?? .unknown : head

    let zone = count * full
    let length = max((view.inRange(.width) ?? 1) * zone / 100, full)
    let edge = (view.inRange(.smoothness) ?? 0) * length / 200
    let circular = view.isOn(.circular) == true
    var back = view.isOn(.reverse) == true
    let from: Int
    if circular {
      from = progress * zone / full
    } else if turns {
      if run.turn % 2 == 1 { back.toggle() }
      from = progress * (zone - length) / full
    } else {
      from = progress * (zone + length) / full - length
    }
    return (0..<count).map { led in
      let place = (back ? count - 1 - led : led) * full
      var level = Light.level(
        at: place, tail: from, head: from + length, rise: edge, fall: edge)
      if circular {
        level = max(
          level,
          Light.level(
            at: place + zone, tail: from, head: from + length, rise: edge, fall: edge))
      }
      guard level > 0 else { return background }
      // How far from the head the LED is, of the light's length.
      let along = min(max((from + length - place) % zone * full / length, 0), full)
      return .mixed(background, .mixed(head, tail, weight: along), weight: level)
    }
  }

  /// Wave: a swell of light, "Width" of the zone long and soft at both
  /// ends, runs through the zone over the background, each in the next
  /// colour of the list. With "Random" the colour and the wait before a
  /// swell are by chance. With "Circular" the zone is a ring.
  static func wave(_ view: EffectView, count: Int, tick: Int, state: EffectState) -> [Cell] {
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let speed = view.inRange(.speed) ?? 0
    let byChance = view.isOn(.random) == true
    let run =
      speed > 0
      ? Run(
        tick: tick, travel: PreviewTiming.wave.period(atSpeed: speed),
        delay: view.inRange(.startDelay) ?? 0, longest: view.inRange(.longestInterval) ?? 0,
        byChance: byChance, state: state)
      : Run(tick: 0, travel: 1, longest: 0, byChance: false, state: state)
    guard let progress = run.progress, count > 0 else {
      return Array(repeating: background, count: count)
    }
    let list = view.list
    var index = run.turn % list.count
    if byChance {
      var chance = state.chance(forTurn: run.turn &* Run.lanes &+ 1)
      index = chance.next(below: list.count)
    }

    let zone = count * full
    let length = max((view.inRange(.width) ?? 1) * zone / 100, full)
    // The swell is soft over half its length at the most smoothness.
    let edge = max((view.inRange(.smoothness) ?? 0) * length / 200, 1)
    let circular = view.isOn(.circular) == true
    let from = circular ? progress * zone / full : progress * (zone + length) / full - length
    let back = view.isOn(.reverse) == true
    return (0..<count).map { led in
      let place = (back ? count - 1 - led : led) * full
      var level = Light.level(at: place, tail: from, head: from + length, rise: edge, fall: edge)
      if circular {
        level = max(
          level,
          Light.level(
            at: place + zone, tail: from, head: from + length, rise: edge, fall: edge))
      }
      return .mixed(background, list[index], weight: level)
    }
  }
}
