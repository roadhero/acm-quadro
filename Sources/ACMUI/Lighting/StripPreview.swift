import AppKit
import LightingPreview
import QuadroAppCore
import QuadroKit
import SwiftUI

/// The strip as the draft would light it: the simulated LEDs with their
/// ruler and the brackets that say which zone shows where. It is an
/// approximation and says so, always; the LEDs change when the draft is
/// written. Nothing here is sent.
struct StripPreview: View {
  private let device: DeviceModel
  private let onTheStrip: Int
  @Environment(AppRoot.self) private var root
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.scenePhase) private var scenePhase
  /// The preview's own time, which a read of the device does not restart.
  @State private var moment = PreviewMoment()
  /// One seed for as long as the page shows: what is random in an effect
  /// does not jump from frame to frame.
  @State private var seed: UInt64 = 0
  @State private var hasAppeared = false
  /// What can be seen of the window: no frame is drawn for one in the
  /// Dock or one that is covered whole.
  @State private var sight = WindowSight()
  /// Reduce Motion holds the preview still until Play. The window keeps
  /// the hold beside what was chosen with Play and Pause, so that the
  /// menu's item lets go of it too.
  private var isHeld: Bool { root.window.previewIsHeld(on: device.id) }

  /// `onTheStrip` is how many LEDs the strip is said to have.
  init(device: DeviceModel, onTheStrip: Int) {
    self.device = device
    self.onTheStrip = onTheStrip
  }

  private var selection: LightingSelection { root.window.lightingSelection(of: device.id) }
  private var play: PreviewPlay { PreviewPlay(stored: selection.isPlaying, isHeld: isHeld) }

  var body: some View {
    if let lighting = device.draft.content?.config.lighting {
      Card {
        GeometryReader { space in
          // The Zones card's own reckoning: an LED stands over its place
          // on the bars below.
          let labels = ZonesCard.labelColumn(cardWidth: space.size.width)
          let axis = ZonesCard.axis(cardWidth: space.size.width, count: onTheStrip)
          HStack(alignment: .top, spacing: 0) {
            caption(lighting)
              .frame(width: labels, alignment: .topLeading)
            Color.clear.frame(width: Metrics.ledAxisGap, height: 1)
            timeline(lighting, axis: axis)
          }
          .padding(.horizontal, CGFloat(LEDAxis.cardInset))
          .padding(.vertical, Self.verticalInset)
        }
        .frame(height: Metrics.stripPreviewCard)
      }
      .background { WindowSightReader { sight = $0 } }
      .onAppear { appear() }
      .onChange(of: play.isPlaying) { _, isPlaying in follow(isPlaying) }
      .onChange(of: settings.reduceMotion) { _, isOn in
        var next = play
        next.reduceMotionChanged(to: isOn)
        root.window.setPreviewHeld(next.isHeld, on: device.id)
      }
    }
  }

  nonisolated static let verticalInset: CGFloat = 12

  // MARK: - Time

  private func appear() {
    guard !hasAppeared else { return }
    hasAppeared = true
    let now = root.environment.uptime()
    seed = UInt64(max(now, 0) * 1000)
    // With Reduce Motion the preview stands still until Play.
    root.window.setPreviewHeld(
      !PreviewPace.playsOnAppearance(reduceMotion: settings.reduceMotion), on: device.id)
    follow(play.isPlaying)
  }

  private func follow(_ isPlaying: Bool) {
    let now = root.environment.uptime()
    if isPlaying { moment.play(at: now) } else { moment.pause(at: now) }
  }

  private func timeline(_ lighting: Lighting, axis: LEDAxis) -> some View {
    let interval = PreviewPace.interval(
      isPlaying: play.isPlaying && !lighting.strip.isOff,
      windowIsVisible: PreviewPace.windowShows(
        scenePhase: scenePhase, isOccluded: sight.isOccluded,
        isMiniaturised: sight.isMiniaturised), pageShows: true,
      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    return TimelineView(.animation(minimumInterval: interval ?? 1, paused: interval == nil)) { _ in
      strip(lighting, axis: axis, at: moment.time(at: root.environment.uptime()))
    }
  }

  // MARK: - The caption

  private func caption(_ lighting: Lighting) -> some View {
    let isPlaying = play.isPlaying
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: Metrics.gap) {
        Button {
          PreviewPlay.press(on: device.id, in: root.window)
        } label: {
          Label(
            isPlaying ? LightingCopy.pause : LightingCopy.play,
            systemImage: isPlaying ? Symbols.pause : Symbols.play)
        }
        .controlSize(.small)
        .disabled(lighting.strip.isOff)
        .help(lighting.strip.isOff ? LightingCopy.stripIsOff : "")
        .accessibilityLabel(isPlaying ? LightingCopy.pausePreview : LightingCopy.playPreview)
        Text(LightingCopy.preview)
          .font(Typography.caption.weight(.semibold))
          .foregroundStyle(.secondary)
      }
      Text(
        lighting.records.contains { $0.isInUse && $0.source == .flow }
          ? "\(LightingCopy.previewIsAnApproximation) \(LightingCopy.previewWithoutFlow)"
          : LightingCopy.previewIsAnApproximation
      )
      .font(Typography.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  // MARK: - The strip

  private func strip(_ lighting: Lighting, axis: LEDAxis, at time: TimeInterval) -> some View {
    let frame = StripRenderer.frame(
      of: lighting, at: .milliseconds(Int64(max(time, 0) * 1000)),
      inputs: SensorFollowing.inputs(live: device.live, window: root.window, serial: device.id),
      seed: seed)
    let model = StripPreviewModel.make(frame: frame, lighting: lighting, axis: axis)
    return VStack(alignment: .leading, spacing: 0) {
      ruler(model, axis: axis)
      cells(model, axis: axis)
      band(model, axis: axis)
    }
    .frame(width: axis.width, alignment: .topLeading)
    .overlay {
      ChartPointerCatcher { event in
        guard case .down(let point) = event, let led = axis.led(at: point.x),
          let zone = ShownBand.zone(at: led, in: frame, count: axis.count)
        else { return }
        select(zone)
      }
      .accessibilityHidden(true)
    }
    // One element, never ninety.
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isImage)
    .accessibilityLabel(LightingCopy.stripPreview)
    .accessibilityValue(model.spoken)
    .accessibilityHint(LightingCopy.previewIsAnApproximation)
  }

  private func select(_ zone: Int) {
    var next = selection
    guard next.zone != zone else { return }
    root.window.commitPendingEdit()
    next.zone = zone
    root.window.setLightingSelection(next, of: device.id)
  }

  private func ruler(_ model: StripPreviewModel, axis: LEDAxis) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(axis.ticks, id: \.self) { led in
        Rectangle()
          .fill(.secondary)
          .frame(width: 1, height: 3)
          .offset(x: axis.middle(of: led), y: Metrics.ledRuler - 3)
      }
      ForEach(model.numbers, id: \.self) { led in
        Text(verbatim: "\(led)")
          .font(.caption2.monospacedDigit())
          .foregroundStyle(.secondary)
          .fixedSize()
          .offset(x: axis.leadingEdge(of: led))
      }
    }
    .frame(width: axis.width, height: Metrics.ledRuler, alignment: .topLeading)
  }

  private func cells(_ model: StripPreviewModel, axis: LEDAxis) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(Array(model.cells.enumerated()), id: \.offset) { index, cell in
        LEDCell(cell: cell)
          .frame(width: axis.cellWidth, height: Metrics.ledRow)
          .offset(x: axis.leadingEdge(of: index + 1))
      }
      if let message = model.message {
        Text(message)
          .font(Typography.caption)
          .padding(.horizontal, 6)
          .background(Theme.card)
          .frame(width: axis.extent, height: Metrics.ledRow)
      }
    }
    .frame(width: axis.width, height: Metrics.ledRow, alignment: .topLeading)
  }

  private func band(_ model: StripPreviewModel, axis: LEDAxis) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(model.runs, id: \.leds) { run in
        ShownBracket(
          run: run, isSelected: run.zone == selection.zone,
          carriesItsNumber: ShownBand.carriesItsNumber(run, on: axis)
        )
        .frame(
          width: axis.leadingEdge(of: run.leds.upperBound + 1)
            - axis.leadingEdge(of: run.leds.lowerBound)
        )
        .offset(x: axis.leadingEdge(of: run.leds.lowerBound))
      }
    }
    .frame(width: axis.width, height: Metrics.shownBand, alignment: .topLeading)
  }
}
