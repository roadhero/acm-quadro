import Foundation
import QuadroKit

/// What fan power a preset should produce and what speed the bench fan
/// then turns at.
public struct ReactionTarget: Equatable, Sendable {
  public var power: Int  // ×0.01 %
  public var rpm: ClosedRange<Int>

  public init(power: Int, rpm: ClosedRange<Int>) {
    self.power = power
    self.rpm = rpm
  }
}

/// A status report with the time it was received.
public struct StatusSample: Equatable, Sendable {
  public var at: Date
  public var status: StatusReport

  public init(at: Date, status: StatusReport) {
    self.at = at
    self.status = status
  }
}

/// Whether the fan did what a written preset asked for.
public enum Reaction {
  /// The curve the bench device held already gave 47.30 % and 1544 rpm, so
  /// this point alone barely differs from a device that ignored the write.
  public static let half = ReactionTarget(power: 5000, rpm: 1450...1800)
  public static let full = ReactionTarget(power: 10000, rpm: 2200...2700)

  /// How far a reported power may be from the preset, ×0.01 %.
  private static let powerTolerance = 5
  /// How many of the newest samples must agree.
  private static let settledSamples = 5

  public enum Outcome: Equatable, Sendable {
    /// Fan power and speed are where the preset puts them.
    case reacted
    /// The controller reports the preset, the fan's power does not follow.
    case controllerOnly
    case noReaction
    /// The fan's power is the preset, its speed is out of range.
    case powerOnly
  }

  /// Judges the last five samples; fewer than five that all agree count too,
  /// none at all is no reaction.
  public static func evaluate(
    _ samples: [StatusReport], fan: Int, target: ReactionTarget
  ) -> Outcome {
    let settled = samples.suffix(settledSamples)
    guard !settled.isEmpty else { return .noReaction }

    let powerMatches = settled.allSatisfy { matches($0.fans[fan].power, target.power) }
    if powerMatches {
      let speedInRange = settled.allSatisfy { target.rpm.contains($0.fans[fan].rpm) }
      return speedInRange ? .reacted : .powerOnly
    }
    let controllerMatches = settled.allSatisfy {
      matches($0.controllers[fan].output, target.power)
    }
    return controllerMatches ? .controllerOnly : .noReaction
  }

  /// When the fan first reported `power`, looking at the samples received
  /// at or after `start`.
  public static func firstSample(
    atPower power: Int, fan: Int, in samples: [StatusSample], from start: Date
  ) -> Date? {
    samples.first { $0.at >= start && matches($0.status.fans[fan].power, power) }?.at
  }

  private static func matches(_ value: Int, _ target: Int) -> Bool {
    abs(value - target) <= powerTolerance
  }
}
