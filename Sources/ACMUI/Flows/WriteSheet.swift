import QuadroAppCore
import QuadroKit
import SwiftUI

/// The progress and result of a write.
///
/// It stays for as long as the write runs: nothing in it cancels, and
/// neither Escape nor anything else of the system's closes it. It is done
/// when the flows say that this device was written and verified, and only
/// then does it have a button, and does Escape close it.
///
/// A write that is past the time it may take can be quit under. The
/// question is then asked in the sheet itself: an alert of the window
/// would wait under the sheet for a write that may never end.
struct WriteSheet: View {
  private let serial: String
  private let plan: WritePlan
  @Environment(AppRoot.self) private var root

  init(serial: String, plan: WritePlan) {
    self.serial = serial
    self.plan = plan
  }

  var body: some View {
    Group {
      // A device the app no longer lists has no sheet: the window closes it.
      if let device = root.model.device(serial: serial) {
        WriteSheetContent(device: device, plan: plan)
      }
    }
    // No way out while the write runs. Once it is written, Escape closes
    // the sheet as Done does.
    .interactiveDismissDisabled(
      WriteSheetModel.written(root.flows.written, on: serial) == nil)
  }
}

/// The write sheet of one device, bound to the flows.
struct WriteSheetContent: View {
  private let device: DeviceModel
  private let plan: WritePlan
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  /// The step the write was last seen at. A device that is disconnected
  /// during a write reads as offline while the write still runs, and one
  /// that was just verified is in sync a moment before the flows say so:
  /// the rows then stay where they were.
  @State private var lastProgress: WriteProgress?

  init(device: DeviceModel, plan: WritePlan) {
    self.device = device
    self.plan = plan
  }

  var body: some View {
    let question = Self.overdueQuestion(in: root.window)
    WriteSheetBody(
      model: WriteSheetModel.current(
        plan: plan, on: device, in: root, lastProgress: lastProgress, locale: locale),
      question: question.map { root.flows.alertText(for: $0, locale: locale) },
      answer: { button in Task { await Self.answer(button.action, in: root) } },
      done: { Self.close(device.id, plan, in: root.window) }
    )
    .onChange(of: device.state, initial: true) { _, state in
      if case .writing(let progress) = state { lastProgress = progress }
    }
  }

  /// The question about quitting under an overdue write, while it is
  /// asked (`WindowState.quitUnderWrite`), whatever alerts wait in line.
  /// The flows take it back when the write ends.
  static func overdueQuestion(in window: WindowState) -> AlertRoute? {
    window.quitUnderWrite.map { .quit(.writeOverdue(unsaved: $0)) }
  }

  /// A button of that question: it is answered, so no longer asked, and
  /// the flows do what the button says.
  static func answer(_ action: AlertAction, in root: AppRoot) async {
    guard let question = overdueQuestion(in: root.window) else { return }
    root.window.quitUnderWrite = nil
    await root.flows.resolve(action, on: nil, alert: question)
  }

  /// Done: closes the write sheet of this write, and no other sheet.
  static func close(_ serial: String, _ plan: WritePlan, in window: WindowState) {
    guard window.sheet == .writing(serial: serial, plan) else { return }
    window.sheet = nil
  }
}

extension WriteSheetModel {
  /// The sheet of the write of `plan` on `device` from what the models
  /// hold now.
  ///
  /// It is done when the flows' last write names this device, and never
  /// because the device is no longer being written: a write that failed
  /// ends that way too. Done, the passes are those of the plan that ran,
  /// the reading is that of the fan whose page shows, and the backups are
  /// the ones this write stored.
  @MainActor static func current(
    plan: WritePlan, on device: DeviceModel, in root: AppRoot, lastProgress: WriteProgress?,
    locale: Locale
  ) -> WriteSheetModel {
    let written = written(root.flows.written, on: device.id)
    var progress = lastProgress
    if case .writing(let now) = device.state { progress = now }
    var fan: Int?
    if let route = root.window.route, route.serial == device.id, case .fan(let shown) = route.page {
      fan = shown
    }
    var model = shown(
      plan: written?.plan ?? plan, progress: progress, saved: written?.backups,
      changedLighting: written?.changedLighting ?? false,
      label: root.model.labels.label(for: device.id), saveDelay: device.saveDelay, fan: fan,
      // A reading that is no longer arriving is not what the fan reports now.
      live: device.liveIsStale ? nil : device.live, locale: locale,
      timeZone: root.environment.timeZone)
    // The sheet covers the page's banner: "Written and verified" is said
    // of a simulated device, and the sheet says so itself.
    if root.environment.isSimulated { model.paragraphs.append(DemoCopy.banner) }
    return model
  }

  /// The flows' last write when it is the write of the device `serial`:
  /// what makes that device's sheet done. A write of another device does
  /// not.
  static func written(_ last: FlowController.Written?, on serial: String)
    -> FlowController.Written?
  {
    last.flatMap { $0.serial == serial ? $0 : nil }
  }

