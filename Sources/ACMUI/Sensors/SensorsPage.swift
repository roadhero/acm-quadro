import QuadroAppCore
import QuadroKit
import SwiftUI

// MARK: - What the page shows

/// The Sensors page as values: what each row shows and says.
///
/// The reading column is what the device reports and nothing else. The one
/// thing computed from the draft is the prediction, which says so and
/// carries the unproven marker: that the reported temperature includes the
/// stored offset has not been observed at an offset other than 0.
struct SensorsModel: Equatable {
  /// The heading of the name column, and what a name field without a name
  /// shows.
  static let namePrompt = "Name"

  /// What the readings on show are.
  enum Reports: Equatable {
    /// The device is connected and its reports arrive.
    case now
    /// Offline, or the status stream ended: the last report, with the time
    /// it arrived when that is known.
    case last(time: String?)
    /// The device has not reported since the app knows it.
    case none
  }

  struct Row: Equatable, Identifiable {
    /// The sensor, 0-based.
    var id: Int
    var number: String
    /// "32.7 °C", "Not connected", or "—" before the device has reported.
    var reading: String
    /// "After write (predicted): 32.9 °C": only while the draft's offset
    /// differs from the device's and the device reports the sensor.
    var prediction: String?
    var isNameChanged: Bool
    var isOffsetChanged: Bool
    /// The foremost issue at the offset, as `IssueCopy` words it; empty
    /// for none.
    var offsetCaption: String
    var offsetTone: Tone
    var usedBy: String
    /// The recent temperatures to draw; none for a sensor that is not
    /// connected.
    var samples: [Int]
    /// The reading, and the prediction after it when there is one.
    var spokenReading: String
    var spokenUsedBy: String
  }

  /// The head of the reading column, on one line: "Device reports", "Last
  /// report" or "No report yet". The time of a last report is in the
  /// footer and in what each reading says.
  var readingHead: String
  /// The readings are not being renewed: offline, or the status stream ended.
  var isDimmed: Bool
  var rows: [Row]
  var footer: String

  static let notConnected = "Not connected"

  /// The head of the history column. It names no span: the history is a
  /// count of readings, not a length of time.
  static let historyHead = "History"

  /// What the temperatures on show are, and of the history what
  /// `SensorHistory` keeps: a count of readings, which is no span of time,
  /// and a new start after the device was away.
  static func footer(_ reports: Reports) -> String {
    let temperatures =
      switch reports {
      case .now: "Temperatures are what the device measures now."
      case .last(let time):
        "Temperatures are from the device’s last reading\(time.map { ", \($0)" } ?? "")."
      case .none: "No temperatures have arrived from the device yet."
      }
    // The limit in the words of a name field: it is the app's.
    return "Names are saved on the device. \(FieldLabels.nameLimit)"
      + " \(temperatures) History shows each sensor’s last \(SensorHistory.capacity) readings"
      + " at most, and starts again after the device was disconnected."
  }

  /// What the marker on a prediction says.
  static let predictionDetail =
    "The prediction adds the change of the offset to what the device measures."
    + " That the measured temperature includes the saved offset has not been observed"
    + " at an offset other than 0."

  /// What the marker on a prediction stands beside, for its spoken label.
  static func predictionMarker(sensor: Int) -> String {
    "\(FieldLabels.sensor(sensor)) predicted temperature"
  }

