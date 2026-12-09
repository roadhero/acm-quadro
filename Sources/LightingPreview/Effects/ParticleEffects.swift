import QuadroKit

/// The effects made of many small lights: Flame, Rain, Snowfall and
/// Stardust. How each moves is this app's picture of it, and every time is
/// a guess.
enum ParticleEffects {
  /// The colours of a fire, from its edge to its heart.
  private static let ember = HSV(hue: 0, saturation: 255, value: 255)
  private static let heart = HSV(hue: 190, saturation: 255, value: 255)

  /// Flame: every LED flickers by its own chance between the background
  /// and a fire's colours. "Intensity" is how high the flames can go: at 1
  /// the zone is almost its background.
  static func flame(_ view: EffectView, count: Int, tick: Int, state: EffectState) -> [Cell] {
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let intensity = view.inRange(.intensity) ?? 1
    let step = tick / PreviewTiming.flameStep
    let within = (tick % PreviewTiming.flameStep) * full / PreviewTiming.flameStep
    // The heat of each LED at this step and at the next; between the two
    // it moves in a straight line.
    var now = state.chance(forTurn: step)
    var next = state.chance(forTurn: step + 1)
    return (0..<count).map { _ in
      let from = now.next(below: full + 1)
      let to = next.next(below: full + 1)
      let heat = (from + (to - from) * within / full) * intensity / 100
      let fire = Cell.mixed(Cell(ember), Cell(heart), weight: heat)
      return .mixed(background, fire, weight: heat)
    }
  }

  /// What tells Rain, Snowfall and Stardust apart.
  struct Fall {
    var timing: PreviewTiming.Row
    /// Whether the drop is soft at its head too, and not only behind.
    var softHead: Bool
    /// Whether the drop rises from dark and sinks back over its run.
    var twinkles: Bool
  }

  static let rain = Fall(timing: PreviewTiming.rain, softHead: false, twinkles: false)
  static let snowfall = Fall(timing: PreviewTiming.snowfall, softHead: true, twinkles: false)
  static let stardust = Fall(timing: PreviewTiming.stardust, softHead: true, twinkles: true)

  /// Rain, Snowfall and Stardust: up to "Drops" lights run through the
  /// zone over the background, one behind another. A drop is "Drop size"
  /// of a quarter of the zone long and goes "Run time" of the way before
  /// it is gone. Rain's drop has a hard head and a tail; Snowfall's is
  /// slower and soft all round; Stardust's also rises from dark and sinks
  /// back. With "Random" the wait before each drop is by chance.
  static func falling(
    _ view: EffectView, _ fall: Fall, count: Int, tick: Int, state: EffectState
  ) -> [Cell] {
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let colour = view.colour(.colour).map(Cell.init) ?? .unknown
    guard count > 0 else { return [] }
    let travel = fall.timing.period(atSpeed: view.inRange(.dropSpeed) ?? 1)
    let shortest = view.inRange(.shortestInterval) ?? 0
    let longest = view.inRange(.longestInterval) ?? 0
    let drops = max(view.inRange(.drops) ?? 1, 1)
    let slot = travel + max(shortest, longest) * travel / 100
    let zone = count * full
    let length = max((view.inRange(.dropSize) ?? 1) * zone / 400, full)
    let soft = (view.inRange(.dropSmoothness) ?? 1) * length / 100
    // The way a drop goes: from before the first LED to "Run time" of the
    // zone, and at least one LED.
    let way = max((view.inRange(.runTime) ?? 0) * zone / 100, full) + length
    let back = view.isOn(.reverse) == true

    var levels = [Int](repeating: 0, count: count)
    for lane in 0..<drops {
      let run = Run(
        tick: tick, travel: travel, shortest: shortest, longest: longest,
        byChance: view.isOn(.random) == true, state: state, lane: lane,
        ahead: slot * lane / drops)
      guard let progress = run.progress else { continue }
      let head = progress * way / full
      let glow = fall.twinkles ? Hue.thereAndBack(progress) : full
      for led in 0..<count {
        let place = (back ? count - 1 - led : led) * full
        let level = Light.level(
          at: place, tail: head - length, head: head, rise: fall.softHead ? soft / 2 : 0,
          fall: fall.softHead ? soft / 2 : soft)
        levels[led] = max(levels[led], level * glow / full)
      }
    }
    return levels.map { .mixed(background, colour, weight: $0) }
  }
}
