import QuadroKit

/// How long each effect takes, by its speed. Every row is a first guess,
/// to be replaced by a time compared with a strip by eye.
enum PreviewTiming {
  /// The ticks of one period at speed 1, 50 and 100.
  struct Row: Equatable, Sendable {
    var slowest: Int
    var middle: Int
    var fastest: Int

    /// The ticks of one period at `speed`, on straight lines between the
    /// three; a speed outside 1 to 100 is used at the nearest end. Never
    /// under one tick.
    func period(atSpeed speed: Int) -> Int {
      let speed = min(max(speed, 1), 100)
      let ticks =
        speed <= 50
        ? slowest + (speed - 1) * (middle - slowest) / 49
        : middle + (speed - 50) * (fastest - middle) / 50
      return max(ticks, 1)
    }
  }

  private static func seconds(_ slowest: Int, _ middle: Int, _ fastest: Int) -> Row {
    Row(
      slowest: slowest * ticksASecond, middle: middle * ticksASecond,
      fastest: fastest * ticksASecond)
  }

  static let ticksASecond = 50

  /// One turn of the gradient through its zone, by its rotation.
  static let colourGradient = seconds(60, 6, 2)

  /// One rise and fall of Breathing, without its pauses.
  static let breathing = seconds(20, 4, 1)
  /// One blink: a colour, then the background.
  static let blinking = Row(slowest: 500, middle: 100, fastest: 20)
  /// The time one colour of Colour change has.
  static let colourChange = seconds(20, 4, 1)
  /// One colour of Colour sequence coming in over the zone.
  static let colourSequence = seconds(20, 4, 1)
  /// The rest after it, by "Colour change speed".
  static let colourSequenceRest = seconds(20, 4, 1)
  /// One colour of Sequence sliding in over the zone.
  static let sequence = seconds(20, 4, 1)
  /// One swing of Colour shift through a place of its zone.
  static let colourShift = seconds(30, 6, 2)
  /// One turn of Rotating rainbow.
  static let rotatingRainbow = seconds(30, 6, 2)
  /// One run of Swiping rainbow's point through its zone.
  static let swipingRainbow = seconds(20, 4, 1)
  /// One pass of its hue through its colour range.
  static let swipingRainbowColour = seconds(60, 12, 4)

  /// One run of Scanner's light from one end of its zone to the other.
  static let scanner = Row(slowest: 500, middle: 100, fastest: 25)
  /// One run of Laser's light through its zone.
  static let laser = Row(slowest: 500, middle: 100, fastest: 25)
  /// One run of a swell of Wave through its zone.
  static let wave = Row(slowest: 500, middle: 100, fastest: 25)
  /// One drop's run, for Rain, Snowfall and Stardust.
  static let rain = Row(slowest: 300, middle: 75, fastest: 20)
  static let snowfall = Row(slowest: 1000, middle: 250, fastest: 75)
  static let stardust = Row(slowest: 500, middle: 150, fastest: 50)
  /// The ticks from one flicker of Flame to the next.
  static let flameStep = 5

  /// One blink of Colour switch and Bar graph: dark for its second half.
  static let sensorBlink = ticksASecond
  /// How long Bar graph's peak stays where the value has been.
  static let peakHold = 2 * ticksASecond
  /// The ticks a zone takes to come most of the way to its source's value,
  /// for each step of "Smoothing".
  static let smoothing = 5
}