  /// `draft` is shown in the fields and decides "Used by"; `device` is what
  /// the device holds. `history` is the recent temperatures of each sensor,
  /// oldest first. Offline, or with a status stream that ended, the
  /// readings are those of the last report, as on the readings strip, and
  /// nothing is predicted.
  static func make(
    draft: DraftContent, device: DraftContent, changes: [FieldChange], issues: [DraftIssue],
    live: StatusReport?, facts: DeviceFacts, history: [[Int]], locale: Locale,
    timeZone: TimeZone
  ) -> SensorsModel {
    let isRenewed = facts.isAttached && !facts.liveIsStale
    let reports: Reports
    let readingHead: String
    let spokenHead: String
    if live == nil {
      reports = .none
      readingHead = "No reading yet"
      spokenHead = "no reading yet"
    } else if isRenewed {
      reports = .now
      readingHead = "Device now"
      spokenHead = "device now"
    } else {
      // When the readings on show arrived, which is not when the settings
      // were last read.
      // With its date when it is not of today, as every time of a read.
      let time = facts.lastReportAt.map {
        SubtitleCopy.readTime($0, today: facts.today, locale: locale, timeZone: timeZone)
      }
      reports = .last(time: time)
      readingHead = "Last reading"
      spokenHead = ["last reading", time].compactMap(\.self).joined(separator: " ")
    }

    let shown = Wording(locale: locale)
    let spoken = Wording(locale: locale, isSpoken: true)
    func isChanged(_ field: FieldID) -> Bool {
      changes.contains { $0.field == field && !$0.isDerived }
    }

    let rows = draft.config.sensorOffsets.indices.map { sensor in
      let offset = FieldID.sensorOffset(sensor)
      let temperatures = live?.temperatures ?? []
      let reported = temperatures.indices.contains(sensor) ? temperatures[sensor] : nil

      let reading: String
      var spokenParts = [FieldLabels.sensor(sensor), spokenHead]
      if live == nil {
        reading = ReadingsModel.noValue
      } else if let reported {
        reading = shown.value(reported, of: temperature)
        spokenParts.append(spoken.value(reported, of: temperature))
      } else {
        reading = notConnected
        spokenParts.append("not connected")
      }

      var predicted: Int?
      if isRenewed, let live, draft.value(of: offset) != device.value(of: offset) {
        predicted = Prediction.sensor(
          sensor, live: live, deviceOffsets: device.config.sensorOffsets,
          draftOffsets: draft.config.sensorOffsets)
      }
      var spokenReading = spokenParts.joined(separator: ", ")
      if let predicted {
        spokenReading += ". After write, predicted: \(spoken.value(predicted, of: temperature))"
      }

      let issue = IssueCopy.ranked(issues.filter { $0.fields.contains(offset) }).first

      return Row(
        id: sensor,
        number: "\(sensor + 1)",
        reading: reading,
        prediction: predicted.map {
          "After write (predicted): \(shown.value($0, of: temperature))"
        },
        isNameChanged: isChanged(.sensorName(sensor)),
        isOffsetChanged: isChanged(offset),
        offsetCaption: issue.map { IssueCopy.caption($0, in: draft, locale: locale, at: offset) }
          ?? "",
        offsetTone: issue.map { $0.severity == .block ? .blocked : .warning } ?? .neutral,
        usedBy: SensorUse.text(sensor: sensor, in: draft),
        // A sensor the device reports as not connected draws nothing,
        // whatever it measured before.
        samples: live != nil && reported == nil
          ? [] : (history.indices.contains(sensor) ? history[sensor] : []),
        spokenReading: spokenReading,
        spokenUsedBy: SensorUse.spoken(sensor: sensor, in: draft))
    }
    return SensorsModel(
      readingHead: readingHead, isDimmed: !isRenewed, rows: rows, footer: footer(reports))
  }

  /// Any field shown as a temperature with one decimal: a device reading
  /// has one.
  private static let temperature = FieldID.fan(0, .startupTemperature)
}

/// The widths of the card's columns, in points.
///
/// The design's grid is 20/150/184/150/1fr/84. The name field has to show
/// a name of 23 characters, so its column is as wide as a text field, and
/// the offset's is no wider than its field, stepper and unit. In a window
/// too narrow for all of it the name gives way first, down to a width that
/// still shows 23 ordinary characters, then the reading, down to what "Not
/// connected" needs, and last "Used by". A reading column that is not at
/// its full width has no room for a prediction beside an offset's caption.
struct SensorsColumns: Equatable {
  var number: CGFloat
  var name: CGFloat
  var reading: CGFloat
  var offset: CGFloat
  var usedBy: CGFloat
  var sparkline: CGFloat
  /// Whether a prediction and an offset's caption fit beside each other,
  /// each under its own column.
  var notesSideBySide: Bool

