import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// What the person has entered into Auto Setup: the shape and the four
/// numbers, as text.
struct AutoSetupForm: Equatable, Sendable {
  /// One number of the form.
  enum Field: CaseIterable, Sendable {
    case minTemperature, maxTemperature, startOutput, endOutput

    var label: String {
      switch self {
      case .minTemperature: "Minimum temperature"
      case .maxTemperature: "Maximum temperature"
      // The curve's output is the controller's, as in the table's header
      // and the points' own labels; "output" alone could be the fan's power.
      case .startOutput: "Curve start controller output"
      case .endOutput: "Curve end controller output"
      }
    }

    var isTemperature: Bool { self == .minTemperature || self == .maxTemperature }

    /// The curve field whose format, unit and limits the number has.
    func curveField(fan: Int) -> FieldID {
      switch self {
      case .minTemperature: .fan(fan, .curveTemperature(point: CurveCell.points.lowerBound))
      case .maxTemperature: .fan(fan, .curveTemperature(point: CurveCell.points.upperBound))
      case .startOutput: .fan(fan, .curveOutput(point: CurveCell.points.lowerBound))
      case .endOutput: .fan(fan, .curveOutput(point: CurveCell.points.upperBound))
      }
    }

    var format: FieldFormat { isTemperature ? .temperature : .percent }
  }

  /// The text of one number, and the value that text was made from. Text
  /// that is still what `base` shows stands for `base` itself: a value the
  /// display rounds is not rounded by leaving its field alone.
  struct Entry: Equatable, Sendable {
    var text: String
    var base: Int
  }

  /// A number of the form that is none Auto Setup can take.
  enum Problem: Error, Equatable, Sendable {
    case notANumber(Field)
    /// More decimals than a curve point shows: refused, as every field
    /// refuses it, and never rounded.
    case tooPrecise(Field)
    /// Outside what a curve point can hold.
    case outsideField(Field)
  }

  /// −1 (gentle) … 0 (a straight line) … +1 (aggressive).
  var slider: Double
  var minTemperature: Entry
  var maxTemperature: Entry
  var startOutput: Entry
  var endOutput: Entry

  /// A straight line between the first and the last point of `curve`: what
  /// the popover opens with.
  static func prefilled(from curve: Curve, locale: Locale) -> AutoSetupForm {
    func entry(_ raw: Int?, _ format: FieldFormat) -> Entry {
      let raw = raw ?? 0
      return Entry(text: format.string(raw, locale: locale), base: raw)
    }
    return AutoSetupForm(
      slider: 0,
      minTemperature: entry(curve.temperatures.first, .temperature),
      maxTemperature: entry(curve.temperatures.last, .temperature),
      startOutput: entry(curve.outputs.first, .percent),
      endOutput: entry(curve.outputs.last, .percent))
  }

  subscript(field: Field) -> Entry {
    get {
      switch field {
      case .minTemperature: minTemperature
      case .maxTemperature: maxTemperature
      case .startOutput: startOutput
      case .endOutput: endOutput
      }
    }
    set {
      switch field {
      case .minTemperature: minTemperature = newValue
      case .maxTemperature: maxTemperature = newValue
      case .startOutput: startOutput = newValue
      case .endOutput: endOutput = newValue
      }
    }
  }

  /// The form as the input of `CurveAutoSetup.generate`, or the first of
  /// its numbers, in the order of the fields, that is none.
  func input(locale: Locale) -> Result<AutoSetupInput, Problem> {
    var values: [Field: Int] = [:]
    for field in Field.allCases {
      let format = field.format
      let typed = self[field].text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard typed != format.string(self[field].base, locale: locale) else {
        values[field] = self[field].base
        continue
      }
      do {
        values[field] = try format.parse(typed, locale: locale)
      } catch {
        switch error {
        case .empty, .notANumber: return .failure(.notANumber(field))
        case .belowField, .aboveField: return .failure(.outsideField(field))
        }
      }
      // The check every field of a draft makes of what is typed into it.
      guard FieldCommit.decimals(of: typed, locale: locale) <= format.fractionDigits else {
        return .failure(.tooPrecise(field))
      }
    }
    return .success(
      AutoSetupInput(
        shape: CurveShape(slider: slider), minTemperature: values[.minTemperature] ?? 0,
        maxTemperature: values[.maxTemperature] ?? 0, minPower: values[.startOutput] ?? 0,
        maxPower: values[.endOutput] ?? 0))
  }
}

