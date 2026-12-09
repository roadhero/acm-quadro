import QuadroAppCore
import QuadroKit
import SwiftUI

/// One of the four segments of the mode picker, in picker order.
enum ModeSegment: Int, CaseIterable, Sendable {
  case powerPreset, targetTemperature, curve, follow

  /// The segment of `mode`; `nil` for a mode this app does not know, which
  /// has none.
  init?(_ mode: FanMode) {
    switch mode.normalized {
    case .powerPreset: self = .powerPreset
    case .targetTemperature: self = .targetTemperature
    case .curve: self = .curve
    case .follow: self = .follow
    case .unknown: return nil
    }
  }

  var title: String { FieldLabels.modeSegments[rawValue] }

  /// What the mode does, under the picker.
  var caption: String {
    switch self {
    case .powerPreset: "Runs at one fixed power. Minimum and maximum power are not applied."
    case .targetTemperature:
      "A PID controller adjusts the fan to keep the source sensor at the target temperature."
    case .curve:
      "Controller output follows a 16-point temperature curve, interpolated in straight lines."
    case .follow:
      "This fan uses the control of another fan. Its fallback power stays its own."
        + " Entering it replaces this fan’s range and start settings with the leader’s."
    }
  }
}

/// What choosing a segment of the mode picker does to the draft.
enum ModeChange {
  /// The fan that `fan` follows when it enters Follow Fan: the first that is
  /// not `fan` and not itself a follower. When every other fan follows one,
  /// the first other fan: the draft then says why that cannot be written,
  /// and the fan never follows itself. `nil` only for a device of one fan.
  static func leader(forFan fan: Int, in config: QuadroConfig) -> Int? {
    let others = config.fans.indices.filter { $0 != fan }
    let free = others.first { ModeSegment(config.fans[$0].controller.mode) != .follow }
    return free ?? others.first
  }

  /// Whether another fan can lead `fan`: one that follows none itself.
  static func hasFreeLeader(forFan fan: Int, in config: QuadroConfig) -> Bool {
    config.fans.indices.contains { other in
      other != fan && ModeSegment(config.fans[other].controller.mode) != .follow
    }
  }

  /// The mode `fan` holds once `segment` is chosen. A fan that follows one
  /// already keeps its leader; `nil` when the segment is the fan's own, or
  /// the device has no such fan.
  static func mode(for segment: ModeSegment, fan: Int, in config: QuadroConfig) -> FanMode? {
    guard config.fans.indices.contains(fan),
      ModeSegment(config.fans[fan].controller.mode) != segment
    else { return nil }
    switch segment {
    case .powerPreset: return .powerPreset
    case .targetTemperature: return .targetTemperature
    case .curve: return .curve
    case .follow: return leader(forFan: fan, in: config).map { .follow(fan: $0) }
    }
  }

  /// Chooses `segment` for `fan`, as one edit of the draft: the mode, with
  /// the leader it brings and the settings a follower takes from it. `nil`,
  /// and nothing happens, when the segment is the fan's own.
  @MainActor static func choose(
    _ segment: ModeSegment, fan: Int, in draft: Draft, window: WindowState
  ) -> FieldCommit.Outcome? {
    guard let config = draft.content?.config,
      let mode = mode(for: segment, fan: fan, in: config)
    else { return nil }
    return FieldCommit.choose(.mode(mode), for: .fan(fan, .mode), in: draft, window: window)
  }
}

/// How the mode picker of one fan is shown and spoken.
struct ModePickerModel: Equatable {
  /// `nil` for a mode this app does not know: no segment is selected.
  var selected: ModeSegment?
  var caption: String
  var tone: Tone
  /// The kind of mode differs from the device's. Another leader alone is
  /// marked at the leader's picker.
  var isChanged: Bool
  var isEditable: Bool
  var showsUnproven: Bool
  var spokenLabel: String
  var spokenValue: String
  var spokenHint: String

  static let noFanToFollow = "No fan is available to follow: every other fan follows another."

  /// `shown` is the presentation of the fan's mode field, made with
  /// `description` as its hint.
  ///
  /// In Follow Fan the mode field is also the leader's picker, right under
  /// this one, and an issue of the field is said there: this picker keeps
  /// the description of the mode.
  static func make(
    _ shown: FieldPresentation, mode: FanMode?, deviceMode: FanMode?, description: String
  ) -> ModePickerModel {
    let selected = mode.flatMap(ModeSegment.init)
    let saysIssueBelow = selected == .follow
    return ModePickerModel(
      selected: selected,
      caption: saysIssueBelow ? description : shown.caption,
      tone: saysIssueBelow ? .neutral : shown.tone,
      isChanged: shown.isChanged
        && (selected == nil || deviceMode.flatMap(ModeSegment.init) != selected),
      isEditable: shown.isEditable,
      showsUnproven: shown.showsUnproven,
      spokenLabel: shown.spokenLabel,
      spokenValue: shown.spokenValue,
      spokenHint: saysIssueBelow ? description : shown.spokenHint)
  }