  /// Between two columns. The changed dot of a field stands in it.
  static let gap: CGFloat = 12
  static let nameMinimum: CGFloat = 180
  static let readingMinimum: CGFloat = 100
  static let readingFull: CGFloat = 184
  /// Room for "Fan 2, Fan 3 via Fan 2" on one line.
  static let usedByPreferred: CGFloat = 136

  /// The whole row: the columns, the gaps between them and the padding.
  var total: CGFloat {
    number + name + reading + offset + usedBy + sparkline + 5 * Self.gap
      + 2 * FormRowMetrics.horizontalPadding
  }

  /// The columns of a card `width` wide.
  static func make(width: CGFloat) -> SensorsColumns {
    var columns = SensorsColumns(
      number: 20, name: nameMinimum, reading: readingMinimum, offset: 116,
      usedBy: usedByPreferred, sparkline: 84, notesSideBySide: false)
    var spare = width - columns.total
    guard spare > 0 else {
      columns.usedBy = max(0, usedByPreferred + spare)
      return columns
    }
    // Given back in the order opposite to giving way.
    let toReading = min(spare, readingFull - readingMinimum)
    columns.reading += toReading
    spare -= toReading
    let toName = min(spare, Metrics.textField - nameMinimum)
    columns.name += toName
    columns.usedBy += spare - toName
    columns.notesSideBySide = columns.reading == readingFull
    return columns
  }
}

/// Which requests to move the keyboard the Sensors page answers.
enum SensorsPageFocus {
  /// The field the page scrolls to for `target`: a sensor's name or offset.
  /// `nil` is a request the page leaves alone.
  static func field(for target: FocusTarget?) -> FieldID? {
    switch target {
    case .field(.sensorName(let sensor)): .sensorName(sensor)
    case .field(.sensorOffset(let sensor)): .sensorOffset(sensor)
    default: nil
    }
  }
}

// MARK: - Views

/// The four temperature sensors.
struct SensorsPage: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.isPagePaused) private var isPagePaused

  init(device: DeviceModel) {
    self.device = device
  }

  var body: some View {
    GeometryReader { geometry in
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: Metrics.blockGap) {
            notice
            if let model {
              SensorsCard(
                model: model,
                columns: .make(width: geometry.size.width - 2 * Metrics.pagePadding),
                device: device)
              Text(model.footer)
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, FormRowMetrics.horizontalPadding)
            }
          }
          .padding(.horizontal, Metrics.pagePadding)
          .padding(.top, Metrics.pageTopPadding)
          .padding(.bottom, Metrics.pageBottomPadding)
          .frame(maxWidth: .infinity, alignment: .leading)
          .disabled(isPagePaused)
          // On the content, not on the scroll view around it: asked in the
          // same pass as the fields, which also read the request.
          .onChange(of: root.window.pendingFocus, initial: true) { before, target in
            guard let field = SensorsPageFocus.field(for: target) else { return }
            // Asked for before the page appeared, as "Show" does from
            // another page: the page is measured before its fields are
            // laid out, and a field that is not takes no keyboard. Asked
            // again in the next turn, when they are.
            if before == target {
              let window = root.window
              let route = window.route
              window.pendingFocus = nil
              RunLoop.main.perform {
                MainActor.assumeIsolated {
                  // Still this page: a request left behind would be
                  // answered by whatever page shows next.
                  if window.route == route, window.pendingFocus == nil {
                    window.pendingFocus = target
                  }
                }
              }
              return
            }
            // A field carries itself as its id.
            proxy.scrollTo(field)
            // Cleared after that pass, when every field has seen it.
            Task { @MainActor in
              if root.window.pendingFocus == target { root.window.pendingFocus = nil }
            }
          }
        }
      }
    }
    // Another device's page starts with a state of its own.
    .id(Route(serial: device.id, page: .sensors))
  }

  /// The line that says which names and offsets are not yet confirmed. No
  /// field of this page carries the marker, so the line has no symbol.
  @ViewBuilder private var notice: some View {
    switch ProvenSummary.makeSensors(registry: root.model.proven) {
    case .allConfirmed:
      EmptyView()
    case .markers(let sentence), .mostUnverified(let sentence):
      Text(sentence)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, FormRowMetrics.horizontalPadding)
    }
  }

  /// `nil` for a device that was never read: there is nothing to show.
  private var model: SensorsModel? {
    guard let draft = device.draft.content, let held = device.draft.device else { return nil }
    return SensorsModel.make(
      draft: draft, device: held, changes: device.draft.changes, issues: device.draft.issues,
      live: device.live, facts: DeviceFacts(device, in: root),
      history: draft.config.sensorOffsets.indices.map {
        root.history.samples(serial: device.id, sensor: $0)
      },
      locale: locale, timeZone: root.environment.timeZone)
  }
}

