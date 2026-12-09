import QuadroKit

/// The effects that move a colour's hue: Colour shift, Rotating rainbow
/// and Swiping rainbow. How each moves is this app's picture of it, and
/// every time is a guess.
enum RainbowEffects {
  /// How far through its cycle an effect is whose speed can be 0, at which
  /// it stands still. With `reversed` it runs backwards.
  private static func progress(
    _ row: PreviewTiming.Row, speed: Int, tick: Int, reversed: Bool
  ) -> Int {
    guard speed > 0 else { return 0 }
    let progress = Beat(tick: tick, period: row.period(atSpeed: speed)).progress
    return reversed && progress > 0 ? full - progress : progress
  }

  /// Rotating rainbow: the hue rises along the zone from the start colour,
  /// by "Colour range" of a turn from the first LED to the last, and the
  /// whole moves round the turn.
  static func rotatingRainbow(_ view: EffectView, count: Int, tick: Int) -> [Cell] {
    let moved =
      progress(
        PreviewTiming.rotatingRainbow, speed: view.inRange(.speed) ?? 0, tick: tick,
        reversed: view.isOn(.reverse) == true) * HSV.hueTurn / full
    let spread = (view.inRange(.colourRange) ?? 0) * HSV.hueTurn / 100
    return (0..<count).map { led in
      Hue.moved(view.colour(.start), by: moved + spread * led / max(count, 1))
    }
  }

  /// Colour shift: the hue swings away from the colour by up to "Colour
  /// range" of a turn and back. The zone shows "Total area" of one such
  /// swing at a time, and the swing moves through it.
  static func colourShift(_ view: EffectView, count: Int, tick: Int) -> [Cell] {
    let moved = progress(
      PreviewTiming.colourShift, speed: view.inRange(.speed) ?? 0, tick: tick,
      reversed: view.isOn(.reverse) == true)
    let reach = (view.inRange(.colourRange) ?? 0) * HSV.hueTurn / 100
    let area = (view.inRange(.totalArea) ?? 100) * full / 100
    return (0..<count).map { led in
      let place = moved + area * led / max(count, 1)
      return Hue.moved(view.colour(.colour), by: reach * Hue.thereAndBack(place) / full)
    }
  }

  /// Swiping rainbow: a point of light, "Point size" of the zone long,
  /// runs from the first LED to the last and comes in again. Its hue moves
  /// on from the colour through "Colour range" of a turn, at "Colour
  /// change speed". The rest of the zone is dark.
  static func swipingRainbow(_ view: EffectView, count: Int, tick: Int) -> [Cell] {
    let run = Beat(
      tick: tick,
      period: PreviewTiming.swipingRainbow.period(atSpeed: view.inRange(.pointSpeed) ?? 1)
    ).progress
    let hue = Beat(
      tick: tick,
      period: PreviewTiming.swipingRainbowColour.period(
        atSpeed: view.inRange(.colourChangeSpeed) ?? 1)
    ).progress
    let reach = (view.inRange(.colourRange) ?? 1) * HSV.hueTurn / 100
    let point = Hue.moved(view.colour(.colour), by: reach * hue / full)

    // In thousandths of an LED. The point enters before the first LED and
    // has left when it has passed the last.
    let length = max((view.inRange(.pointSize) ?? 1) * count * full / 100, full)
    let edge = max((view.inRange(.pointSmoothness) ?? 1) * length / 100, 1)
    let head = run * (count * full + length + edge) / full - edge
    let reversed = view.isOn(.reverse) == true
    return (0..<count).map { led in
      let place = (reversed ? count - 1 - led : led) * full
      // How far inside the point the LED is, from either end.
      let inside = min(head + edge - place, place + full - (head - length))
      return .mixed(.dark, point, weight: min(max(inside * full / edge, 0), full))
    }
  }
}