  /// The sheet while `plan` runs, or, with `saved`, once it was written
  /// and verified: `saved` are the backups that write stored, newest
  /// first, and `nil` until then.
  ///
  /// Done, the text adds what `fan` reports in `live`, when there is a fan
  /// page showing and a reading, and the backups by their dates, oldest
  /// first, as many as were stored. `saveDelay` is the pause before each
  /// save, which the row names and the bar fills over.
  /// `changedLighting`: the write changed the lighting, and the sheet says,
  /// after its first paragraph, that the app cannot see the LEDs.
  static func shown(
    plan: WritePlan, progress: WriteProgress?, saved: [Backup]?, changedLighting: Bool = false,
    label: String?, saveDelay: Duration = AppEnvironment.defaultSaveDelay, fan: Int?,
    live: StatusReport?, locale: Locale, timeZone: TimeZone
  ) -> WriteSheetModel {
    var model = make(
      plan: plan, progress: progress, done: saved != nil, label: label, saveDelay: saveDelay,
      changedLighting: changedLighting)
    guard let saved else { return model }
    if let fan, let live, let reports = nowReports(fan: fan, live: live, locale: locale),
      !model.paragraphs.isEmpty
    {
      model.paragraphs[0] += " " + reports
    }
    let titles = saved.reversed().map {
      BackupActions.title(of: $0, locale: locale, timeZone: timeZone)
    }
    if let backups = backupsSaved(titles, plan: plan) { model.paragraphs.append(backups) }
    return model
  }
}

/// The sheet as drawn, from a model: title and text, a bar for each pass,
/// the six rows, and Done once the write is.
struct WriteSheetBody: View {
  /// The row of the fixed pause before the save.
  nonisolated static let waitingRow = 3
  private nonisolated static let sidePadding: CGFloat = 24

  private let model: WriteSheetModel
  private let question: AlertText?
  private let answer: (AlertText.Button) -> Void
  private let done: () -> Void
  @Environment(\.accessibilitySettings) private var settings
  @FocusState private var doneHasFocus: Bool

  /// `question` is asked under the rows, with its buttons, and `answer` is
  /// told which was pressed.
  init(
    model: WriteSheetModel, question: AlertText? = nil,
    answer: @escaping (AlertText.Button) -> Void = { _ in }, done: @escaping () -> Void
  ) {
    self.model = model
    self.question = question
    self.answer = answer
    self.done = done
  }

  /// Whether `pass` is the one that waits before its save.
  nonisolated static func isWaiting(_ pass: WriteSheetModel.Pass, in model: WriteSheetModel)
    -> Bool
  {
    guard !model.isDone, model.rows.indices.contains(waitingRow),
      model.rows[waitingRow].state == .active
    else { return false }
    return pass.fraction > 0 && pass.fraction < 1
  }