  /// What stands under the picker while nothing is wrong with the mode:
  /// what the mode of `fan` does. In Follow Fan with every other fan a
  /// follower, that there is none to follow. Empty for a mode this app
  /// does not know.
  static func description(ofFan fan: Int, in config: QuadroConfig?) -> String {
    guard let config, config.fans.indices.contains(fan),
      let segment = ModeSegment(config.fans[fan].controller.mode)
    else { return "" }
    if segment == .follow, !ModeChange.hasFreeLeader(forFan: fan, in: config) {
      return noFanToFollow
    }
    return segment.caption
  }
}

/// The four modes of a fan.
struct ModePicker: View {
  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.isEnabled) private var isEnabled
  /// The width the segmented control draws at; 0 until it is known.
  @State private var pickerWidth: CGFloat = 0
  @FocusState private var isFocused: Bool

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  private var field: FieldID { .fan(fan, .mode) }

  private var mode: FanMode? {
    if case .mode(let mode) = device.draft.value(of: field) { mode } else { nil }
  }

  private var deviceMode: FanMode? {
    if case .mode(let mode) = device.draft.device?.value(of: field) { mode } else { nil }
  }

  var body: some View {
    let description = ModePickerModel.description(
      ofFan: fan, in: device.draft.content?.config)
    let shown = ModePickerModel.make(
      FieldPresentation.make(
        field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
        suppressMarkers: FieldPresentation.suppressesMarkers(
          for: field, proven: root.model.proven),
        hint: description, locale: locale),
      mode: mode, deviceMode: deviceMode, description: description)
    HStack(alignment: .top, spacing: Metrics.gap) {
      ChangedDot(isChanged: shown.isChanged)
        .frame(height: FormRowMetrics.line)
      FieldLabel(label: shown.spokenLabel, unproven: shown.showsUnproven ? field : nil)
        // At its own width. A label that can give way has the row split
        // its width between the two, and the caption wraps in its share.
        .fixedSize()
        .frame(height: FormRowMetrics.line)
      VStack(alignment: .leading, spacing: 2) {
        Picker(shown.spokenLabel, selection: selection) {
          ForEach(ModeSegment.allCases, id: \.self) { segment in
            Text(segment.title).tag(Optional(segment))
          }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        // At the width of its four titles, whatever is offered: the control
        // does not reliably take less, and laid out wider or narrower than
        // it draws it stands off its place.
        .fixedSize()
        .frame(height: FormRowMetrics.line)
        .onGeometryChange(for: CGFloat.self) { proxy in
          proxy.size.width
        } action: { width in
          pickerWidth = width
        }
        .disabled(!shown.isEditable)
        .focused($isFocused)
        // The picker's title is its label; one more would be said twice.
        .accessibilityValue(shown.spokenValue)
        .accessibilityHint(shown.spokenHint)
        if !shown.caption.isEmpty {
          Text(shown.caption)
            .font(Typography.caption)
            .foregroundStyle(Theme.color(for: shown.tone, settings))
            .fixedSize(horizontal: false, vertical: true)
            // As wide as the picker at most, however wide the page is: a
            // long sentence wraps under it and does not run on past it.
            .frame(maxWidth: pickerWidth > 0 ? pickerWidth : nil, alignment: .leading)
            // The picker says it as its hint.
            .accessibilityHidden(true)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onChange(of: root.window.pendingFocus, initial: true) { _, target in
      // Only where the keyboard reaches a segmented control: a request it
      // cannot take lands on the next text field instead.
      if FanPageFocus.anchor(for: target, fan: fan, mode: mode) == .mode,
        PendingFocus.asks(
          keyboardNavigation: root.environment.isFullKeyboardAccessEnabled(),
          takesInput: shown.isEditable && isEnabled)
      {
        isFocused = true
      }
    }
    .id(FanPageFocus.Anchor.mode)
  }

  private var selection: Binding<ModeSegment?> {
    Binding(
      get: { mode.flatMap(ModeSegment.init) },
      set: { segment in
        guard let segment else { return }
        // A draft that takes no edit now leaves the picker on its mode.
        _ = ModeChange.choose(segment, fan: fan, in: device.draft, window: root.window)
      })
  }
}