/// The fixed words of Auto Setup and the sentences it builds.
enum AutoSetupCopy {
  static let title = "Auto Setup"
  static let shape = "Curve shape"
  static let gentle = "Gentle"
  static let aggressive = "Aggressive"
  static let cancel = "Cancel"
  static let fill = "Fill 16 Points"
  /// The chart draws the preview dashed.
  static let preview = "The dashed line previews the 16 points."

  /// Why the form cannot be applied.
  static func sentence(for rejection: AutoSetupRejection, fan: Int, locale: Locale) -> String {
    switch rejection {
    case .temperatureRangeEmpty:
      return "Minimum temperature must be below maximum temperature."
    case .powerRangeInverted:
      return "Curve start controller output must not exceed curve end controller output."
    case .powerOutOfRange:
      return "Controller outputs must be from 0 to 100\u{00A0}%."
    case .temperatureOutOfField:
      // The limits a field's own refusal gives.
      let field = AutoSetupForm.Field.minTemperature.curveField(fan: fan)
      let holds = Wording(locale: locale).range(
        FieldCommit.shownRange(of: .temperature), of: field)
      return "Temperatures must be from \(holds)."
    }
  }

  static func sentence(for problem: AutoSetupForm.Problem, fan: Int, locale: Locale) -> String {
    switch problem {
    case .notANumber(let field):
      return "\(field.label) needs a number."
    case .tooPrecise(let field):
      // "Minimum temperature takes one decimal (0.1 °C).", as a field of
      // the draft says it.
      return FieldCommit.precision(
        of: field.curveField(fan: fan), label: field.label, locale: locale)
    case .outsideField(let field):
      return sentence(
        for: field.isTemperature ? .temperatureOutOfField : .powerOutOfRange, fan: fan,
        locale: locale)
    }
  }

  /// "Startup temperature becomes 27.1 °C.", the value Fill 16 Points
  /// stores with a start output of 0 %; with any other start output,
  /// "Startup temperature stays 20.0 °C.", the value it leaves alone.
  static func startup(becomes value: Int?, current: Int, fan: Int, locale: Locale) -> String {
    let wording = Wording(locale: locale)
    let field = FieldID.fan(fan, .startupTemperature)
    if let value { return "Startup temperature becomes \(wording.value(value, of: field))." }
    return "Startup temperature stays \(wording.value(current, of: field))."
  }

  /// What the slider is at, spoken: "Straight line", "Gentle, 40 percent".
  static func spokenShape(slider: Double) -> String {
    let shape = CurveShape(slider: slider)
    guard shape.exponentHundredths > CurveShape.exponentRange.lowerBound else {
      return "Straight line"
    }
    let percent = Int((abs(shape.slider) * 100).rounded())
    return "\(shape.bend == .fastStart ? aggressive : gentle), \(percent) percent"
  }
}

/// What Auto Setup would do with its form as it stands.
struct AutoSetupState: Equatable, Sendable {
  /// The curve and startup temperature the form generates; `nil` while the
  /// form cannot be applied.
  var result: AutoSetupResult?
  /// Fill 16 Points also stores the startup temperature: the start output
  /// is 0 %.
  var setsStartup: Bool
  /// The preview and what becomes of the startup temperature, or why the
  /// form cannot be applied.
  var message: String
  var messageTone: Tone
  /// The warning the draft would carry once filled: a curve that reaches
  /// 0 % with nothing to hold the fan above it.
  var canStop: String?

