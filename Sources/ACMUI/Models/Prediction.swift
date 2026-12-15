import CoreGraphics
import Foundation
import QuadroAppCore
import QuadroKit

/// The fan power a draft would give at the device's current readings.
///
/// Covered: a curve, a power preset, and a fan that follows one of the two.
/// Target temperature mode is not predicted: the device's controller cannot
/// be computed from the draft. Numbers are raw device integers (×0.01 %,
/// ×0.01 °C); sentences show them whole, as settings are shown.
public enum Prediction {
  public enum Output: Equatable, Sendable {
    /// Fan power above 0 %. `controller` is the curve's output; `nil` for a
    /// power preset, which is applied as it is.
    case power(controller: Int?, power: Int)
    /// The prediction is 0 %. That the fan then stops is not observed for a
    /// curve, so it reads "may stop", never "0 %".
    case mayStop
    /// The fan's maximum power is 0 %: what the rules report as "will not
    /// run". The scaling it follows from is confirmed in curve mode.
    case willNotRun
    /// The source sensor is not connected. That the device then uses the
    /// fallback is not established, so it reads "expected".
    case fallback(power: Int)
    /// A curve with no source sensor chosen.
    case noSource
    /// The fan, or the fan whose controller drives it, has a block.
    case blocked
    /// Target temperature mode, or no status report to predict from:
    /// nothing is said.
    case notPredicted
  }

  /// The fan power `setup` gives at a controller output, by the mapping
  /// confirmed in curve mode: `ChartGeometry.fanPower(at:)`, so the chart's
  /// axis and the prediction cannot differ. 0 where that reads "stop", and
  /// for a range it has no mapping for: minimum above maximum, or either
  /// outside 0–100 %. Such a range is a block, and `output` does not
  /// predict a fan with one.
  public static func fanPower(controller: Int, setup: FanSetup) -> Int {
    let geometry = ChartGeometry(
      curve: Curve(temperatures: [], outputs: []), startup: 0, setup: setup, size: .zero)
    switch geometry.fanPower(at: controller) {
    case .power(let power): return power
    case .stop, .unknown: return 0
    }
  }

  /// What `sensor` would report with the draft's offset: the live value
  /// plus the change of the offset. `nil` for a sensor that is not
  /// connected. That the reported value includes the offset is not observed
  /// at an offset other than 0, so whatever shows this carries the unproven
  /// marker.
  public static func sensor(
    _ sensor: Int, live: StatusReport, deviceOffsets: [Int], draftOffsets: [Int]
  ) -> Int? {
    let temperatures = live.temperatures
    guard temperatures.indices.contains(sensor), let reported = temperatures[sensor] else {
      return nil
    }
    guard deviceOffsets.indices.contains(sensor), draftOffsets.indices.contains(sensor) else {
      return reported
    }
    return reported + draftOffsets[sensor] - deviceOffsets[sensor]
  }

  /// What `fan` would get after `draft` is written, at the readings of
  /// `live`. `device` is what the device holds: its sensor offsets are in
  /// the temperatures `live` reports. `issues` are the issues of `draft`
  /// where they are already known, as a device's draft knows its own; the
  /// rules are asked only without them.
  public static func output(
    fan: Int, in draft: DraftContent, device: DraftContent, live: StatusReport?,
    issues: [DraftIssue]? = nil
  ) -> Output {
    let fans = draft.config.fans
    guard fans.indices.contains(fan) else { return .notPredicted }
    // A follower runs on its leader's controller with its own setup.
    var driver = fan
    if case .follow(let leader) = fans[fan].controller.mode.normalized {
      // Following itself, or a fan the device does not have, is a block.
      guard leader != fan, fans.indices.contains(leader) else { return .blocked }
      driver = leader
    }
    let controller = fans[driver].controller
    let setup = fans[fan].setup
    var isBlocked: Bool {
      hasBlock(fan: fan, driver: driver, in: draft, device: device, live: live, issues: issues)
    }

    switch controller.mode.normalized {
    case .targetTemperature, .unknown:
      return .notPredicted

    case .follow:
      // The leader follows another fan in turn, which is a block.
      return .blocked

    case .powerPreset:
      guard !isBlocked else { return .blocked }
      return controller.presetPower <= 0
        ? .mayStop : .power(controller: nil, power: controller.presetPower)

    case .curve:
      guard case .sensor(let source) = controller.source.normalized else { return .noSource }
      guard !isBlocked else { return .blocked }
      guard let live else { return .notPredicted }
      guard
        let temperature = sensor(
          source, live: live, deviceOffsets: device.config.sensorOffsets,
          draftOffsets: draft.config.sensorOffsets)
      else { return .fallback(power: setup.fallbackPower) }
      let output = CurveMath.output(of: controller.curve, at: temperature)
      let power = fanPower(controller: output, setup: setup)
      if power <= 0 { return setup.maxPower == 0 ? .willNotRun : .mayStop }
      return .power(controller: output, power: power)
    }
  }

