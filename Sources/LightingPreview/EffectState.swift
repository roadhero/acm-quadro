/// What one zone's effect has of its own. Each zone has its own chance,
/// from the renderer's seed and the zone's index, so that one zone's does
/// not depend on another's. What it carries from one frame to the next is
/// only what a sensor's value leaves behind: the value as the zone follows
/// it, and the highest it has lately been.
struct EffectState: Equatable, Sendable {
  private let seed: UInt64
  /// The source's value as the zone follows it, in thousandths of a
  /// hundredth of the source's unit; `nil` before the first frame and
  /// without a reading.
  private var followed: Int?
  private var followedAt = 0
  /// The highest value of late, in hundredths, and when it was reached.
  private(set) var peak: Int?
  private var peakAt = 0

  init(seed: UInt64, zone: Int) {
    var mixer = SplitMix64(seed: seed &+ UInt64(zone))
    self.seed = mixer.next()
  }

  /// The generator for the zone's `turn`-th cycle. The same turn gives the
  /// same numbers whenever it is asked, so chance depends on the time
  /// alone and not on the frames drawn before it.
  func chance(forTurn turn: Int) -> SplitMix64 {
    var mixer = SplitMix64(seed: seed ^ UInt64(truncatingIfNeeded: turn))
    return SplitMix64(seed: mixer.next())
  }

  /// The source's value as the zone follows it, in hundredths of the
  /// source's unit; `nil` without a reading.
  var level: Int? { followed.map { $0 / 1000 } }

  /// Takes the source's `reading` at `tick`. The first frame, a frame at
  /// an earlier time than the last, and one after no reading begin on the
  /// reading itself. After that the zone comes nearer to it with every
  /// tick, the more slowly the higher `rising` or `falling` is, 1 to 100:
  /// this smoothing is a guess.
  mutating func follow(reading: Int?, tick: Int, rising: Int, falling: Int) {
    defer { followedAt = tick }
    guard let reading else {
      followed = nil
      peak = nil
      return
    }
    let target = reading * 1000
    let ticks = tick - followedAt
    if var value = followed, ticks >= 0 {
      let slowness = min(max(target > value ? rising : falling, 1), 100) * PreviewTiming.smoothing
      // After twenty times its slowness it is there to within a part in a
      // hundred million; no need to count further.
      if ticks > slowness * 20 {
        value = target
      } else {
        for _ in 0..<ticks {
          let step = (target - value) / slowness
          if step == 0 {
            value = target
            break
          }
          value += step
        }
      }
      followed = value
    } else {
      followed = target
      peak = nil
    }
    let now = (followed ?? target) / 1000
    if peak.map({ now >= $0 || tick - peakAt > PreviewTiming.peakHold || tick < peakAt }) ?? true {
      peak = now
      peakAt = tick
    }
  }
}