  var canApply: Bool { result != nil }
  /// Why the form cannot be applied, to be said to someone who does not
  /// see the line turn red; `nil` while it can.
  var announcement: String? { messageTone == .blocked && !message.isEmpty ? message : nil }
  /// The curve for the chart to preview.
  var preview: Curve? { result?.curve }

  static let unavailable = AutoSetupState(
    result: nil, setsStartup: false, message: "", messageTone: .neutral, canStop: nil)

  /// `status` is the device's latest report, which the rules read.
  static func make(
    _ form: AutoSetupForm, fan: Int, in content: DraftContent?, status: StatusReport?,
    locale: Locale
  ) -> AutoSetupState {
    guard let content, content.config.fans.indices.contains(fan) else { return unavailable }
    func rejected(_ sentence: String) -> AutoSetupState {
      AutoSetupState(
        result: nil, setsStartup: false, message: sentence, messageTone: .blocked, canStop: nil)
    }

    let input: AutoSetupInput
    switch form.input(locale: locale) {
    case .success(let entered): input = entered
    case .failure(let problem):
      return rejected(AutoSetupCopy.sentence(for: problem, fan: fan, locale: locale))
    }
    let result: AutoSetupResult
    do {
      result = try CurveAutoSetup.generate(input)
    } catch {
      return rejected(AutoSetupCopy.sentence(for: error, fan: fan, locale: locale))
    }

    var state = AutoSetupState(
      result: result, setsStartup: input.minPower == 0, message: "", messageTone: .neutral,
      canStop: nil)
    state.message =
      AutoSetupCopy.preview + " "
      + AutoSetupCopy.startup(
        becomes: state.setsStartup ? result.startupTemperature : nil,
        current: content.config.fans[fan].controller.startupTemperature, fan: fan, locale: locale)

    // What the rules say of the draft once it is filled, not a rule of
    // this popover's own.
    var filled = content
    state.fill(&filled.config, fan: fan)
    // No device to compare with here; only a warning of this fan is looked for.
    let stop = DraftIssues.check(filled, status: status, device: nil).first { issue in
      issue.fan == fan && issue.kind == .rule(.canStop(.curveReachesZero))
    }
    state.canStop = stop.map { IssueCopy.caption($0, in: filled, locale: locale) }
    return state
  }

  /// What Fill 16 Points stores in `config`: the curve, and the startup
  /// temperature when the start output is 0 %.
  func fill(_ config: inout QuadroConfig, fan: Int) {
    guard let result, config.fans.indices.contains(fan) else { return }
    config.fans[fan].controller.curve = result.curve
    if setsStartup { config.fans[fan].controller.startupTemperature = result.startupTemperature }
  }
}

/// What the buttons of Auto Setup do.
@MainActor enum AutoSetupAction {
  /// Fill 16 Points: the curve and, with it, the startup temperature, as
  /// one undo step. `false`, and the popover stays, when nothing was
  /// stored: the form cannot be applied, the device is not connected or a
  /// write is running.
  @discardableResult static func apply(
    _ state: AutoSetupState, fan: Int, device: DeviceModel, window: WindowState
  ) -> Bool {
    guard state.canApply, device.isAttached else { return false }
    do {
      try device.draft.edit(.autoSetup(fan: fan)) { config in state.fill(&config, fan: fan) }
    } catch {
      return false
    }
    close(window)
    return true
  }

  /// Cancel and Escape: the popover goes, the draft is as it was.
  static func cancel(_ window: WindowState) {
    close(window)
  }

  private static func close(_ window: WindowState) {
    if window.popover == .autoSetup { window.popover = nil }
  }
}

/// Fills a curve from a shape and two ranges.
///
/// The view is a shell: what the form generates, what it says and whether
/// it can be applied is `AutoSetupState`. The form is the popover's own
/// and lives as long as the popover shows: each time it opens, it opens
/// from the curve as it is then. The curve to preview is handed to the
/// card, for its chart, as `preview`.
struct AutoSetupPopover: View {
  private let fan: Int
  private let device: DeviceModel
  @Binding private var preview: Curve?
  /// What has been entered; `nil` until something is.
  @State private var entered: AutoSetupForm?

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings

