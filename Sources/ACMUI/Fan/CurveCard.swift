import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// One line under the card's controls.
struct CurveCardCaption: Equatable, Sendable {
  var text: String
  var tone: Tone
}

/// What the curve card decides beyond its chart, its table and Auto Setup.
enum CurveCardModel {
  static let autoSetup = "Auto Setup…"
  /// The label beside the field; the field is spoken as "Startup temperature".
  static let startupLabel = "Startup"
  /// With minimum above maximum the fan-power axis has no numbers to show.
  static let scalingUndefined = "Scaling is shown once minimum is at or below maximum."

  /// The lines under the source picker and the startup field, which stand
  /// in one row and have no room for captions of their own.
  ///
  /// An issue of the source and an issue of the startup temperature are
  /// each said. With neither, the line is the startup temperature's own,
  /// the manual's sentence. A range with minimum above maximum adds why the
  /// fan-power axis is empty, last, where the axis begins.
  static func captions(
    source: FieldPresentation, startup: FieldPresentation, setup: FanSetup?
  ) -> [CurveCardCaption] {
    var lines = [source, startup].filter { $0.tone != .neutral && !$0.caption.isEmpty }
      .map { CurveCardCaption(text: $0.caption, tone: $0.tone) }
    if lines.isEmpty, !startup.caption.isEmpty {
      lines.append(CurveCardCaption(text: startup.caption, tone: .neutral))
    }
    if let setup, setup.minPower > setup.maxPower {
      lines.append(CurveCardCaption(text: scalingUndefined, tone: .neutral))
    }
    return lines
  }

  /// A request to move the keyboard that the card answers.
  enum Answer: Equatable, Sendable {
    /// The chart takes the keyboard.
    case chart
    /// The source picker or the startup field, which answer to their own
    /// field; the card clears the request once they have seen it.
    case control
  }

  /// `nil` for a request that is not the card's: one for another fan or
  /// page, and one for a cell of the table, which the table answers.
  static func answer(to target: FocusTarget?, fan: Int) -> Answer? {
    switch target {
    case .chart: .chart
    case .field(.fan(fan, .source)), .field(.fan(fan, .startupTemperature)): .control
    default: nil
    }
  }

  /// Nothing in the card edits while the device is not connected or a
  /// write is running.
  static func isEditable(isAttached: Bool, isLocked: Bool) -> Bool {
    isAttached && !isLocked
  }

  /// What the Auto Setup popover hangs from, in the coordinates of its
  /// button, which is `height` high: a strip as wide as the popover that
  /// begins at the button's leading edge. The system centres a popover on
  /// what it hangs from, so this one begins where the button does and lies
  /// over the page. Hung from the button alone, which stands at the page's
  /// leading edge, half of it would lie over the sidebar.
  static func autoSetupAnchor(height: CGFloat) -> CGRect {
    CGRect(x: 0, y: 0, width: Metrics.autoSetupPopover.width, height: height)
  }

  /// Auto Setup is shown while the window asks for it and the card edits.
  /// Asked for while nothing edits, it is not shown, not for a moment.
  static func showsAutoSetup(popover: PopoverRoute?, isEditable: Bool) -> Bool {
    popover == .autoSetup && isEditable
  }
}

/// The curve editor: chart, table, source and startup temperature.
struct CurveCard: View {
  private let fan: Int
  private let device: DeviceModel

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings
  /// The curve Auto Setup would fill in, while it is open: the popover
  /// hands it over for the chart to preview.
  @State private var preview: Curve?
  @FocusState private var focus: Focus?

  private enum Focus: Hashable { case autoSetup, chart }

  private static let toolbarHeight: CGFloat = 24
  /// A caption's line, at the height of its words.
  private static let captionHeight: CGFloat = 14
  /// Between the chart and the table.
  nonisolated static let chartGap: CGFloat = 16

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  private var isEditable: Bool {
    CurveCardModel.isEditable(isAttached: device.isAttached, isLocked: device.draft.isLocked)
  }

  private var isAutoSetupOpen: Bool {
    CurveCardModel.showsAutoSetup(popover: root.window.popover, isEditable: isEditable)
  }

  var body: some View {
    if let content = device.draft.content, content.config.fans.indices.contains(fan) {
      card(content)
    }
  }

