import QuadroKit

/// The names of the lighting effects and of what each is made of: one word
/// for one thing, wherever the app says it. Every switch is over all
/// cases, so a new effect or setting does not compile until it has a name.
public enum EffectLabels {
  // MARK: Effects

  /// The effect's name. A record without an effect is "Not used"; a code
  /// the app has no name for is said with its number.
  public static func name(_ kind: EffectKind) -> String {
    switch kind {
    case .none: notUsed
    case .singleColour: "Single colour"
    case .breathing: "Breathing"
    case .rotatingRainbow: "Rotating rainbow"
    case .blinking: "Blinking"
    case .colourChange: "Colour change"
    case .sequence: "Sequence"
    case .scanner: "Scanner"
    case .laser: "Laser"
    case .wave: "Wave"
    case .colourSequence: "Colour sequence"
    case .colourShift: "Colour shift"
    case .barGraph: "Bar graph"
    case .flame: "Flame"
    case .rain: "Rain"
    case .snowfall: "Snowfall"
    case .stardust: "Stardust"
    case .colourSwitch: "Colour switch"
    case .swipingRainbow: "Swiping rainbow"
    case .colourGradient: "Colour gradient"
    case .computerFed(.soundFlash): "Sound flash"
    case .computerFed(.soundBars): "Sound bars"
    case .computerFed(.soundSlider): "Sound slider"
    case .computerFed(.soundShift): "Sound shift"
    case .computerFed(.ambient): "AMBIENTpx"
    case .unknown(let code): "Unknown effect (code \(code))"
    }
  }

  public static let notUsed = "Not used"

  /// The effect's name as a row of the zones lists it: an effect that only
  /// a computer feeds says so.
  public static func listed(_ kind: EffectKind) -> String {
    if case .computerFed = kind { return "\(name(kind)) · needs a computer" }
    return name(kind)
  }

  /// One line on what the effect does, under the picker. `nil` for what
  /// cannot be chosen.
  public static func caption(_ kind: EffectKind) -> String? {
    switch kind {
    case .singleColour: "One colour on every LED of the zone."
    case .colourGradient: "Two to four colours across the zone."
    case .breathing: "Brightness rises and falls."
    case .blinking: "Colours blink over a background."
    case .colourChange: "The zone changes from colour to colour."
    case .colourSequence: "Colours fade in, one after another."
    case .sequence: "Colours slide in, one after another."
    case .colourShift: "Colours shift back and forth."
    case .rotatingRainbow: "A rainbow moves around the zone."
    case .swipingRainbow: "A rainbow sweeps through the zone."
    case .scanner: "A light runs back and forth."
    case .laser: "A block of light runs through."
    case .wave: "Waves of colour run through."
    case .flame: "A flickering flame."
    case .rain: "Drops fall along the zone."
    case .snowfall: "Flakes fall along the zone."
    case .stardust: "Sparks fall along the zone."
    case .colourSwitch: "The colour depends on a sensor’s value."
    case .barGraph: "A bar as long as a sensor’s value."
    case .none, .computerFed, .unknown: nil
    }
  }

  /// The three sections of the effect picker.
  public enum Section: CaseIterable, Sendable {
    case still, animated, followsASensor

    public var title: String {
      switch self {
      case .still: "Still"
      case .animated: "Animated"
      case .followsASensor: "Follows a sensor"
      }
    }

    /// The effects of the section, in the order the picker lists them.
    public var effects: [EffectKind] {
      switch self {
      case .still: [.singleColour, .colourGradient]
      case .animated:
        [
          .breathing, .blinking, .colourChange, .colourSequence, .sequence, .colourShift,
          .rotatingRainbow, .swipingRainbow, .scanner, .laser, .wave, .flame, .rain, .snowfall,
          .stardust,
        ]
      case .followsASensor: [.colourSwitch, .barGraph]
      }
    }
  }

  // MARK: Settings

  /// What a falling light of the effect is called: Rain's is a drop,
  /// Snowfall's a flake, Stardust's a spark.
  private static func particle(of kind: EffectKind) -> String {
    switch kind {
    case .snowfall: "Flake"
    case .stardust: "Spark"
    case .none, .singleColour, .breathing, .rotatingRainbow, .blinking, .colourChange, .sequence,
      .scanner, .laser, .wave, .colourSequence, .colourShift, .barGraph, .flame, .rain,
      .colourSwitch, .swipingRainbow, .colourGradient, .computerFed, .unknown:
      "Drop"
    }
  }