  init(fan: Int, device: DeviceModel, preview: Binding<Curve?>) {
    self.fan = fan
    self.device = device
    _preview = preview
  }

  private static let row: CGFloat = 24

  var body: some View {
    if let content = device.draft.content, content.config.fans.indices.contains(fan) {
      let form =
        entered
        ?? AutoSetupForm.prefilled(
          from: content.config.fans[fan].controller.curve, locale: locale)
      layout(Binding(get: { form }, set: { entered = $0 }), content: content)
    }
  }

  private func layout(_ form: Binding<AutoSetupForm>, content: DraftContent) -> some View {
    let state = AutoSetupState.make(
      form.wrappedValue, fan: fan, in: content, status: device.live, locale: locale)
    return VStack(alignment: .leading, spacing: 6) {
      shape(form)
      Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 4) {
        GridRow {
          entry(.minTemperature, form)
          entry(.maxTemperature, form)
        }
        GridRow {
          entry(.startOutput, form)
          entry(.endOutput, form)
        }
      }
      if let canStop = state.canStop {
        Text(canStop)
          .font(Typography.caption)
          .foregroundStyle(Theme.color(for: .warning, settings))
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(alignment: .center, spacing: Metrics.gap) {
        Text(state.message)
          .font(Typography.caption)
          .foregroundStyle(Theme.color(for: state.messageTone, settings))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        Button(AutoSetupCopy.cancel) { AutoSetupAction.cancel(root.window) }
          .keyboardShortcut(.cancelAction)
        Button(AutoSetupCopy.fill) {
          AutoSetupAction.apply(state, fan: fan, device: device, window: root.window)
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!state.canApply || !device.isAttached || device.draft.isLocked)
      }
      .frame(minHeight: Self.row)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .frame(width: Metrics.autoSetupPopover.width)
    .frame(minHeight: Metrics.autoSetupPopover.height)
    .onExitCommand { AutoSetupAction.cancel(root.window) }
    .onChange(of: state.preview, initial: true) { _, curve in preview = curve }
    .onDisappear { preview = nil }
    .onChange(of: state.announcement) { _, sentence in
      if let sentence { root.environment.announce(sentence) }
    }
  }

  private func shape(_ form: Binding<AutoSetupForm>) -> some View {
    HStack(spacing: Metrics.gap) {
      Text(AutoSetupCopy.title)
        .fontWeight(.semibold)
        .frame(width: 96, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
      Group {
        Text(AutoSetupCopy.shape)
          .font(Typography.secondary)
        Text(AutoSetupCopy.gentle)
          .font(Typography.caption)
          .padding(.leading, Metrics.gap)
      }
      .foregroundStyle(.secondary)
      // The slider says all three.
      .accessibilityHidden(true)
      Slider(value: form.slider, in: -1...1)
        .accessibilityLabel("\(AutoSetupCopy.shape), gentle to aggressive")
        .accessibilityValue(AutoSetupCopy.spokenShape(slider: form.wrappedValue.slider))
      Text(AutoSetupCopy.aggressive)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
    .frame(height: Self.row)
  }

  private func entry(
    _ field: AutoSetupForm.Field, _ form: Binding<AutoSetupForm>
  ) -> some View {
    let curveField = field.curveField(fan: fan)
    let unit = FieldLabels.unit(curveField) ?? ""
    return HStack(spacing: Metrics.gap) {
      Text(field.label)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The field beside it speaks the label.
        .accessibilityHidden(true)
      TextField(field.label, text: form[field].text)
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .frame(width: Metrics.shortField)
        .accessibilityLabel(field.label)
        .accessibilityValue("\(form.wrappedValue[field].text) \(Spoken.unit(curveField) ?? "")")
      Text(unit)
        .foregroundStyle(.secondary)
        .frame(width: 20, alignment: .leading)
        .accessibilityHidden(true)
    }
    .frame(height: Self.row)
  }
}