/// The card: a header and one row for each sensor.
struct SensorsCard: View {
  let model: SensorsModel
  let columns: SensorsColumns
  let device: DeviceModel

  var body: some View {
    Card {
      VStack(alignment: .leading, spacing: 0) {
        header
        ForEach(model.rows) { row in
          SensorRow(row: row, columns: columns, isDimmed: model.isDimmed, device: device)
            .overlay(alignment: .top) { Divider() }
        }
      }
      .frame(width: columns.total, alignment: .leading)
    }
  }

  /// The heads stand over the left edges of their fields. The cells say
  /// what they are themselves, so the heads are not read out.
  private var header: some View {
    HStack(spacing: SensorsColumns.gap) {
      Text("#").frame(width: columns.number, alignment: .leading)
      Text(SensorsModel.namePrompt).frame(width: columns.name, alignment: .leading)
      Text(model.readingHead).frame(width: columns.reading, alignment: .leading)
      Text("Offset").frame(width: columns.offset, alignment: .leading)
      Text("Used by").frame(width: columns.usedBy, alignment: .leading)
      Text(SensorsModel.historyHead).frame(width: columns.sparkline, alignment: .leading)
    }
    .font(Typography.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .lineLimit(1)
    .padding(.horizontal, FormRowMetrics.horizontalPadding)
    .frame(height: Metrics.row)
    .accessibilityHidden(true)
  }
}

/// One sensor: name, reading, offset, the fans that read it and its history.
///
/// The fields stand on one line that never moves: a stepper stays under the
/// pointer when its step brings a prediction or a warning. Those are
/// written under that line, in the room the row has there, and a row that
/// needs more grows downwards.
private struct SensorRow: View {
  let row: SensorsModel.Row
  let columns: SensorsColumns
  let isDimmed: Bool
  let device: DeviceModel
  @Environment(\.accessibilitySettings) private var settings

  /// Above the fields' line, and under it when nothing is written there.
  private static let margin = (Metrics.formRow - FormRowMetrics.line) / 2
  /// How far a note reaches up into the fields' line, whose text and field
  /// end short of it: one line of notes then ends with the row.
  private static let noteRise: CGFloat = 2
  /// A line of caption text.
  private static let noteLine: CGFloat = 14

