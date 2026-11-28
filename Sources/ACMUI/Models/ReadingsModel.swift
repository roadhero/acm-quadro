import Foundation
import QuadroAppCore
import QuadroKit

/// The readings strip of a fan page: what the device reports, to one
/// decimal, and nothing computed from the draft.
public struct ReadingsModel: Equatable, Sendable {
  public struct Cell: Equatable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
      case fanPower, speed, voltage, current, powerDraw, controller, sensor
    }

    public var id: Kind
    public var label: String
    /// The reading, or "—" where the device reports none.
    public var value: String
    /// `nil` beside "—".
    public var unit: String?
    /// One of the two readings drawn large: fan power and speed.
    public var isKey: Bool
    /// "Fan power, 47.3 percent".
    public var spoken: String

    public init(
      id: Kind, label: String, value: String, unit: String?, isKey: Bool, spoken: String
    ) {
      self.id = id
      self.label = label
      self.value = value
      self.unit = unit
      self.isKey = isKey
      self.spoken = spoken
    }
  }

  /// What stands for a reading the device does not report.
  public static let noValue = "—"

  /// "Device reports now", "Last report 14:04:16" or "Waiting for the first
  /// report".
  public var head: String
  public var cells: [Cell]
  /// The readings are not being renewed: offline, or the status stream ended.
  public var isDimmed: Bool
  public var spokenGroupLabel: String

  public init(head: String, cells: [Cell], isDimmed: Bool, spokenGroupLabel: String) {
    self.head = head
    self.cells = cells
    self.isDimmed = isDimmed
    self.spokenGroupLabel = spokenGroupLabel
  }

  /// The strip of `fan`. `device` is what the device holds, never the
  /// draft: its mode decides which sensor the controller reads. In Power
  /// preset the controller cell shows what the device reports there, not a
  /// dash.
  ///
  /// Offline, or attached with a status stream that ended, the head
  /// carries `lastReportAt`: when the readings on show arrived.
  /// `settingsReadAt` is never used here.
  public static func make(
    fan: Int, device: DraftContent, live: StatusReport?, facts: DeviceFacts, locale: Locale,
    timeZone: TimeZone
  ) -> ReadingsModel {
    let isRenewed = facts.isAttached && !facts.liveIsStale
    let head: String
    let spokenGroupLabel: String
    if !isRenewed {
      // What is on show arrived with the last status report, which is not
      // when the settings were last read.
      let reportAt = facts.lastReportAt.map {
        SubtitleCopy.readTime($0, today: facts.today, locale: locale, timeZone: timeZone)
      }
      head = ["Last reading", reportAt].compactMap(\.self).joined(separator: " ")
      spokenGroupLabel =
        ["The device’s last readings", reportAt].compactMap(\.self).joined(separator: ", ")
    } else if live == nil {
      head = "Waiting for the first reading"
      spokenGroupLabel = "Waiting for the first reading from the device"
    } else {
      head = "Device now"
      spokenGroupLabel = "Readings from the device now"
    }
    return ReadingsModel(
      head: head, cells: cells(fan: fan, device: device, live: live, locale: locale),
      isDimmed: !isRenewed, spokenGroupLabel: spokenGroupLabel)
  }

  // MARK: - Private

  private static func cells(
    fan: Int, device: DraftContent, live: StatusReport?, locale: Locale
  ) -> [Cell] {
    let reading = live.flatMap { $0.fans.indices.contains(fan) ? $0.fans[fan] : nil }
    let controller = live.flatMap {
      $0.controllers.indices.contains(fan) ? $0.controllers[fan].output : nil
    }
    let sensor = sensor(ofFan: fan, in: device)
    let temperature = live.flatMap { live in
      sensor.source.flatMap { live.temperatures.indices.contains($0) ? live.temperatures[$0] : nil }
    }

    func cell(
      _ id: Cell.Kind, _ label: String, _ text: String?, _ unit: String, spokenUnit: String,
      isKey: Bool = false
    ) -> Cell {
      guard let text else {
        return Cell(
          id: id, label: label, value: noValue, unit: nil, isKey: isKey,
          spoken: "\(label), no value")
      }
      let spokenValue = text.hasPrefix("-") ? "minus " + text.dropFirst() : text
      return Cell(
        id: id, label: label, value: shown(text), unit: unit, isKey: isKey,
        spoken: "\(label), \(spokenValue) \(spokenUnit)")
    }
    return [
      cell(
        .fanPower, "Fan power", reading.map { ReadingFormat.power($0.power, locale: locale) },
        "%", spokenUnit: "percent", isKey: true),
      cell(
        .speed, "Speed", reading.map { String($0.rpm) }, "rpm", spokenUnit: "r p m", isKey: true),
      cell(
        .voltage, "Voltage", reading.map { ReadingFormat.voltage($0.voltage, locale: locale) },
        "V", spokenUnit: "volts"),
      cell(
        .current, "Current", reading.map { ReadingFormat.current($0.current, locale: locale) },
        "A", spokenUnit: "amperes"),
      cell(
        .powerDraw, "Power draw", reading.map { ReadingFormat.watts($0.watts, locale: locale) },
        "W", spokenUnit: "watts"),
      cell(
        .controller, "Controller", controller.map { ReadingFormat.power($0, locale: locale) },
        "%", spokenUnit: "percent"),
      cell(
        .sensor, sensor.label,
        temperature.map { ReadingFormat.temperature($0, locale: locale) }, "°C",
        spokenUnit: "degrees Celsius"),
    ]
  }

  /// The sensor the controller that drives `fan` reads, and the cell's
  /// label: "Fan 2 sensor" for a fan that follows Fan 2. No source for a
  /// power preset, which reads none.
  private static func sensor(
    ofFan fan: Int, in device: DraftContent
  ) -> (label: String, source: Int?) {
    let fans = device.config.fans
    guard fans.indices.contains(fan) else { return ("Sensor", nil) }
    var label = "Sensor"
    var controller = fans[fan].controller
    if case .follow(let leader) = controller.mode.normalized {
      guard leader != fan, fans.indices.contains(leader) else { return (label, nil) }
      label = "\(FieldLabels.fan(leader)) sensor"
      controller = fans[leader].controller
    }
    switch controller.mode.normalized {
    case .curve, .targetTemperature:
      guard case .sensor(let source) = controller.source.normalized else { return (label, nil) }
      return (label, source)
    case .powerPreset, .follow, .unknown:
      return (label, nil)
    }
  }

  /// The formats write a hyphen; shown text has the one minus sign, U+2212.
  private static func shown(_ number: String) -> String {
    ShownNumber.signed(number)
  }
}
