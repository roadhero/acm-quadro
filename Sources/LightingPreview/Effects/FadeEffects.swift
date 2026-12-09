import QuadroKit

/// The effects that change a zone's colour in time: Breathing, Blinking,
/// Colour change, Colour sequence and Sequence. How each moves is this
/// app's picture of it, and every time is a guess.
enum FadeEffects {
  // MARK: Breathing

  /// The ticks of one breath: the rise and fall, then the two pauses, each
  /// a percentage of the rise and fall.
  static func breathingParts(_ view: EffectView) -> (swing: Int, bright: Int, dim: Int) {
    let swing = PreviewTiming.breathing.period(atSpeed: view.inRange(.speed) ?? 1)
    return (
      swing, swing * (view.inRange(.pauseAtBrightest) ?? 1) / 100,
      swing * (view.inRange(.pauseAtDimmest) ?? 1) / 100
    )
  }

  /// Breathing: the colour rises from its dimmest to full, rests, falls and
  /// rests again. "Intensity" is how deep it falls: at 100 to dark.
  static func breathing(_ view: EffectView, count: Int, tick: Int) -> [Cell] {
    let parts = breathingParts(view)
    let rise = parts.swing / 2
    let place = tick % max(parts.swing + parts.bright + parts.dim, 1)
    let height: Int
    if place < rise {
      height = place * full / max(rise, 1)
    } else if place < rise + parts.bright {
      height = full
    } else if place < parts.swing + parts.bright {
      height = full - (place - rise - parts.bright) * full / max(parts.swing - rise, 1)
    } else {
      height = 0
    }
    let depth = (view.inRange(.intensity) ?? 100) * full / 100
    let cell = Cell.mixed(
      .dark, view.colour(.colour).map(Cell.init) ?? .unknown,
      weight: full - depth + depth * height / full)
    return Array(repeating: cell, count: count)
  }

  // MARK: Blinking

  /// Blinking: each colour of the list shows for the first half of a
  /// blink, and the background for the second. "Fade in" and "Fade out"
  /// soften the colour's coming and going.
  static func blinking(_ view: EffectView, count: Int, tick: Int, state: EffectState) -> [Cell] {
    let beat = Beat(
      tick: tick, period: PreviewTiming.blinking.period(atSpeed: view.inRange(.speed) ?? 1))
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let ramp = full / 6
    var weight = beat.progress < full / 2 ? full : 0
    if view.isOn(.fadeIn) == true, beat.progress < ramp {
      weight = beat.progress * full / ramp
    }
    if view.isOn(.fadeOut) == true, (full / 2 - ramp..<full / 2).contains(beat.progress) {
      weight = (full / 2 - beat.progress) * full / ramp
    }
    let list = view.list
    let first = view.listIndex(turn: beat.turn, length: list.count, state: state)
    let slides = view.isOn(.slideColours) == true
    return (0..<count).map { led in
      .mixed(
        background, slid(list, first: first, slides: slides, led: led, count: count),
        weight: weight)
    }
  }

  // MARK: Colour change

  /// Colour change: the zone shows one colour of the list after another.
  /// With "Fade" the last third of a colour's time runs into the next.
  static func colourChange(_ view: EffectView, count: Int, tick: Int, state: EffectState) -> [Cell]
  {
    let beat = Beat(
      tick: tick, period: PreviewTiming.colourChange.period(atSpeed: view.inRange(.speed) ?? 1))
    let start = full * 2 / 3
    let weight =
      view.isOn(.fade) == true && beat.progress > start
      ? (beat.progress - start) * full / (full - start) : 0
    let list = view.list
    let first = view.listIndex(turn: beat.turn, length: list.count, state: state)
    let next = view.listIndex(turn: beat.turn + 1, length: list.count, state: state)
    let slides = view.isOn(.slideColours) == true
    return (0..<count).map { led in
      .mixed(
        slid(list, first: first, slides: slides, led: led, count: count),
        slid(list, first: next, slides: slides, led: led, count: count), weight: weight)
    }
  }

  /// The colour LED `led` shows in a cycle whose colour is the `first`-th
  /// of `list`. With "Slide colours" the zone is in as many bands as the
  /// list is long, each with the next colour, and the bands move on by one
  /// each cycle.
  private static func slid(
    _ list: [Cell], first: Int, slides: Bool, led: Int, count: Int
  ) -> Cell {
    let band = slides ? led * list.count / max(count, 1) : 0
    return list[(first + band) % list.count]
  }

  // MARK: Colour sequence

  /// The ticks of a colour's coming in and of its rest after it.
  static func colourSequenceParts(_ view: EffectView) -> (sweep: Int, rest: Int) {
    (
      PreviewTiming.colourSequence.period(atSpeed: view.inRange(.speed) ?? 1),
      PreviewTiming.colourSequenceRest.period(atSpeed: view.inRange(.colourChangeSpeed) ?? 1)
    )
  }

  /// Colour sequence: the next colour of the list comes in over the one
  /// before it, from the zone's first LED to its last, then rests.
  /// "Smoothness" is how soft its front is; "Colour change speed" how
  /// short the rest.
  static func colourSequence(_ view: EffectView, count: Int, tick: Int, state: EffectState)
    -> [Cell]
  {
    let parts = colourSequenceParts(view)
    let whole = parts.sweep + parts.rest
    let turn = tick / whole
    let progress = min((tick % whole) * full / parts.sweep, full)
    let list = view.list
    let before = list[view.listIndex(turn: turn, length: list.count, state: state)]
    let coming = list[view.listIndex(turn: turn + 1, length: list.count, state: state)]
    return (0..<count).map { led in
      .mixed(
        before, coming,
        weight: Sweep.cover(
          led: led, count: count, progress: progress,
          smoothness: view.inRange(.smoothness) ?? 0, reversed: view.isOn(.reverse) == true))
    }
  }

  // MARK: Sequence

  /// The ticks of the wait on the background, of a colour's sliding in and
  /// of its stay.
  static func sequenceParts(_ view: EffectView) -> (before: Int, slide: Int, after: Int) {
    let slide = PreviewTiming.sequence.period(atSpeed: view.inRange(.speed) ?? 1)
    return (
      slide * (view.inRange(.pauseBefore) ?? 1) / 100, slide,
      slide * (view.inRange(.pauseAfter) ?? 1) / 100
    )
  }

  /// Sequence: the zone waits on its background, a colour of the list
  /// slides in from the first LED to the last and stays, and the next
  /// cycle begins on the background again. With "Fade" the colour goes
  /// back to the background over its stay and does not cut.
  static func sequence(_ view: EffectView, count: Int, tick: Int, state: EffectState) -> [Cell] {
    let parts = sequenceParts(view)
    let whole = parts.before + parts.slide + parts.after
    let turn = tick / whole
    let place = tick % whole
    let background = view.colour(.background).map(Cell.init) ?? .unknown
    let list = view.list
    let colour = list[view.listIndex(turn: turn, length: list.count, state: state)]
    let progress = min(max(place - parts.before, 0) * full / parts.slide, full)
    let staying = place - parts.before - parts.slide
    let left =
      view.isOn(.fade) == true && staying > 0 ? full - staying * full / max(parts.after, 1) : full
    return (0..<count).map { led in
      let cover = Sweep.cover(
        led: led, count: count, progress: progress, smoothness: view.inRange(.smoothness) ?? 0,
        reversed: view.isOn(.reverse) == true)
      return .mixed(background, colour, weight: cover * left / full)
    }
  }
}