  private var nameField: FieldID { .sensorName(row.id) }
  private var offsetField: FieldID { .sensorOffset(row.id) }
  private var hasCaption: Bool { !row.offsetCaption.isEmpty }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: SensorsColumns.gap) {
        Text(row.number)
          .foregroundStyle(.secondary)
          .frame(width: columns.number, alignment: .leading)
          // The name field says which sensor it is.
          .accessibilityHidden(true)
        // Called "Sensor 4 name"; empty, it shows the column's word.
        DraftField(
          nameField, device: device, label: FieldLabels.label(nameField),
          prompt: SensorsModel.namePrompt, width: columns.name, style: .control
        )
        .background(alignment: .leading) { gutterDot(row.isNameChanged) }
        Text(row.reading)
          .fontWeight(.semibold)
          .lineLimit(1)
          .opacity(isDimmed ? ReadingsStrip.dimmed : 1)
          .frame(width: columns.reading, alignment: .leading)
          .accessibilityLabel(row.spokenReading)
        DraftField(
          offsetField, device: device, label: FieldLabels.label(offsetField),
          width: Metrics.shortField, style: .control
        )
        .frame(width: columns.offset, alignment: .leading)
        .background(alignment: .leading) { gutterDot(row.isOffsetChanged) }
        Text(row.usedBy)
          .foregroundStyle(.secondary)
          .lineLimit(2)
          // Two lines reach past the fields' line, above and below it.
          .fixedSize(horizontal: false, vertical: true)
          .help(row.usedBy)
          .frame(width: columns.usedBy, alignment: .leading)
          .accessibilityLabel(row.spokenUsedBy)
        Sparkline(samples: row.samples)
          .opacity(isDimmed ? ReadingsStrip.dimmed : 1)
          .frame(width: columns.sparkline, alignment: .leading)
      }
      .frame(height: FormRowMetrics.line)
      notes
        .padding(.top, -Self.noteRise)
        .frame(minHeight: Self.margin, alignment: .topLeading)
    }
    .padding(.top, Self.margin)
    .padding(.horizontal, FormRowMetrics.horizontalPadding)
    .frame(minHeight: Metrics.formRow, alignment: .topLeading)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(FieldLabels.sensor(row.id))
  }

  /// The changed dot, in the gap before its field: the field keeps the
  /// left edge of its column and of its head.
  private func gutterDot(_ isChanged: Bool) -> some View {
    ChangedDot(isChanged: isChanged)
      .offset(x: -(SensorsColumns.gap + 6) / 2)
  }

  /// The prediction under the reading and the offset's caption under the
  /// offset: side by side where the reading's column holds the prediction,
  /// else one under the other.
  @ViewBuilder private var notes: some View {
    let readingLead = columns.number + columns.name + 2 * SensorsColumns.gap
    let offsetLead = readingLead + columns.reading + SensorsColumns.gap
    if columns.notesSideBySide {
      HStack(alignment: .top, spacing: SensorsColumns.gap) {
        prediction
          .frame(width: columns.reading, alignment: .leading)
        caption
      }
      .padding(.leading, readingLead)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        if row.prediction != nil {
          prediction
            .padding(.leading, readingLead)
        }
        caption
          .padding(.leading, offsetLead)
      }
      // More than the one line the row has room for.
      .padding(.bottom, hasCaption ? Self.margin / 2 : 0)
    }
  }

  @ViewBuilder private var prediction: some View {
    if let text = row.prediction {
      HStack(spacing: 0) {
        Text(text)
          .font(Typography.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .fixedSize()
          // Said with the reading, which it follows.
          .accessibilityHidden(true)
        SensorPredictionMarker(sensor: row.id)
      }
      // The marker keeps its 24 pt square and the line its own height.
      .frame(height: Self.noteLine)
    } else {
      Color.clear.frame(height: 0)
    }
  }

  @ViewBuilder private var caption: some View {
    if hasCaption {
      Text(row.offsetCaption)
        .font(Typography.caption)
        .foregroundStyle(Theme.color(for: row.offsetTone, settings))
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: Self.noteLine, alignment: .topLeading)
    }
  }
}

/// The marker on a predicted temperature, and the popover that says what
/// the prediction rests on.
private struct SensorPredictionMarker: View {
  let sensor: Int
  @Environment(AppRoot.self) private var root

  /// No route is a prediction's own. This page has no other marker for the
  /// offset, so the offset's route is free to stand for this one.
  private var route: PopoverRoute { .unproven(.sensorOffset(sensor)) }
  private var isShown: Bool { root.window.popover == route }

  var body: some View {
    UnprovenMarker(setting: SensorsModel.predictionMarker(sensor: sensor)) {
      root.window.popover = isShown ? nil : route
    }
    .rootedPopover(isPresented: shown, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        Text(ProvenSummary.markerTitle)
          .fontWeight(.semibold)
        Text(SensorsModel.predictionDetail)
      }
      .font(Typography.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(width: Metrics.unprovenPopover, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  }

  /// Closing the popover clears the route only while it is still this one.
  private var shown: Binding<Bool> {
    Binding(
      get: { isShown },
      set: { show in
        if show {
          root.window.popover = route
        } else if isShown {
          root.window.popover = nil
        }
      })
  }
}
