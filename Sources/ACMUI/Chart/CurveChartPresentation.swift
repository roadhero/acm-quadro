import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - Captions

/// The two lines under the chart and the table. The chart works them out,
/// since they follow its moves, and hands them up as a preference; the card
/// that hosts the chart shows them across its width with
/// `CurveChartCaptionLines`.
public struct CurveChartCaptions: Equatable, Sendable {
  /// "Now", or "Last report" when the readings are no longer renewed.
  public var nowLabel: String
  /// What the device reports, to one decimal: "32.7 °C · device:
  /// controller 36.0 % → fan power 49.2 %".
  public var now: String
  /// "After write (predicted): …"; `nil` when there is nothing to predict.
  public var prediction: String?
  /// `now` without "device: " and `prediction` without "(predicted)", for
  /// a card too narrow for the whole of them. No number is left out.
  public var shortNow: String
  public var shortPrediction: String?
  /// The point under the pointer, the keys of the selected point, or a
  /// problem of the curve.
  public var hint: String
  public var hintTone: Tone

  /// Without short forms the whole sentences are the only ones.
  public init(
    nowLabel: String, now: String, prediction: String?, hint: String, hintTone: Tone,
    shortNow: String? = nil, shortPrediction: String? = nil
  ) {
    self.nowLabel = nowLabel
    self.now = now
    self.prediction = prediction
    self.shortNow = shortNow ?? now
    self.shortPrediction = shortPrediction ?? prediction
    self.hint = hint
    self.hintTone = hintTone
  }
}

/// The captions of the chart inside a view; `nil` without one.
public struct CurveChartCaptionsKey: PreferenceKey {
  public static let defaultValue: CurveChartCaptions? = nil

  public static func reduce(
    value: inout CurveChartCaptions?, nextValue: () -> CurveChartCaptions?
  ) {
    value = nextValue() ?? value
  }
}

// MARK: - Presentation

/// Everything the chart of one fan is drawn from, as values.
struct CurveChartInputs {
  var fan: Int
  /// The draft.
  var content: DraftContent?
  /// What the device holds.
  var device: DraftContent?
  var live: StatusReport?
  var isAttached: Bool
  var liveIsStale: Bool
  var isLocked: Bool
  var lastReportAt: Date?
  /// The start of today, which a last report of another day is told from;
  /// `nil` shows the time alone.
  var today: Date?
  var issues: [DraftIssue]
  var selection: CurveSelection
  /// The move in progress: the chart's own, or the point a staged state
  /// marks as dragged, held where the curve shows it at a neighbour.
  var move: ChartMove?
  var locale: Locale
  var timeZone: TimeZone

  @MainActor init(
    fan: Int, device: DeviceModel, selection: CurveSelection, move: ChartMove?, locale: Locale,
    timeZone: TimeZone, today: Date? = nil
  ) {
    self.fan = fan
    self.today = today
    content = device.draft.content
    self.device = device.draft.device
    live = device.live
    isAttached = device.isAttached
    liveIsStale = device.liveIsStale
    isLocked = device.draft.isLocked
    lastReportAt = device.lastReportAt
    issues = device.draft.issues
    self.selection = selection
    self.locale = locale
    self.timeZone = timeZone
    self.move = move
    if move == nil, let point = selection.dragging, let channel {
      self.move = ChartMove(point: point, stoppedAt: Self.neighbour(of: point, in: channel))
    }
  }

  var channel: FanChannel? {
    guard let fans = content?.config.fans, fans.indices.contains(fan) else { return nil }
    return fans[fan]
  }

  var deviceChannel: FanChannel? {
    guard let fans = device?.config.fans, fans.indices.contains(fan) else { return nil }
    return fans[fan]
  }

  /// The points can be moved: the device is connected and no write runs.
  var isEditable: Bool { isAttached && !isLocked }

  /// The readings on show are the device's latest.
  var isRenewed: Bool { isAttached && !liveIsStale }

  /// `nil` for a fan the draft does not have.
  func geometry(size: CGSize, frozenRange: ClosedRange<Int>?) -> ChartGeometry? {
    channel.map { channel in
      ChartGeometry(
        curve: channel.controller.curve, startup: channel.controller.startupTemperature,
        setup: channel.setup, deviceSetup: deviceChannel?.setup, size: size,
        frozenRange: frozenRange)
    }
  }

  /// The neighbour whose temperature `point` shows, the warmer one first:
  /// where a drag would be held.
  private static func neighbour(of point: Int, in channel: FanChannel) -> Int? {
    let temperatures = channel.controller.curve.temperatures
    guard temperatures.indices.contains(point) else { return nil }
    return [point + 1, point - 1].first { neighbour in
      temperatures.indices.contains(neighbour)
        && FieldFormat.temperature.displaysSame(temperatures[neighbour], temperatures[point])
    }
  }
}

