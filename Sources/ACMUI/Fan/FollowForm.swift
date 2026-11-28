import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// Whom a fan can follow, and what is said of the fan it follows.
enum FollowOptions {
  static let groupTitle = "Follow another fan"
  static let pickerLabel = "Use settings of"
  static let pickerHint = "Fallback power below stays this fan’s own."
  static let leaderLabel = "Leader"
  static let leaderHint = "Its controller output drives this fan."

  /// Every fan of the device, in order. The fan itself and the fans that
  /// follow one are listed and cannot be chosen; their titles say why:
  /// "Fan 3 — Radiator — unavailable: follows Fan 2".
  static func options(fan: Int, in content: DraftContent) -> [DraftPicker.Option] {
    content.config.fans.indices.map { other in
      let mode = content.config.fans[other].controller.mode.normalized
      let name = name(ofFan: other, in: content)
      var isEnabled = true
      let title: String
      if other == fan {
        isEnabled = false
        title = "\(name) (this fan)"
      } else if case .follow(let leader) = mode {
        isEnabled = false
        title = "\(name) — unavailable: follows \(FieldLabels.fan(leader))"
      } else {
        title = "\(name) · \(FieldLabels.mode(mode))"
      }
      return DraftPicker.Option(
        value: .mode(.follow(fan: other)), title: title, isEnabled: isEnabled)
    }
  }

  /// "Leader, Fan 2": what the button to the leader's page is called.
  static func leaderButton(_ leader: Int) -> String {
    "\(leaderLabel), \(FieldLabels.fan(leader))"
  }

  /// The fan whose controller drives `fan`: another fan of the device that
  /// does not follow one itself. `nil` for a fan that follows none, and for
  /// one whose leader the draft blocks.
  static func leader(ofFan fan: Int, in config: QuadroConfig) -> Int? {
    guard config.fans.indices.contains(fan),
      case .follow(let leader) = config.fans[fan].controller.mode.normalized,
      leader != fan, config.fans.indices.contains(leader),
      ModeSegment(config.fans[leader].controller.mode) != .follow
    else { return nil }
    return leader
  }

  /// What stands beside the button to the leader's page: "is on a curve
  /// from Sensor 2", by the leader's own mode in the draft.
  static func summary(ofLeader leader: Int, in content: DraftContent, locale: Locale) -> String {
    guard content.config.fans.indices.contains(leader) else { return "" }
    let controller = content.config.fans[leader].controller
    let wording = Wording(locale: locale)
    var sensor: String? {
      if case .sensor = controller.source.normalized {
        FieldLabels.source(controller.source)
      } else {
        nil
      }
    }
    switch controller.mode.normalized {
    case .curve:
      return sensor.map { "is on a curve from \($0)" } ?? "is on a curve with no source sensor"
    case .targetTemperature:
      let target = wording.value(
        controller.targetTemperature, of: .fan(leader, .targetTemperature))
      return "is set to a target of \(target) "
        + (sensor.map { "on \($0)" } ?? "with no source sensor")
    case .powerPreset:
      return "runs at a preset of "
        + wording.value(controller.presetPower, of: .fan(leader, .presetPower))
    case .follow, .unknown:
      return ""
    }
  }

  /// "Fan 2 — Exhaust", or "Fan 4" for a fan without a name.
  private static func name(ofFan fan: Int, in content: DraftContent) -> String {
    guard case .text(let name) = content.value(of: .fan(fan, .name)), !name.isEmpty else {
      return FieldLabels.fan(fan)
    }
    return "\(FieldLabels.fan(fan)) — \(name)"
  }
}

/// The settings of Follow Fan mode.
struct FollowForm: View {
  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  var body: some View {
    if let content = device.draft.content {
      FormGroup(FollowOptions.groupTitle) {
        DraftPicker(
          .fan(fan, .mode), device: device, label: FollowOptions.pickerLabel,
          hint: FollowOptions.pickerHint, options: FollowOptions.options(fan: fan, in: content))
        if let leader = FollowOptions.leader(ofFan: fan, in: content.config) {
          FormRow(label: FollowOptions.leaderLabel, caption: FollowOptions.leaderHint) {
            HStack(spacing: Metrics.gap) {
              SmallButton(label: FieldLabels.fan(leader)) {
                root.window.show(.fan(leader))
              }
              .accessibilityLabel(FollowOptions.leaderButton(leader))
              Text(FollowOptions.summary(ofLeader: leader, in: content, locale: locale))
            }
          }
        }
      }
    }
  }
}