  // MARK: - Sentences

  /// The line beside "Now" under the chart: "After write (predicted):
  /// controller 40 % → fan power 48 %". `nil` when nothing is to be said:
  /// target temperature mode, or no status report.
  public static func afterWrite(_ output: Output, locale: Locale) -> String? {
    switch output {
    case .power(let controller?, let power):
      "After write (predicted): controller \(percent(controller, locale))"
        + " → fan power \(percent(power, locale))"
    case .power(nil, let power):
      "After write (predicted): fan power \(percent(power, locale))"
    case .mayStop:
      "After write (predicted): may stop"
    case .willNotRun:
      "After write (predicted): will not run"
    case .fallback(let power):
      "After write (predicted): sensor not connected → expected: \(fallback(power, locale))"
    case .noSource:
      "After write: no source sensor chosen"
    case .blocked:
      "After write: — (fix the blocked values first)"
    case .notPredicted:
      nil
    }
  }

  /// The effect beside a fan's group in a review: "Predicted now: fan power
  /// 49 % → 48 %". Both sides are predictions, of what the device holds and
  /// of `target`, so a difference is the change's own.
  ///
  /// "stays 63 %" is said only of the very same value. Two values that are
  /// shown alike are both given with every digit: "47.32 % → 47.29 %". A fan
  /// with no source chosen gets a notice instead of a prediction. `nil`
  /// when `target` has no prediction for the fan.
  public static func effect(
    fan: Int, in target: DraftContent, device: DraftContent, live: StatusReport?, locale: Locale
  ) -> String? {
    let after = output(fan: fan, in: target, device: device, live: live)
    let before = output(fan: fan, in: device, device: device, live: live)
    if after == .noSource { return "No source sensor is chosen." }
    guard let afterText = side(after, locale) else { return nil }
    guard let beforeText = side(before, locale) else { return "Predicted now: \(afterText)" }

    if case .power(_, let from) = before, case .power(_, let to) = after {
      if from == to { return "Predicted now: fan power stays \(percent(to, locale))" }
      let shownAlike = percent(from, locale) == percent(to, locale)
      let text = shownAlike ? exactPercent : percent
      // "fan power 49 % → 48 %": the words once.
      return "Predicted now: fan power \(text(from, locale)) → \(text(to, locale))"
    }
    if beforeText == afterText { return "Predicted now: \(afterText)" }
    return "Predicted now: \(beforeText) → \(afterText)"
  }

  /// A whole percentage: "48 %". A value above 0 % that would be shown as
  /// "0 %" is "under 1 %": a power printed as 0 % would read as a stop.
  static func percent(_ raw: Int, _ locale: Locale) -> String {
    let text = Wording(locale: locale).value(raw, of: percentField)
    return raw > 0 && text == Wording(locale: locale).value(0, of: percentField)
      ? "under 1\u{00A0}%" : text
  }

  /// A percentage with every digit the device stores: "47.32 %".
  static func exactPercent(_ raw: Int, _ locale: Locale) -> String {
    ChangeRows.exact(raw, of: percentField, locale: locale)
  }

  // MARK: - Private

  /// Any field shown as a whole percentage.
  private static let percentField = FieldID.fan(0, .minPower)

  /// "fallback 35 %"; a fallback shown as 0 % also "may stop".
  private static func fallback(_ power: Int, _ locale: Locale) -> String {
    let stops =
      Wording(locale: locale).value(power, of: percentField)
      == Wording(locale: locale).value(0, of: percentField)
    return "fallback \(percent(power, locale))" + (stops ? ", may stop" : "")
  }

  /// One side of an effect; `nil` for a side with nothing to compare.
  private static func side(_ output: Output, _ locale: Locale) -> String? {
    switch output {
    case .power(_, let power): "fan power \(percent(power, locale))"
    case .mayStop: "may stop"
    case .willNotRun: "will not run"
    case .fallback(let power): "expected \(fallback(power, locale))"
    case .noSource, .blocked, .notPredicted: nil
    }
  }

  /// Whether `fan`, or the fan whose controller drives it, has a block.
  private static func hasBlock(
    fan: Int, driver: Int, in draft: DraftContent, device: DraftContent, live: StatusReport?,
    issues: [DraftIssue]?
  ) -> Bool {
    // No block depends on the status, so the draft's own issues, judged
    // with its last report, give the same blocks.
    (issues ?? DraftIssues.check(draft, status: live, device: device)).contains { issue in
      issue.severity == .block && (issue.fan == fan || issue.fan == driver)
    }
  }
}