/// What the chart shows beyond the curve itself: the device's reading, the
/// prediction, the legend, the axis and the captions.
struct CurveChartPresentation: Equatable, Sendable {
  struct Legend: Equatable, Sendable {
    var leftTitle: String
    /// The dashed line of the curve the device holds.
    var showsDeviceCurve: Bool
    /// "Draft" or "Curve".
    var curve: String
    /// "Device now" or "Last report"; `nil` without the dot.
    var deviceDot: String?
    var showsAfterWrite: Bool
    var rightTitle: String
  }

  struct Tick: Equatable, Sendable {
    var text: String
    /// A word that stands on the line above: the "under" of "under 1",
    /// which has no room beside it.
    var above: String?
    var isStop = false
    /// The text has no room beside the plot: it ends where that room ends
    /// and stands over its grid line, reaching into the plot.
    var isWide = false
  }

  /// The label about stopping, and its bottom-left corner in the plot.
  struct StopNote: Equatable, Sendable {
    var text: String
    var corner: CGPoint
  }

  var legend: Legend
  /// One label for each of `ChartGeometry.axisOutputs`.
  var rightTicks: [Tick]
  /// The curve the device holds, where it is to be drawn; else empty.
  var deviceLine: [CGPoint]
  /// The device's reading: its sensor's temperature and the controller
  /// output it reports. Never computed.
  var deviceDot: CGPoint?
  /// The prediction for the draft, where it differs from the reading.
  var afterWrite: CGPoint?
  /// The prediction lies on the reading, or all but: it is then drawn as a
  /// ring around the dot, so that neither hides the other.
  var afterWriteSurroundsDot: Bool
  /// The readings are no longer renewed: the dot and its guides are drawn
  /// at half strength.
  var readingIsStale: Bool
  /// From the axis up to the device's dot, and on to the fan-power axis
  /// while that shows the device's range.
  var guides: [[CGPoint]]
  /// From the prediction to the fan-power axis, while that shows the
  /// draft's range: a reading does not belong on it.
  var predictionGuide: [CGPoint]?
  var stopNote: StopNote?
  /// The bar beside a point held at a neighbour, on the neighbour's side.
  var stopMark: CGRect?
  var latchNote: String?
  var captions: CurveChartCaptions

  /// Markers whose centres are no further apart than this, on either axis,
  /// would hide one another: the dot's halo is 14 pt across.
  static let coincidence: CGFloat = 8
  /// How far the stop mark stands from the point's centre, and its size.
  private static let stopMarkSize = CGSize(width: 3, height: 24)
  private static let stopMarkOffset: (upper: CGFloat, lower: CGFloat) = (9, -12)

  static func make(_ inputs: CurveChartInputs, geometry: ChartGeometry) -> CurveChartPresentation {
    let reading = DeviceReading(inputs)
    let deviceDot = reading.dot(in: geometry)
    let prediction = PredictedReading(inputs, geometry: geometry)
    let afterWrite = prediction.flatMap {
      $0.differs(from: reading, inputs.locale) ? $0.point : nil
    }
    let deviceLine = deviceLine(inputs, geometry: geometry)
    let doesNotRun = geometry.stopLabel == .doesNotRun
    let hint = hint(inputs, geometry: geometry)

    var guides: [[CGPoint]] = []
    if let deviceDot {
      guides.append([CGPoint(x: deviceDot.x, y: geometry.size.height), deviceDot])
    }
    var predictionGuide: [CGPoint]?
    if geometry.axisIsDraftRange {
      predictionGuide = afterWrite.map { [$0, CGPoint(x: geometry.size.width, y: $0.y)] }
    } else if let deviceDot {
      guides.append([deviceDot, CGPoint(x: geometry.size.width, y: deviceDot.y)])
    }
    var surroundsDot = false
    if let deviceDot, let afterWrite {
      surroundsDot =
        abs(deviceDot.x - afterWrite.x) <= coincidence
        && abs(deviceDot.y - afterWrite.y) <= coincidence
    }

    return CurveChartPresentation(
      legend: Legend(
        leftTitle: CurveChartCopy.leftTitle, showsDeviceCurve: !deviceLine.isEmpty,
        curve: CurveChartCopy.curve(besideDeviceCurve: !deviceLine.isEmpty),
        deviceDot: deviceDot.map { _ in CurveChartCopy.deviceDot(isRenewed: inputs.isRenewed) },
        showsAfterWrite: afterWrite != nil,
        rightTitle: CurveChartCopy.rightTitle(isDraftRange: geometry.axisIsDraftRange)),
      rightTicks: geometry.rightAxis.map { tick($0, doesNotRun: doesNotRun, inputs.locale) },
      deviceLine: deviceLine, deviceDot: deviceDot, afterWrite: afterWrite,
      afterWriteSurroundsDot: surroundsDot, readingIsStale: !inputs.isRenewed, guides: guides,
      predictionGuide: predictionGuide,
      stopNote: stopNote(geometry), stopMark: stopMark(inputs.move, geometry: geometry),
      latchNote: geometry.latchWidth.map { _ in
        CurveChartCopy.latchNote(startup: geometry.startup, fan: inputs.fan, locale: inputs.locale)
      },
      captions: CurveChartCaptions(
        nowLabel: CurveChartCopy.nowLabel(isRenewed: inputs.isRenewed),
        now: reading.sentence(inputs), prediction: prediction?.sentence,
        hint: hint.text, hintTone: hint.tone,
        shortNow: reading.sentence(inputs, namesDevice: false),
        shortPrediction: prediction?.sentence.map(CurveChartCopy.shortPrediction)))
  }

