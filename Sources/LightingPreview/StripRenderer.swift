import QuadroKit

/// Draws what a `Lighting` would show on the strip. This is an imitation of
/// the device, for the eye, and not the device's own program: its timing is
/// guessed. It asks no clock and takes no chance of its own: the time and
/// the seed are given, so a frame drawn on its own depends on its arguments
/// alone. A renderer that is kept also remembers, for a zone that follows a
/// sensor, the value that zone has come to: see `frame(at:inputs:)`.
public struct StripRenderer: Sendable {
  /// The step in which the preview's time moves.
  public static let tick = Duration.milliseconds(20)

  private let lighting: Lighting
  private var states: [EffectState]

  public init(lighting: Lighting, seed: UInt64) {
    self.lighting = lighting
    states = lighting.records.indices.map { EffectState(seed: seed, zone: $0) }
  }

  /// The frame at `time` since the preview began; a time before that is
  /// the beginning. With the same `inputs` as every frame before it, it is
  /// the frame `frame(of:at:inputs:seed:)` gives for the same time. After
  /// other inputs, a zone that follows a sensor is still on its way to the
  /// new value, as "Smoothing" has it.
  public mutating func frame(at time: Duration, inputs: PreviewInputs) -> StripFrame {
    // Whole ticks, held inside what a whole number can count.
    let tick = Int(min(max(time / Self.tick, 0), 1e15))
    guard !lighting.strip.isOff else { return .unlit }
    let brightness = min(max(lighting.strip.brightness, 0), 255)
    var frame = StripFrame.unlit
    // From the last zone to the first, so that of two zones on one LED the
    // one with the lower index is drawn last and shows.
    for (index, record) in lighting.records.enumerated().reversed() where record.isInUse {
      // The effect draws the zone as long as it is stored, up to what its
      // field can hold; what lies past the strip's last LED is left out.
      let count = min(max(record.ledCount, 0), 255)
      let first = min(max(record.firstLED, 0), Lighting.ledLimit)
      let end = min(first + count, Lighting.ledLimit)
      states[index].follow(
        reading: SourceFollowing.reading(of: record.source, inputs: inputs), tick: tick,
        rising: record.smoothingRising, falling: record.smoothingFalling)
      guard first < end else { continue }
      let cells = Self.cells(of: record, count: count, tick: tick, state: states[index])
      for led in first..<end {
        frame.shown[led] = index
        switch cells[led - first] {
        case .lit(let colour):
          let scaled = Colour.scaled(colour, by: brightness)
          frame.leds[led] = scaled == .black ? nil : scaled
          frame.unknown[led] = false
        case .unknown:
          frame.leds[led] = nil
          frame.unknown[led] = brightness > 0
        }
      }
    }
    return frame
  }

  /// The frame of `lighting` at `time` since the preview began.
  public static func frame(
    of lighting: Lighting, at time: Duration, inputs: PreviewInputs, seed: UInt64
  ) -> StripFrame {
    var renderer = StripRenderer(lighting: lighting, seed: seed)
    return renderer.frame(at: time, inputs: inputs)
  }

  /// The `count` LEDs of one zone, from its first.
  private static func cells(
    of record: LEDRecord, count: Int, tick: Int, state: EffectState
  ) -> [Cell] {
    guard let spec = EffectCatalogue.spec(record.kind) else {
      // No effect, one a computer feeds, a code without a name.
      return Array(repeating: .unknown, count: count)
    }
    let followed = SourceFollowing.followed(record, spec: spec, level: state.level)
    guard let view = EffectView(followed.record) else {
      return Array(repeating: .unknown, count: count)
    }
    let cells = cells(of: view, count: count, tick: tick, state: state)
    guard followed.brightness < 255 else { return cells }
    return cells.map { .mixed(.dark, $0, weight: followed.brightness * full / 255) }
  }

  /// The zone as its effect draws it. Every kind that can be edited has
  /// its picture here; the others have no `EffectView` and do not come
  /// this far.
  private static func cells(
    of view: EffectView, count: Int, tick: Int, state: EffectState
  ) -> [Cell] {
    switch view.spec.kind {
    case .singleColour:
      return StillEffects.singleColour(view, count: count)
    case .colourGradient:
      return StillEffects.colourGradient(view, count: count, tick: tick)
    case .breathing:
      return FadeEffects.breathing(view, count: count, tick: tick)
    case .blinking:
      return FadeEffects.blinking(view, count: count, tick: tick, state: state)
    case .colourChange:
      return FadeEffects.colourChange(view, count: count, tick: tick, state: state)
    case .colourSequence:
      return FadeEffects.colourSequence(view, count: count, tick: tick, state: state)
    case .sequence:
      return FadeEffects.sequence(view, count: count, tick: tick, state: state)
    case .colourShift:
      return RainbowEffects.colourShift(view, count: count, tick: tick)
    case .rotatingRainbow:
      return RainbowEffects.rotatingRainbow(view, count: count, tick: tick)
    case .swipingRainbow:
      return RainbowEffects.swipingRainbow(view, count: count, tick: tick)
    case .scanner:
      return RunningEffects.runner(view, turns: true, count: count, tick: tick, state: state)
    case .laser:
      return RunningEffects.runner(view, turns: false, count: count, tick: tick, state: state)
    case .wave:
      return RunningEffects.wave(view, count: count, tick: tick, state: state)
    case .flame:
      return ParticleEffects.flame(view, count: count, tick: tick, state: state)
    case .rain:
      return ParticleEffects.falling(
        view, ParticleEffects.rain, count: count, tick: tick, state: state)
    case .snowfall:
      return ParticleEffects.falling(
        view, ParticleEffects.snowfall, count: count, tick: tick, state: state)
    case .stardust:
      return ParticleEffects.falling(
        view, ParticleEffects.stardust, count: count, tick: tick, state: state)
    case .colourSwitch:
      return SensorEffects.colourSwitch(view, count: count, tick: tick, level: state.level)
    case .barGraph:
      return SensorEffects.barGraph(
        view, count: count, tick: tick, level: state.level, peak: state.peak)
    case .none, .computerFed, .unknown:
      return Array(repeating: .unknown, count: count)
    }
  }
}
