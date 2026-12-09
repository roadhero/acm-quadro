import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// The line under each setup field of a fan while nothing is wrong with it.
///
/// A sentence here says no more of the device than is confirmed. A
/// follower's mirrored fields say where their value comes from instead
/// (`FieldPresentation`), and a field with an issue says the issue.
enum SetupHints {
  static let notUsedInPreset = "Not used in Power preset."
  static let scalingNotObservedInTarget =
    "Scaling to this range is not yet observed in Target temperature mode."
  static let holdMinimum = "Intended to keep minimum power when the controller asks for 0\u{00A0}%."
  /// That a preset never uses the fallback is not observed either.
  static let fallbackInPreset = "Not expected to be used in Power preset, which reads no sensor."
  /// The use of the fallback is not established: "expected".
  static let fallback = "Expected to be used when the source sensor is unavailable."
  /// What start boost does to a fan has not been observed.
  static let startBoost = "Intended to give brief full power when starting from a stop."
  /// Nor that the chart speed leaves the fan alone.
  static let chartSpeed =
    "Scales the vendor’s speed charts. Not expected to affect the fan."

  /// The hint of a setup field of `fan`, by the fan's mode in `content`.
  /// Empty for a field that is not one of the setup's.
  ///
  /// The scaling of the controller's output to the range is said as a fact
  /// in Curve mode, where it is confirmed, and for a fan that follows: its
  /// own range is shown only while its leader is blocked. A mode this app
  /// does not know gets no sentence on the scaling. A minimum above the
  /// maximum has no scaling to state: both fields then say the block.
  static func hint(
    for field: FanField, fan: Int, in content: DraftContent, locale: Locale
  ) -> String {
    guard content.config.fans.indices.contains(fan) else { return "" }
    let channel = content.config.fans[fan]
    let mode = ModeSegment(channel.controller.mode)
    switch field {
    case .minPower:
      switch mode {
      case .powerPreset: return notUsedInPreset
      case .targetTemperature: return scalingNotObservedInTarget
      case .curve, .follow: return "Lowest power the controller output is scaled to."
      case nil: return ""
      }
    case .maxPower:
      switch mode {
      case .powerPreset: return notUsedInPreset
      case .targetTemperature: return scalingNotObservedInTarget
      case .curve, .follow: return scaling(of: channel.setup, fan: fan, locale: locale)
      case nil: return ""
      }
    case .holdMinPower:
      return mode == .powerPreset ? notUsedInPreset : holdMinimum
    case .startBoost:
      return startBoost
    case .fallbackPower:
      return mode == .powerPreset ? fallbackInPreset : fallback
    case .chartMaxRPM:
      return chartSpeed
    default:
      return ""
    }
  }

  /// "According to the QUADRO manual, output stays 0 % until the sensor first
  /// passes 26.0 °C.": the line of the startup temperature of `fan`, which
  /// the curve card shows. Empty for a fan the device does not have.
  static func startup(fan: Int, in content: DraftContent, locale: Locale) -> String {
    guard content.config.fans.indices.contains(fan) else { return "" }
    let wording = Wording(locale: locale)
    let startup = wording.value(
      content.config.fans[fan].controller.startupTemperature, of: .fan(fan, .startupTemperature))
    return "According to the QUADRO manual, output stays \(wording.zeroPercent) until the sensor"
      + " first passes \(startup)."
  }

  /// "Controller 0–100 % is scaled to 20–100 %.", for a range that has a
  /// scaling: minimum at or below maximum. Empty for any other.
  private static func scaling(of setup: FanSetup, fan: Int, locale: Locale) -> String {
    guard setup.minPower <= setup.maxPower else { return "" }
    let wording = Wording(locale: locale)
    let range = wording.range(setup.minPower...setup.maxPower, of: .fan(fan, .minPower))
    return "Controller \(wording.percentRange) is scaled to \(range)."
  }
}

/// Range, start, failsafe and display settings of a fan.
struct SetupForm: View {
  /// The groups and their fields, in page order, the same in every mode.
  nonisolated static let groups: [(title: String, fields: [FanField])] = [
    ("Range", [.minPower, .maxPower, .holdMinPower]),
    ("Start", [.startBoost]),
    ("Failsafe", [.fallbackPower]),
    ("Display", [.chartMaxRPM]),
  ]

  private let fan: Int
  private let device: DeviceModel
  @Environment(\.locale) private var locale

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  var body: some View {
    if let content = device.draft.content {
      ForEach(Self.groups, id: \.title) { group in
        FormGroup(group.title) {
          ForEach(group.fields, id: \.self) { setting in
            row(
              .fan(fan, setting),
              hint: SetupHints.hint(for: setting, fan: fan, in: content, locale: locale))
          }
        }
      }
    }
  }

  @ViewBuilder private func row(_ field: FieldID, hint: String) -> some View {
    if case .flag = device.draft.value(of: field) {
      DraftToggle(field, device: device, label: FieldLabels.label(field), hint: hint)
    } else {
      DraftField(field, device: device, label: FieldLabels.label(field), hint: hint)
    }
  }
}