  /// How the bar of `pass` is drawn: what is done of it, at once, and,
  /// for the pass that waits before its save, the pause as it passes: one
  /// row's worth more, filled over the pause. With Reduce Motion there is
  /// no pause to draw: the bar shows what is done and nothing moves. The
  /// view draws every bar from this and from nothing else.
  nonisolated static func fill(
    of pass: WriteSheetModel.Pass, in model: WriteSheetModel, settings: DisplayAccommodations
  ) -> PassFill {
    guard isWaiting(pass, in: model), !settings.reduceMotion, !model.rows.isEmpty else {
      return PassFill(pass: pass.id, done: pass.fraction, pause: nil)
    }
    return PassFill(
      pass: pass.id, done: pass.fraction,
      // The model's own pause, which its row names too.
      pause: PassFill.Pause(
        share: 1 / Double(model.rows.count), duration: model.pause / .seconds(1)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading
      bars
        .padding(.top, 14)
      rows
        .padding(.top, 6)
      if let question {
        asked(question)
          .padding(.top, 12)
      }
      if model.isDone {
        HStack {
          Spacer(minLength: 0)
          Button("Done", action: done)
            .keyboardShortcut(.defaultAction)
            .focused($doneHasFocus)
        }
        .padding(.top, 16)
      }
    }
    .padding(.horizontal, Self.sidePadding)
    .padding(.top, 20)
    .padding(.bottom, model.isDone ? 16 : 20)
    // As wide as the review it takes the place of.
    .frame(width: Metrics.reviewSheet)
    .monospacedDigit()
    .defaultFocus($doneHasFocus, true)
  }

  /// A question in the sheet: a line across it, the title, what is known
  /// and not known, and the buttons. Return presses the default one.
  private func asked(_ question: AlertText) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Divider()
      Text(question.title)
        .fontWeight(.semibold)
        .padding(.top, 6)
        .accessibilityAddTraits(.isHeader)
      ForEach(Array(question.paragraphs.enumerated()), id: \.offset) { _, paragraph in
        Text(paragraph)
          .font(Typography.secondary)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: Metrics.gap) {
        Spacer(minLength: 0)
        ForEach(Array(question.buttons.enumerated()), id: \.offset) { index, button in
          Button(button.title) { answer(button) }
            .keyboardShortcut(index == question.defaultButton ? .defaultAction : nil)
        }
      }
      .padding(.top, 6)
    }
  }

  private var heading: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(symbol: model.isDone ? Symbols.clear : Symbols.device)
        .font(.system(size: 18))
        .foregroundStyle(model.isDone ? Theme.clear(settings) : Color.secondary)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text(model.title)
          .font(Typography.title)
          .accessibilityAddTraits(.isHeader)
        ForEach(Array(model.paragraphs.enumerated()), id: \.offset) { _, paragraph in
          Text(paragraph)
            .font(Typography.secondary)
            .foregroundStyle(.secondary)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var bars: some View {
    HStack(alignment: .top, spacing: 12) {
      ForEach(model.passes) { pass in
        VStack(alignment: .leading, spacing: 4) {
          Text(pass.label)
            .font(Typography.caption)
            .foregroundStyle(.secondary)
          PassBar(fill: Self.fill(of: pass, in: model, settings: settings), isDone: model.isDone)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A progress indicator to assistive technology, with what is done
        // of the pass and not how far the pause has run.
        .accessibilityRepresentation {
          ProgressView(pass.label, value: pass.fraction)
        }
      }
    }
  }

  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(model.rows) { row in
        HStack(spacing: Metrics.gap) {
          mark(of: row.state)
            .frame(width: 16)
          Text(row.name)
            .fontWeight(row.state == .active ? .semibold : .regular)
            .foregroundStyle(row.state == .pending ? Color.secondary : Color.primary)
          Spacer(minLength: Metrics.gap)
          if let note = row.note {
            Text(note)
              .font(Typography.caption)
              .foregroundStyle(.secondary)
          }
        }
        .frame(height: Metrics.row)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Spoken.writeRowName(row))
        .accessibilityValue(Spoken.writeRow(row.state))
      }
    }
  }

  /// A shape for each state as well as a colour.
  @ViewBuilder private func mark(of state: WriteSheetModel.RowState) -> some View {
    switch state {
    case .done:
      Image(symbol: Symbols.clear)
        .foregroundStyle(Theme.clear(settings))
    case .active:
      Image(symbol: Symbols.dot)
        .font(.system(size: 9))
        .foregroundStyle(Color.accentColor)
    case .pending:
      Image(symbol: Symbols.ring)
        .font(.system(size: 9))
        .foregroundStyle(.tertiary)
    }
  }
}

/// How one pass's bar is drawn.
struct PassFill: Equatable, Sendable {
  /// The pause before the save, as the bar draws it passing.
  struct Pause: Equatable, Sendable {
    /// The share of the bar it fills, after what is done.
    var share: Double
    /// How long it takes to fill, in seconds.
    var duration: TimeInterval
  }

  /// The pass, by its place in the plan.
  var pass: Int
  /// The share of the bar that is done, shown at once.
  var done: Double
  var pause: Pause?
}

/// The pauses the bars are drawing as they pass, each reported by the view
/// that fills it: a bar that draws none reports none.
struct PausesDrawnKey: PreferenceKey {
  static let defaultValue: [PassFill] = []

  static func reduce(value: inout [PassFill], nextValue: () -> [PassFill]) {
    value += nextValue()
  }
}

/// The bar of one pass: a track, what is done of it, and, while the pass
/// waits before its save, the pause as it passes.
private struct PassBar: View {
  let fill: PassFill
  let isDone: Bool
  @Environment(\.accessibilitySettings) private var settings

  var body: some View {
    let outline = Theme.outlineWidth(for: .neutral, settings)
    let tint = isDone ? Theme.clear(settings) : Color.accentColor
    Capsule()
      .fill(Color(nsColor: .quaternarySystemFill))
      .overlay(alignment: .leading) {
        GeometryReader { proxy in
          HStack(spacing: 0) {
            // What is done is shown the moment it is, never on its way.
            Rectangle()
              .fill(tint)
              .frame(width: proxy.size.width * min(max(fill.done, 0), 1))
            if let pause = fill.pause {
              PauseFill(fill: fill, pause: pause, width: proxy.size.width * pause.share, tint: tint)
            }
          }
        }
        .clipShape(Capsule())
      }
      .overlay {
        if outline > 0 {
          Capsule().strokeBorder(.primary, lineWidth: outline)
        }
      }
      .frame(height: 4)
      .accessibilityHidden(true)
  }
}

/// The part of a bar that fills while the pass waits: from nothing to
/// `width` over the pause, from the moment it is there. It goes when the
/// pause is over, and what is done has then taken its place.
private struct PauseFill: View {
  let fill: PassFill
  let pause: PassFill.Pause
  let width: CGFloat
  let tint: Color
  @State private var isFull = false

  var body: some View {
    Rectangle()
      .fill(tint)
      .frame(width: isFull ? width : 0)
      .preference(key: PausesDrawnKey.self, value: [fill])
      .onAppear {
        withAnimation(.linear(duration: pause.duration)) { isFull = true }
      }
  }
}
