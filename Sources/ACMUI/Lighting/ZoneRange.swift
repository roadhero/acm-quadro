import QuadroKit

/// The LEDs of a zone as they are shown: counted from 1, first and last
/// both part of it. Never empty.
struct ZoneRange: Equatable, Sendable {
  /// The last LED a zone can reach.
  static let limit = Lighting.ledLimit

  var first: Int
  var last: Int

  init(first: Int, last: Int) {
    self.first = first
    self.last = max(last, first)
  }

  /// The range a record stores; `nil` for a record without an LED.
  init?(of record: LEDRecord) {
    guard record.ledCount > 0 else { return nil }
    self.init(first: record.firstLED + 1, last: record.firstLED + record.ledCount)
  }

  var count: Int { last - first + 1 }

  /// The range within LED 1 and the last LED a zone can reach. A record
  /// can hold one that is not.
  var clamped: ZoneRange {
    let first = min(max(first, 1), Self.limit)
    return ZoneRange(first: first, last: min(max(last, first), Self.limit))
  }

  /// What a record stores for this range: its first LED counted from 0,
  /// and how many.
  var stored: (firstLED: Int, ledCount: Int) { (first - 1, count) }
}

/// What a drag or an arrow key moves: the whole zone, or one of its ends.
enum RangeGrip: Equatable, Sendable, CaseIterable {
  case zone, first, last

  /// The next one, as Space goes through them.
  var next: RangeGrip {
    switch self {
    case .zone: .first
    case .first: .last
    case .last: .zone
    }
  }
}

/// A range while it is dragged, and the line it snapped to.
struct RangeDrag: Equatable, Sendable {
  var range: ZoneRange
  /// The LED whose leading edge the range snapped to; one past the last
  /// LED for a trailing edge. `nil` when it only kept to whole LEDs.
  var snappedEdge: Int?
}

/// How a range moves, by the keyboard and under the pointer. A zone keeps
/// its length when it is moved whole and stops at LED 1 and at the last
/// LED; an end keeps at least one LED and cannot pass the other end.
enum RangeEdit {
  /// A press becomes a drag once the pointer has moved this far.
  static let dragStartsAfter = 3.0
  /// How near an edge has to come to another to snap to it.
  static let snapsWithin = 4.0

  static func isDrag(_ points: Double) -> Bool {
    abs(points) >= dragStartsAfter
  }

  /// `range` with `grip` moved by `leds`, as far as it can go. A range
  /// that was outside LED 1 to the last LED is inside them afterwards,
  /// whatever `leds` is.
  static func moved(_ range: ZoneRange, _ grip: RangeGrip, by leds: Int) -> ZoneRange {
    let range = range.clamped
    // No step is longer than the strip, so no sum below can overflow.
    let leds = min(max(leds, -ZoneRange.limit), ZoneRange.limit)
    switch grip {
    case .zone:
      let step = min(max(leds, 1 - range.first), ZoneRange.limit - range.last)
      return ZoneRange(first: range.first + step, last: range.last + step)
    case .first:
      return ZoneRange(first: min(max(range.first + leds, 1), range.last), last: range.last)
    case .last:
      return ZoneRange(
        first: range.first, last: min(max(range.last + leds, range.first), ZoneRange.limit))
    }
  }

  /// `range` with `grip` at the lowest LED it can reach.
  static func atStart(_ range: ZoneRange, _ grip: RangeGrip) -> ZoneRange {
    moved(range, grip, by: -ZoneRange.limit)
  }

  /// `range` with `grip` at the highest LED it can reach.
  static func atEnd(_ range: ZoneRange, _ grip: RangeGrip) -> ZoneRange {
    moved(range, grip, by: ZoneRange.limit)
  }

  /// `start` with `grip` dragged by `points` along `axis`. The result
  /// keeps to whole LEDs. With `snaps`, an edge that comes within
  /// `snapsWithin` of an end of one of `others`, of LED 1 or of the end of
  /// the strip takes that place, so that two zones meet with no gap and no
  /// overlap. The limits of `moved` hold here too. Points that are no
  /// number or no distance move nothing.
  static func dragged(
    _ start: ZoneRange, _ grip: RangeGrip, by points: Double, on axis: LEDAxis,
    others: [ZoneRange], snaps: Bool
  ) -> RangeDrag {
    guard axis.pitch > 0, points.isFinite else { return RangeDrag(range: start) }
    let start = start.clamped
    // Edges are named by the LED they lead: one past the last LED for a
    // trailing edge.
    let targets = snaps ? Set([1, axis.count + 1] + others.flatMap { [$0.first, $0.last + 1] }) : []
    func snap(_ edge: Int) -> (edge: Int, distance: Double)? {
      let at = axis.leadingEdge(of: edge) + points
      return
        targets
        .map { (edge: $0, distance: abs(axis.leadingEdge(of: $0) - at)) }
        .filter { $0.distance <= snapsWithin }
        .min { ($0.distance, $0.edge) < ($1.distance, $1.edge) }
    }
    // Never farther than the strip is long, whatever the pointer says.
    let limit = Double(ZoneRange.limit)
    let whole = Int(min(max((points / axis.pitch).rounded(), -limit), limit))

    switch grip {
    case .first:
      let snapped = snap(start.first)
      let range = moved(start, .first, by: (snapped?.edge ?? start.first + whole) - start.first)
      return RangeDrag(range: range, snappedEdge: range.first == snapped?.edge ? snapped?.edge : nil)
    case .last:
      let snapped = snap(start.last + 1)
      let range = moved(
        start, .last, by: (snapped?.edge ?? start.last + 1 + whole) - (start.last + 1))
      return RangeDrag(
        range: range, snappedEdge: range.last + 1 == snapped?.edge ? snapped?.edge : nil)
    case .zone:
      let leading = snap(start.first)
      let trailing = snap(start.last + 1)
      let step: Int
      let edge: Int?
      switch (leading, trailing) {
      case (let leading?, let trailing?) where trailing.distance < leading.distance:
        (step, edge) = (trailing.edge - (start.last + 1), trailing.edge)
      case (let leading?, _):
        (step, edge) = (leading.edge - start.first, leading.edge)
      case (nil, let trailing?):
        (step, edge) = (trailing.edge - (start.last + 1), trailing.edge)
      case (nil, nil):
        (step, edge) = (whole, nil)
      }
      let range = moved(start, .zone, by: step)
      let kept = range.first - start.first == step
      return RangeDrag(range: range, snappedEdge: kept ? edge : nil)
    }
  }
}

/// Which part of a zone shows and which an upper zone covers.
enum ZoneCover {
  struct Part: Equatable, Sendable {
    /// Counted from 1.
    var leds: ClosedRange<Int>
    var isCovered: Bool
  }

  /// The parts of zone `zone` from its first LED to its last. `ranges`
  /// holds every zone in order, `nil` for one that is not used; a zone is
  /// covered where one before it in that order has LEDs.
  static func parts(of zone: Int, in ranges: [ZoneRange?]) -> [Part] {
    guard ranges.indices.contains(zone), let range = ranges[zone] else { return [] }
    let upper = ranges[..<zone].compactMap { $0 }
    var parts: [Part] = []
    for led in range.first...range.last {
      let covered = upper.contains { $0.first <= led && led <= $0.last }
      if let last = parts.last, last.isCovered == covered {
        parts[parts.count - 1].leds = last.leds.lowerBound...led
      } else {
        parts.append(Part(leds: led...led, isCovered: covered))
      }
    }
    return parts
  }
}