  // MARK: Private

  private static func tick(
    _ tick: ChartGeometry.RightTick, doesNotRun: Bool, _ locale: Locale
  ) -> Tick {
    switch tick {
    case .power(let power):
      let text = FieldFormat.percent.string(power, locale: locale)
      // A power above 0 % printed as "0" would read as a stop.
      let isShownAsZero = text == FieldFormat.percent.string(0, locale: locale)
      // "under 1", in the room of one number: the word stands above.
      return isShownAsZero
        ? Tick(text: CurveChartCopy.underOneTick, above: CurveChartCopy.underOneTickAbove)
        : Tick(text: CurveChartCopy.shown(text))
    case .stop:
      // That the fan stops at 0 % is said as a fact only of a fan whose
      // maximum power is 0 %; of any other the axis reads "may stop".
      // "may stop" is one line, wider than the room beside the plot.
      return doesNotRun
        ? Tick(text: CurveChartCopy.stopTick, isStop: true)
        : Tick(text: CurveChartCopy.mayStop, isStop: true, isWide: true)
    case .unknown:
      return Tick(text: ReadingsModel.noValue)
    }
  }

  private static func stopNote(_ geometry: ChartGeometry) -> StopNote? {
    switch geometry.stopLabel {
    case .mayStop(let corner):
      StopNote(text: CurveChartCopy.mayStop, corner: corner)
    case .doesNotRun:
      // The whole curve is a stop: the label stands clear of it, top left.
      StopNote(
        text: CurveChartCopy.willNotRun,
        corner: CGPoint(x: 0.01 * geometry.size.width, y: 0.1 * geometry.size.height))
    case nil:
      nil
    }
  }

  private static func stopMark(_ move: ChartMove?, geometry: ChartGeometry) -> CGRect? {
    guard let move, let neighbour = move.stoppedAt,
      geometry.curve.temperatures.indices.contains(move.point),
      geometry.curve.outputs.indices.contains(move.point)
    else { return nil }
    let point = geometry.position(of: move.point)
    let offset = neighbour > move.point ? stopMarkOffset.upper : stopMarkOffset.lower
    return CGRect(
      origin: CGPoint(x: point.x + offset, y: point.y - stopMarkSize.height / 2),
      size: stopMarkSize)
  }

  /// The device's curve on the draft's axes; empty unless the device runs
  /// a curve that differs from the draft's.
  private static func deviceLine(_ inputs: CurveChartInputs, geometry: ChartGeometry) -> [CGPoint] {
    guard let controller = inputs.deviceChannel?.controller,
      controller.mode.normalized == .curve, controller.curve != geometry.curve
    else { return [] }
    return ChartGeometry(
      curve: controller.curve, startup: controller.startupTemperature, setup: geometry.setup,
      size: geometry.size, frozenRange: geometry.range
    ).line
  }

  private static func hint(
    _ inputs: CurveChartInputs, geometry: ChartGeometry
  ) -> (text: String, tone: Tone) {
    if let content = inputs.content, let issue = curveIssue(inputs, in: content) {
      return (
        IssueCopy.caption(
          issue.issue, in: content, locale: inputs.locale, at: issue.field),
        issue.issue.severity == .block ? .blocked : .warning
      )
    }
    guard inputs.isAttached else { return (CurveChartCopy.offlineHint, .neutral) }
    let points = 0..<min(geometry.curve.temperatures.count, geometry.curve.outputs.count)
    if let move = inputs.move, points.contains(move.point) {
      return (
        CurveChartCopy.moveText(
          move, fan: inputs.fan, geometry: geometry, locale: inputs.locale), .neutral
      )
    }
    if let hovered = inputs.selection.hovered, points.contains(hovered) {
      return (
        CurveChartCopy.pointText(
          hovered, fan: inputs.fan, geometry: geometry, locale: inputs.locale), .neutral
      )
    }
    if let selected = inputs.selection.selected, points.contains(selected) {
      return (CurveChartCopy.restHint(selected: selected), .neutral)
    }
    return (CurveChartCopy.idleHint, .neutral)
  }