  private func card(_ content: DraftContent) -> some View {
    let window = Bindable(root.window)
    return Card {
      VStack(alignment: .leading, spacing: 0) {
        toolbar(content)
        captions(content)
        HStack(alignment: .top, spacing: Self.chartGap) {
          CurveChart(fan: fan, device: device, selection: window.curve)
            .focused($focus, equals: .chart)
            .environment(\.curvePreview, isAutoSetupOpen ? preview : nil)
          CurveTable(fan: fan, device: device, selection: window.curve)
        }
        // The chart's two lines, across the chart and the table.
        Color.clear.frame(height: CurveChartCaptionLines.height)
      }
      .overlayPreferenceValue(CurveChartCaptionsKey.self, alignment: .bottomLeading) {
        CurveChartCaptionLines($0)
      }
      .padding(.vertical, Metrics.curveCardVerticalPadding)
      .padding(.horizontal, Metrics.curveCardHorizontalPadding)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onChange(of: root.window.pendingFocus, initial: true) { _, target in
      guard let answer = CurveCardModel.answer(to: target, fan: fan) else { return }
      if answer == .chart { focus = .chart }
      // Cleared after that pass, when every control has seen it.
      Task { @MainActor in
        if root.window.pendingFocus == target { root.window.pendingFocus = nil }
      }
    }
    .onChange(of: root.window.popover == .autoSetup) { _, isOpen in
      // Closed: back to the button that opens it. A button takes the
      // keyboard only with the system's keyboard navigation on; without it
      // the request would land on the next field instead, so the keyboard
      // stays where the window had it.
      if !isOpen, root.environment.isFullKeyboardAccessEnabled() { focus = .autoSetup }
    }
    .onChange(of: root.window.popover == .autoSetup && !isEditable, initial: true) { _, refused in
      // Not shown while nothing edits, and not left to open later unasked.
      if refused { root.window.popover = nil }
    }
  }

  // MARK: Controls

  private func toolbar(_ content: DraftContent) -> some View {
    HStack(spacing: Metrics.gap) {
      Button(CurveCardModel.autoSetup) {
        root.window.commitPendingEdit()
        root.window.popover = root.window.popover == .autoSetup ? nil : .autoSetup
      }
      .focused($focus, equals: .autoSetup)
      .disabled(!isEditable)
      // Above the controls, clear of the chart and the table.
      .rootedPopover(
        isPresented: autoSetupShown,
        attachmentAnchor: .rect(.rect(CurveCardModel.autoSetupAnchor(height: Self.toolbarHeight))),
        arrowEdge: .top
      ) {
        AutoSetupPopover(fan: fan, device: device, preview: $preview)
      }
      Spacer(minLength: Metrics.gap)
      DraftPicker(
        .fan(fan, .source), device: device, label: FieldLabels.label(.fan(fan, .source)),
        hint: TargetForm.sourceHint,
        options: SourceOptions.options(
          in: content, live: device.live, isAttached: device.isAttached,
          liveIsStale: device.liveIsStale, locale: locale),
        style: .inline)
      DraftField(
        .fan(fan, .startupTemperature), device: device, label: CurveCardModel.startupLabel,
        hint: SetupHints.startup(fan: fan, in: content, locale: locale), style: .inline)
    }
    .frame(height: Self.toolbarHeight)
  }

  /// Closing the popover clears the route only while it is still this one.
  private var autoSetupShown: Binding<Bool> {
    Binding(
      get: { isAutoSetupOpen },
      set: { show in
        if show {
          root.window.popover = .autoSetup
        } else if root.window.popover == .autoSetup {
          root.window.popover = nil
        }
      })
  }

  private func captions(_ content: DraftContent) -> some View {
    let lines = CurveCardModel.captions(
      source: presentation(.fan(fan, .source), hint: ""),
      startup: presentation(
        .fan(fan, .startupTemperature),
        hint: SetupHints.startup(fan: fan, in: content, locale: locale)),
      setup: content.config.fans[fan].setup)
    return VStack(alignment: .trailing, spacing: 0) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        Text(verbatim: line.text)
          .font(Typography.caption)
          .foregroundStyle(Theme.color(for: line.tone, settings))
          .multilineTextAlignment(.trailing)
          .fixedSize(horizontal: false, vertical: true)
          .frame(minHeight: Self.captionHeight)
      }
    }
    .frame(maxWidth: .infinity, minHeight: Self.captionHeight, alignment: .trailing)
  }

  private func presentation(_ field: FieldID, hint: String) -> FieldPresentation {
    FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: FieldPresentation.suppressesMarkers(for: field, proven: root.model.proven),
      hint: hint, locale: locale)
  }
}
