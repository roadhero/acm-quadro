import CoreGraphics
import Foundation
import QuadroAppCore
import QuadroKit

/// The chart's fixed words and the sentences it builds.
enum CurveChartCopy {
  static let leftTitle = "Controller output %"
  static let deviceCurve = "On device"
  static let afterWrite = "After write"
  static let mayStop = "may stop"
  static let willNotRun = "will not run"
  static let unit = "°C"
  static let idleHint =
    "Drag a point (⌥ for fine steps), or focus the chart and use the arrow keys."
  static let offlineHint = "Editing is paused while the device is disconnected."
  static let waiting = "waiting for the first reading"

  /// The fan-power axis is on the draft's range once that differs from the
  /// device's, and says so.
  static func rightTitle(isDraftRange: Bool) -> String {
    isDraftRange ? "Fan power % (draft)" : "Fan power %"
  }

  /// "Draft" beside the device's own line, "Curve" alone.
  static func curve(besideDeviceCurve: Bool) -> String {
    besideDeviceCurve ? "Draft" : "Curve"
  }

  /// The filled dot is a reading: the device's now, or its last one.
  static func deviceDot(isRenewed: Bool) -> String {
    isRenewed ? "Device now" : "Last known"
  }

  static func nowLabel(isRenewed: Bool) -> String {
    isRenewed ? "Now" : "Last known"
  }

  /// "will not run" only where the geometry finds the rules' `willNotRun`.
  static func stopText(doesNotRun: Bool) -> String {
    doesNotRun ? willNotRun : mayStop
  }

  /// What the fan-power axis reads at a stop, and the word above it while
  /// the stop is not a fact: together "may stop".
  static let stopTick = "stop"
  /// A power above 0 % that would be shown as 0: "under 1", as the
  /// sentences say "under 1 %".
  static let underOneTick = "1"
  static let underOneTickAbove = "under"
  static let stopTickDoubt = "may"

  static func latchNote(startup: Int, fan: Int, locale: Locale) -> String {
    let passes = Wording(locale: locale).value(startup, of: .fan(fan, .startupTemperature))
    return
      "According to the QUADRO manual, output stays 0\u{00A0}% until the sensor first passes \(passes)."
  }

  /// "Point 6 of 16 · 33.5 °C · controller 37 % → fan power 50 %".
  static func pointText(_ point: Int, fan: Int, geometry: ChartGeometry, locale: Locale) -> String {
    let curve = geometry.curve
    let wording = Wording(locale: locale)
    let count = min(curve.temperatures.count, curve.outputs.count)
    let temperature = wording.value(
      curve.temperatures[point], of: .fan(fan, .curveTemperature(point: point)))
    let controller = wording.value(
      curve.outputs[point], of: .fan(fan, .curveOutput(point: point)))
    var text = "Point \(point + 1) of \(count) · \(temperature) · controller \(controller)"
    switch geometry.fanPower(at: curve.outputs[point]) {
    case .power(let power): text += " → fan power \(Prediction.percent(power, locale))"
    case .stop: text += " → \(stopText(doesNotRun: geometry.stopLabel == .doesNotRun))"
    case .unknown: break
    }
    return text
  }

  /// The caption of a point being moved, with the neighbour that holds it.
  static func moveText(_ move: ChartMove, fan: Int, geometry: ChartGeometry, locale: Locale)
    -> String
  {
    var text = pointText(move.point, fan: fan, geometry: geometry, locale: locale)
    if let neighbour = move.stoppedAt { text += " · at point \(neighbour + 1)’s temperature" }
    return text + " · Esc undoes this move"
  }

  static func restHint(selected point: Int) -> String {
    "Point \(point + 1) selected. ← → 0.1\u{00A0}°C · ↑ ↓ 1\u{00A0}% · ⇧ ×10 · Space next point · Home/End"
      + " · Esc deselects"
  }

  /// "32.7 °C · device: controller 36.0 % → fan power 49.2 %": readings
  /// to one decimal. `controller` is `nil` for a device that reports none
  /// worth a line; `sensorIsMissing` says that the fan's source sensor is
  /// not connected; `reportedAt` puts the time of the report in front, for
  /// readings that are no longer renewed. Without a `power` no report has
  /// arrived yet.
  ///
  /// A report of another day than `today` carries its date
  /// (`SubtitleCopy.readTime`); without `today`, the time alone.
  ///
  /// Without `namesDevice` the same without "device: ", for a line too
  /// narrow for all of it: every number stays, and the label before the
  /// sentence ("Now", "Last reading") still says whose readings they are.
  static func now(
    temperature: Int?, controller: Int?, power: Int?, sensorIsMissing: Bool, reportedAt: Date?,
    today: Date? = nil, locale: Locale, timeZone: TimeZone, namesDevice: Bool = true
  ) -> String {
    guard let power else { return waiting }
    func percent(_ raw: Int) -> String {
      ShownNumber.with(shown(ReadingFormat.power(raw, locale: locale)), "%")
    }
    var parts: [String] = []
    if let reportedAt {
      parts.append(
        SubtitleCopy.readTime(reportedAt, today: today, locale: locale, timeZone: timeZone))
    }
    var device = namesDevice ? "device: " : ""
    if sensorIsMissing {
      device += "sensor not connected → "
    } else if let controller {
      device += "controller \(percent(controller)) → "
    }
    if let temperature {
      parts.append(
        ShownNumber.with(shown(ReadingFormat.temperature(temperature, locale: locale)), unit))
    }
    parts.append(device + "fan power \(percent(power))")
    return parts.joined(separator: " · ")
  }

  /// The prediction line without "(predicted)", for a line too narrow for
  /// all of it: "After write: controller 40 % → fan power 48 %". What is
  /// spoken stays the whole sentence.
  static func shortPrediction(_ sentence: String) -> String {
    sentence.replacingOccurrences(of: " (predicted)", with: "")
  }

  /// A formatted number with the minus sign of shown text, U+2212. The
  /// formats write a hyphen.
  static func shown(_ number: String) -> String {
    ShownNumber.signed(number)
  }
}