  /// The first problem that is shown at a point of this fan's curve, and
  /// the field it is shown at. The cells of the table have no room for a
  /// caption, so the line under the chart carries it.
  private static func curveIssue(
    _ inputs: CurveChartInputs, in content: DraftContent
  ) -> (issue: DraftIssue, field: FieldID)? {
    for issue in IssueCopy.ranked(inputs.issues) {
      guard let anchor = IssueCopy.anchor(issue, in: content, on: .fan(inputs.fan)) else {
        continue
      }
      switch anchor {
      case .fan(inputs.fan, .curveTemperature), .fan(inputs.fan, .curveOutput):
        return (issue, anchor)
      case .fan, .sensorOffset, .sensorName, .strip, .light:
        continue
      }
    }
    return nil
  }
}

/// What the device reports for one fan, as far as the chart shows it.
private struct DeviceReading {
  /// The fan's own controller reads a sensor: a curve or a target.
  var readsSensor = false
  var runsCurve = false
  /// A power preset has no controller output worth a line.
  var showsController = false
  var temperature: Int?
  var controller: Int?
  var power: Int?

  init(_ inputs: CurveChartInputs) {
    guard let channel = inputs.deviceChannel, let live = inputs.live else { return }
    let fan = inputs.fan
    if live.controllers.indices.contains(fan) { controller = live.controllers[fan].output }
    if live.fans.indices.contains(fan) { power = live.fans[fan].power }
    switch channel.controller.mode.normalized {
    case .curve, .targetTemperature:
      runsCurve = channel.controller.mode.normalized == .curve
      readsSensor = true
      showsController = true
      if case .sensor(let sensor) = channel.controller.source.normalized,
        live.temperatures.indices.contains(sensor)
      {
        temperature = live.temperatures[sensor]
      }
    case .follow, .unknown:
      showsController = true
    case .powerPreset:
      break
    }
  }

  /// Where the device is on its curve: only for a device that runs one and
  /// reports both values.
  func dot(in geometry: ChartGeometry) -> CGPoint? {
    guard runsCurve, let temperature, let controller else { return nil }
    return CGPoint(x: geometry.x(temperature), y: geometry.y(controller))
  }

  /// The Now line: what the device reports for the fan.
  func sentence(_ inputs: CurveChartInputs, namesDevice: Bool = true) -> String {
    let sensorIsMissing = readsSensor && temperature == nil
    return CurveChartCopy.now(
      temperature: temperature,
      controller: showsController && !sensorIsMissing ? controller : nil, power: power,
      sensorIsMissing: sensorIsMissing,
      reportedAt: inputs.isRenewed ? nil : inputs.lastReportAt, today: inputs.today,
      locale: inputs.locale,
      timeZone: inputs.timeZone, namesDevice: namesDevice)
  }
}

/// What the draft would give at the device's readings, once the fan's
/// settings differ from the device's.
private struct PredictedReading {
  var output: Prediction.Output
  var temperature: Int?
  /// On the draft's curve; `nil` when the prediction has no place there.
  var point: CGPoint?
  var sentence: String?

  init?(_ inputs: CurveChartInputs, geometry: ChartGeometry) {
    guard let content = inputs.content, let device = inputs.device,
      let channel = inputs.channel, let deviceChannel = inputs.deviceChannel,
      channel != deviceChannel || content.config.sensorOffsets != device.config.sensorOffsets
    else { return nil }
    output = Prediction.output(
      fan: inputs.fan, in: content, device: device, live: inputs.live, issues: inputs.issues)
    sentence = Prediction.afterWrite(output, locale: inputs.locale)
    guard let live = inputs.live, channel.controller.mode.normalized == .curve,
      case .sensor(let sensor) = channel.controller.source.normalized
    else { return }
    temperature = Prediction.sensor(
      sensor, live: live, deviceOffsets: device.config.sensorOffsets,
      draftOffsets: content.config.sensorOffsets)
    switch output {
    case .power(controller: .some, power: _), .mayStop, .willNotRun:
      point = temperature.map(geometry.positionOnCurve(at:))
    case .power(controller: nil, power: _), .fallback, .noSource, .blocked, .notPredicted:
      point = nil
    }
  }

  /// Whether the prediction is to be told apart from what the device
  /// reports, as far as the numbers on show tell them apart.
  func differs(from reading: DeviceReading, _ locale: Locale) -> Bool {
    guard reading.runsCurve, let controller = reading.controller, let power = reading.power,
      reading.temperature == temperature,
      case .power(controller: let predicted?, power: let predictedPower) = output
    else { return true }
    return ReadingFormat.power(predicted, locale: locale)
      != ReadingFormat.power(controller, locale: locale)
      || Prediction.percent(predictedPower, locale) != Prediction.percent(power, locale)
  }
}