  /// The length of a list where it has a row of its own beside the list's,
  /// which carries the plain word: "Number of colours". `nil` for every
  /// other setting.
  public static func countLabel(_ parameter: EffectParameter) -> String? {
    switch parameter {
    case .colourCount: "Number of colours"
    case .stepCount: "Number of steps"
    case .partCount: "Number of parts"
    default: nil
    }
  }

  /// The label of a setting of `kind`; `nil` for a slot the effect needs
  /// at one value, which has no control.
  public static func label(_ parameter: EffectParameter, of kind: EffectKind) -> String? {
    switch parameter {
    case .speed: "Speed"
    case .intensity: "Intensity"
    case .pauseAtBrightest: "Pause at brightest"
    case .pauseAtDimmest: "Pause at dimmest"
    case .colourRange: "Colour range"
    case .colourCount: "Colours"
    case .colourChangeSpeed: "Colour change speed"
    case .totalArea: "Total area"
    case .smoothness: "Smoothness"
    case .width: "Width"
    case .pauseAfter: "Pause after"
    case .pauseBefore: "Pause before"
    case .startDelay: "Start delay"
    case .shortestInterval: "Shortest interval"
    case .longestInterval: "Longest interval"
    case .dropSpeed: "\(particle(of: kind)) speed"
    case .drops: "\(particle(of: kind))s"
    case .dropSize: "\(particle(of: kind)) size"
    case .dropSmoothness: "\(particle(of: kind)) smoothness"
    case .runTime: "Run time"
    case .pointSpeed: "Point speed"
    case .pointSmoothness: "Point smoothness"
    case .pointSize: "Point size"
    case .emptyAt: "Empty at"
    case .fullAt: "Full at"
    case .rotation: "Rotation"
    case .partCount: "Parts"
    case .stepCount: "Steps"
    case .limit(let index):
      // A gradient's limit is where a colour ends; a step's and a part's
      // is where the next begins.
      kind == .colourGradient ? "Colour \(index + 1) ends at" : "Limit \(index + 1)"
    case .fixed: nil
    }
  }

  /// The label of a switch of `kind`; `nil` for bits the effect needs set,
  /// which have no control.
  public static func label(_ option: EffectOption, of kind: EffectKind) -> String? {
    switch option {
    case .reverse: "Reverse direction"
    case .reverseRotation: "Reverse rotation"
    case .circular: "Circular"
    case .fade: kind == .colourSwitch ? "Fade between colours" : "Fade"
    case .fadeIn: "Fade in"
    case .fadeOut: "Fade out"
    case .fadeParts: "Fade parts"
    case .random: "Random"
    case .randomColour: "Random colour"
    case .slideColours: "Slide colours"
    case .colourMode2: "Colour mode 2"
    case .colourChange: "Colour change"
    case .showBar: "Show bar"
    case .showParts: "Show parts"
    case .showPeak: "Show peak"
    case .blink: "Blink"
    case .fixed: nil
    }
  }

  /// The label of a colour; `nil` for a slot the effect needs at one
  /// colour, which has no control.
  public static func label(_ role: ColourRole) -> String? {
    switch role {
    case .colour: "Colour"
    case .background: "Background"
    case .start: "Start colour"
    case .peak: "Peak"
    case .listed(let index): "Colour \(index + 1)"
    case .step(let index): "Step \(index + 1)"
    case .part(let index): "Part \(index + 1)"
    case .fixed: nil
    }
  }

  /// What a curve drives, as one word; `nil` for a curve the effect does
  /// not use.
  public static func word(_ use: CurveUse) -> String? {
    switch use {
    case .speed: "Speed"
    case .brightness: "Brightness"
    case .saturation: "Saturation"
    case .intensity: "Intensity"
    case .rotation: "Rotation"
    case .unused: nil
    }
  }

  /// The title of a curve's switch: "Speed follows the sensor".
  public static func follows(_ use: CurveUse) -> String? {
    word(use).map { "\($0) follows the sensor" }
  }
}
