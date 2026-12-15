import Foundation
import Observation
import QuadroAppCore
import QuadroKit

/// Storing what was typed or stepped into a field.
public enum FieldCommit {
  public enum Outcome: Equatable {
    /// The draft holds what it held: the text is what the field showed, or
    /// it reads as the value already stored.
    case unchanged
    case stored
    /// The text is empty, or the field is not one the draft edits. Nothing
    /// changed, and the field shows the draft's value again.
    case restored
    /// Text that is no number here, a number with finer decimals than the
    /// field takes, or one the field cannot hold. Nothing changed; the
    /// sentence says so, and the field shows the draft's value again.
    case refused(String)
    /// A name the device cannot store. Nothing changed, and the field
    /// keeps the text.
    case nameRefused(String)
    /// The draft takes no edit now. Nothing changed, and the field keeps
    /// the text for when it does.
    case notStored(String)
  }

  static let notStoredWhileWriting = "Not entered: the device is being written."
  static let notStoredWhileDisconnected = "Not entered: the device is not connected."
  /// A read that fails locks the draft as a write does; no write is running.
  static let notStoredWhileUnreadable = "Not entered: the device could not be read."

  /// Stores the text of a field in the draft.
  ///
  /// Text that is exactly what the field shows is not an edit, so a value
  /// the display rounds is never rewritten by leaving its field, and
  /// neither is a name the device holds with spaces around it. Empty text
  /// restores the shown value of a number. A name is stored without the
  /// space around it, and a name of spaces is the empty name. Any other text is stored or refused in
  /// words, never rounded: text that is no number in the locale, a number
  /// with more decimals than the field shows, a number outside what the
  /// field holds. A number outside 0–100 % that the field can hold is
  /// stored: the draft then has an issue that blocks writing, and nothing
  /// is clamped. Calling this again with the same text changes nothing more.
  @MainActor public static func commit(
    _ text: String, to field: FieldID, in draft: Draft, locale: Locale
  ) -> Outcome {
    guard let shown = draft.text(for: field, locale: locale), !draft.isReadOnly(field) else {
      return .restored
    }
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text != shown, typed != shown else { return .unchanged }
    let content = draft.content
    if let format = content.map({ $0.format(of: field) }) ?? field.format {
      do {
        let raw = try format.parse(typed, locale: locale)
        // An LED past the strip's last, or a zone of none or of more than
        // the strip can have, is not entered: the field says what it takes.
        if let strip = stripRange(of: field), !strip.contains(raw) {
          return .refused(refusal(of: typed, for: field, locale: locale, in: content))
        }
      } catch {
        switch error {
        case .empty: return .restored
        case .notANumber:
          return .refused("“\(quoted(typed))” is not a number. The value was not changed.")
        case .belowField, .aboveField:
          return .refused(refusal(of: typed, for: field, locale: locale, in: content))
        }
      }
      guard decimals(of: typed, locale: locale) <= format.fractionDigits else {
        return .refused(precisionRefusal(for: field, locale: locale, in: content))
      }
    }

    let before = draft.content
    do {
      try draft.commit(text: typed, for: field, locale: locale)
    } catch {
      switch error {
      case .locked:
        return .notStored(notStoredWhileWriting)
      case .name(let nameError):
        return NameInput.refusal(for: nameError, name: typed).map(Outcome.nameRefused) ?? .restored
      // Checked above, or not raised for a field that has text.
      case .parse, .noDevice, .wrongKind, .followsLeader, .wrongShape, .notEditable,
        .carriedWhole:
        return .restored
      }
    }
    return draft.content == before ? .unchanged : .stored
  }

  /// Stores the value of a switch or a pop-up button. `.restored` when the
  /// draft takes no such edit now: the control shows the draft's value again.
  @MainActor public static func set(
    _ value: FieldValue, for field: FieldID, in draft: Draft
  ) -> Outcome {
    let before = draft.content
    do {
      try draft.set(value, for: field)
    } catch {
      return .restored
    }
    return draft.content == before ? .unchanged : .stored
  }

  /// A switch was flipped or a menu entry chosen. What was typed into a
  /// text field is stored first, as it came first for the person; a number
  /// refused there is said in the status row and does not stop the choice.
  @MainActor public static func choose(
    _ value: FieldValue, for field: FieldID, in draft: Draft, window: WindowState
  ) -> Outcome {
    window.commitPendingEdit()
    return set(value, for: field, in: draft)
  }

  /// One step of an arrow key or a stepper, as part of the run of steps
  /// that `Draft.endCoalescing()` ends: a run is one undo step.
  @MainActor public static func step(
    _ field: FieldID, in draft: Draft, by step: Int, up: Bool
  ) -> Outcome {
    guard case .number(let raw) = draft.value(of: field),
      let format = draft.content.map({ $0.format(of: field) }) ?? field.format
    else {
      return .restored
    }
    var next = stepped(from: raw, by: step, up: up, format: format)
    // Back on the text the device's value shows: that value, not a rounded
    // one beside it, so stepping away and back is no change. Only where
    // the device's number is of the same kind: in a place whose meaning is
    // the effect's, another effect's number is not this one's.
    if case .number(let held) = draft.device?.value(of: field),
      draft.device?.format(of: field) == format, format.displaysSame(next, held)
    {
      next = held
    }
    guard next != raw else { return .unchanged }
    do {
      try draft.set(.number(next), for: field, coalescing: true)
    } catch {
      return .restored
    }
    return .stored
  }

  /// The raw value one step from `raw`.
  ///
  /// The step starts from the value as it is shown: 19.89 % is shown as
  /// "20", and a step up gives 21 %. The result is held inside what the
  /// field takes when typed and nowhere else: 120 % is a value the draft
  /// blocks, not one that is clamped. A step that would show the same text, at the end of
  /// the range, leaves the stored value alone.
  ///
  /// A field shown on another scale than the stored one, a byte as a
  /// percentage or a hue in degrees, has several stored values for one
  /// shown number. Its step is counted in what is shown: it goes to the
  /// stored value of the next number, from any of them.
  public static func stepped(from raw: Int, by step: Int, up: Bool, format: FieldFormat) -> Int {
    if format.scale != .decimal { return steppedAsShown(from: raw, by: step, up: up, format: format) }
    let shown = shownValue(of: raw, format: format)
    let moved = up ? shown + step : shown - step
    // Held inside the values the field takes when typed, as a point moved
    // on the chart is: no step reaches a value the field's own message
    // calls out of range.
    let limits = shownRange(of: format)
    let next = min(max(moved, limits.lowerBound), limits.upperBound)
    // A value stored beyond them, which a device may have, is left as it
    // is by a step further out.
    if up ? next < raw : next > raw { return raw }
    return format.displaysSame(next, raw) ? raw : next
  }

  private static func steppedAsShown(
    from raw: Int, by step: Int, up: Bool, format: FieldFormat
  ) -> Int {
    // What is shown is a whole number without a separator in any locale.
    let plain = Locale(identifier: "en_US_POSIX")
    guard let shown = Int(format.string(raw, locale: plain)),
      let next = try? format.parse(String(up ? shown + step : shown - step), locale: plain),
      format.rawRange.contains(next)
    else { return raw }
    return format.displaysSame(next, raw) ? raw : next
  }

  /// The step of the arrow keys and the stepper, in raw units: 1 % for a
  /// power, 0.1 °C for a temperature, 0.05 °C for a sensor offset, 100 rpm
  /// for the chart speed, and one raw unit for the controller's values.
  /// `nil` for a field without a number.
  public static func defaultStep(for field: FieldID) -> Int? {
    switch field {
    case .sensorOffset: 5
    case .sensorName: nil
    // One stored unit for every lighting number.
    case .strip, .light: field.format == nil ? nil : 1
    case .fan(_, let fanField):
      switch fanField {
      case .name, .mode, .source, .holdMinPower, .startBoost: nil
      case .presetPower, .curveOutput, .minPower, .maxPower, .fallbackPower: 100
      case .targetTemperature, .startupTemperature, .curveTemperature: 10
      case .p, .i, .d, .resetTime, .hysteresis: 1
      case .chartMaxRPM: 100
      }
    }
  }

  /// "400 °C is out of range: enter −327.6 to 327.6 °C. The value was not changed."
  static func refusal(
    of text: String, for field: FieldID, locale: Locale, in content: DraftContent? = nil
  ) -> String {
    var typed = ShownNumber.signed(quoted(text))
    if let unit = FieldLabels.unit(field, in: content) { typed = ShownNumber.with(typed, unit) }
    guard let format = content.map({ $0.format(of: field) }) ?? field.format else {
      return "\(typed) is out of range. The value was not changed."
    }
    let range = Wording(locale: locale, content: content)
      .range(takenRange(of: field, format), of: field)
    return "\(typed) is out of range: enter \(range). The value was not changed."
  }

  /// "Minimum power takes whole percent. The value was not changed.", "Startup
  /// temperature takes one decimal (0.1 °C). The value was not changed.": what a
  /// number with finer decimals than the field shows is refused with.
  static func precisionRefusal(
    for field: FieldID, locale: Locale, in content: DraftContent? = nil
  ) -> String {
    precision(
      of: field, label: FieldLabels.label(field, in: content), locale: locale, in: content)
      + " The value was not changed."
  }

  /// "Minimum power takes whole percent.", "Startup temperature takes one
  /// decimal (0.1 °C).": the decimals a number of `field`'s kind takes, for
  /// a control called `label`.
  static func precision(
    of field: FieldID, label: String, locale: Locale, in content: DraftContent? = nil
  ) -> String {
    let unit = FieldLabels.unit(field, in: content)
    guard let format = content.map({ $0.format(of: field) }) ?? field.format,
      format.fractionDigits > 0
    else {
      let whole = unit.map { $0 == "%" ? "percent" : $0 } ?? "numbers"
      return "\(label) takes whole \(whole)."
    }
    let count = format.fractionDigits == 1 ? "one decimal" : "two decimals"
    let smallest = format.string(rawPerShownStep(format), locale: locale)
    let step = unit.map { ShownNumber.with(smallest, $0) } ?? smallest
    return "\(label) takes \(count) (\(step))."
  }

  // MARK: - Private

  /// What was typed, as a sentence quotes it: without the space around it,
  /// a space for each line break a paste brought, and no more than its
  /// first 20 characters.
  private static func quoted(_ text: String) -> String {
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      .split(omittingEmptySubsequences: false) { character in
        character.unicodeScalars.contains(where: NameInput.isLineBreak)
      }
      .joined(separator: " ")
    return typed.count > 20 ? typed.prefix(20) + "…" : typed
  }

  /// The decimals of a number as typed, zeros at its end not counted:
  /// "20.0" has none.
  static func decimals(of number: String, locale: Locale) -> Int {
    let parts = number.components(separatedBy: locale.decimalSeparator ?? ".")
    guard parts.count == 2 else { return 0 }
    return parts[1].reversed().drop { $0 == "0" }.count
  }

  /// Raw units in the last digit the field shows.
  private static func rawPerShownStep(_ format: FieldFormat) -> Int {
    var rawPerStep = format.rawPerUnit
    for _ in 0..<format.fractionDigits { rawPerStep /= 10 }
    return max(rawPerStep, 1)
  }

  /// `raw` as the field shows it, rounded half away from zero like
  /// `FieldFormat.string`.
  private static func shownValue(of raw: Int, format: FieldFormat) -> Int {
    let rawPerStep = rawPerShownStep(format)
    let steps = (abs(raw) + rawPerStep / 2) / rawPerStep
    return (raw < 0 ? -steps : steps) * rawPerStep
  }

  /// The field's raw range, cut to the values that are whole in the digits
  /// the field shows: −327.68…327.67 °C is given as −327.6 to 327.6 °C, so
  /// neither bound is a number the field would refuse.
  /// The raw values an LED field takes, by the strip's most, 90, and not
  /// by what a byte holds: the first LED is 1 to 90 as shown, and a zone
  /// has 1 to 90. `nil` for every other field, which takes what it holds.
  static func stripRange(of field: FieldID) -> ClosedRange<Int>? {
    switch field {
    case .light(_, .firstLED): 0...(Lighting.ledLimit - 1)
    case .light(_, .ledCount): 1...Lighting.ledLimit
    case .fan, .sensorOffset, .sensorName, .strip, .light: nil
    }
  }

  /// The raw values a refusal names for `field`.
  static func takenRange(of field: FieldID, _ format: FieldFormat) -> ClosedRange<Int> {
    stripRange(of: field) ?? shownRange(of: format)
  }

  static func shownRange(of format: FieldFormat) -> ClosedRange<Int> {
    let rawPerStep = rawPerShownStep(format)
    // Integer division rounds toward zero, which is into the range at both ends.
    let lower = format.rawRange.lowerBound / rawPerStep * rawPerStep
    let upper = format.rawRange.upperBound / rawPerStep * rawPerStep
    return lower...upper
  }
}

/// The editing state of one text field: the text being typed, and what the
/// draft and the window are told of it.
///
/// The view is a shell around this: it forwards focus, typing, Return,
/// Escape, the arrow keys and the stepper, and shows `buffer` while
/// `isEditing`. Every decision is here.
@MainActor @Observable final class FieldEditor {
  /// What an event acts on. The window keeps the context of the moment the
  /// field took the focus, so a commit it asks for later goes to the field
  /// the text was typed for.
  struct Context {
    var field: FieldID
    var draft: Draft
    var window: WindowState
    var locale: Locale
    /// Whether the device is connected now. Asked at each commit: the
    /// window keeps the context of an earlier moment.
    var isAttached: @MainActor () -> Bool
    /// Whether the last read of the device failed, so that its draft takes
    /// no edit until a read succeeds. Asked at each commit, like
    /// `isAttached`.
    var isUnreadable: @MainActor () -> Bool = { false }
    var announce: @MainActor (String) -> Void
  }

  /// What a step came from. A run of steps is of one of them.
  enum StepSource { case key, stepper }

  /// The field holds an editing session: it has the keyboard, or it lost
  /// it with typed text the draft could not take and keeps that text. It
  /// keeps such text only for as long as it is the field the window asks:
  /// text the window does not know of would be shown and never entered.
  private(set) var isEditing = false
  /// The text of the field while it is edited.
  private(set) var buffer = ""
  /// Counts the times the field took the focus or `buffer` was given
  /// another text than the typed one. The view selects the whole text then.
  private(set) var replacements = 0
  /// Counts the typed changes that were not taken as typed. The field
  /// itself holds what was typed; the view reads this to put back `buffer`.
  private(set) var refusals = 0

  /// What the field showed when `buffer` was last the draft's text. Text
  /// that differs from it was typed.
  @ObservationIgnored private var base = ""
  @ObservationIgnored private var token: WindowState.EditToken?
  /// Whether the field has the keyboard, as far as it was told.
  @ObservationIgnored private var hasKeyboard = false
  /// The refusal this field put in the status row, while it may still be there.
  @ObservationIgnored private var raised: PageNotice?
  /// The text as the field held it when a typed change was last refused,
  /// while the field may still show it: what the next refusal is new
  /// against. `nil` once a change was taken whole.
  @ObservationIgnored private var refusedFrom: String?
  /// What the open run of steps came from.
  @ObservationIgnored private var runSource: StepSource?
  /// The times a commit was asked for, by Return, a step, the loss of the
  /// keyboard or the window.
  @ObservationIgnored private(set) var commitRequests = 0

  init() {}

  /// Whether the field holds text that is not in the draft.
  var hasTypedText: Bool { isEditing && buffer != base }

  /// The field took the focus. A field that still holds a session keeps
  /// its text, and is the one the window asks again.
  func focus(_ context: Context) {
    hasKeyboard = true
    guard !isEditing else {
      if !isRegistered(context) { register(context) }
      return
    }
    isEditing = true
    buffer = text(context)
    base = buffer
    replacements += 1
    register(context)
  }

  /// The person changed the text. A name is filtered as it is typed.
  func type(_ text: String, _ context: Context) {
    defer { context.window.noteTyping() }
    focus(context)
    // The text the field holds already, handed back as it takes the
    // keyboard: nothing was typed, so what is said under it stays.
    guard text != buffer else { return }
    guard context.field.format == nil else {
      take(text, context)
      return
    }
    let (filtered, refusal) = NameInput.filter(old: buffer, new: text)
    if let refusal {
      context.window.popover = .nameError(context.field, refusal)
      // In a burst of keys the field still shows what was refused when the
      // next key arrives, and that key's text is refused for it again.
      // Said is only what is new against the text last refused from: a
      // sentence said again with every key would cut itself off.
      // The very text that was refused before comes again only once the
      // field was given the name back and the key was pressed anew: that
      // is said in full.
      var said: String? = refusal
      if let refusedFrom, refusedFrom != text {
        said = NameInput.filter(old: refusedFrom, new: text).refusal
      }
      if let said { context.announce(said) }
      refusedFrom = text
      refusals += 1
    } else {
      refusedFrom = nil
      closeNameError(context)
    }
    take(filtered, context)
  }

  /// Return, or the window before it navigates, runs a command or opens a
  /// sheet. Text that was not typed is never written: a field that was only
  /// visited leaves the draft alone, whatever the draft has become since.
  /// Text the draft cannot take now, or a name it cannot store, stays in
  /// the field; any other refused text gives way to the draft's.
  @discardableResult func commit(_ context: Context) -> FieldCommit.Outcome {
    defer { context.window.noteTyping() }
    commitRequests += 1
    guard hasTypedText else {
      if isEditing { show(text(context)) }
      return .unchanged
    }
    // Why the draft takes no edit is the device's to say: its draft is
    // locked by a write and by a read that failed alike.
    let outcome: FieldCommit.Outcome =
      if !context.isAttached() {
        .notStored(FieldCommit.notStoredWhileDisconnected)
      } else if context.isUnreadable() {
        .notStored(FieldCommit.notStoredWhileUnreadable)
      } else {
        FieldCommit.commit(buffer, to: context.field, in: context.draft, locale: context.locale)
      }
    switch outcome {
    case .refused(let sentence):
      raise(sentence, context, ofTypedValue: true)
      show(text(context))
    case .nameRefused(let sentence), .notStored(let sentence):
      raise(sentence, context)
    case .stored:
      // What this field said of text it could not store is no longer so.
      dismissRefusal(context)
      show(text(context))
    case .unchanged, .restored:
      show(text(context))
    }
    return outcome
  }

  /// Escape: the draft's text again.
  func cancel(_ context: Context) {
    defer { context.window.noteTyping() }
    guard isEditing else { return }
    closeNameError(context)
    show(text(context))
  }

  /// The field lost the keyboard. Its text is committed; text the draft
  /// could not take stays in the field, which then stays the one the
  /// window asks. When the next field has registered already, nothing
  /// would ask for that text again: the field shows the draft's.
  func blur(_ context: Context) {
    hasKeyboard = false
    guard isEditing else { return }
    let outcome = commit(context)
    endRun(context)
    closeNameError(context)
    switch outcome {
    case .nameRefused, .notStored:
      if !isRegistered(context) { giveUp(context) }
    case .unchanged, .stored, .restored, .refused: end(context)
    }
  }

  /// The field left the screen: as `blur`, and it holds nothing after it.
  func disappear(_ context: Context) {
    blur(context)
    end(context)
  }

  /// An arrow key or the stepper. Typed text is stored first, and text
  /// that is refused stops the step. A step from another source than the
  /// one before starts a new run, so a key whose release was lost and a
  /// click on the stepper are two undo steps.
  @discardableResult func step(
    up: Bool, by step: Int, from source: StepSource, _ context: Context
  ) -> FieldCommit.Outcome {
    defer { context.window.noteTyping() }
    if hasTypedText {
      let typed = commit(context)
      switch typed {
      case .refused, .nameRefused, .notStored: return typed
      case .unchanged, .stored, .restored: break
      }
    } else {
      // Another field's typed text is stored first. What that commit says
      // in the status row stays there.
      context.window.commitPendingEdit()
    }
    if source != runSource { context.draft.endCoalescing() }
    runSource = source
    let outcome = FieldCommit.step(context.field, in: context.draft, by: step, up: up)
    if outcome == .stored { dismissRefusal(context) }
    if isEditing { show(text(context)) }
    return outcome
  }

  /// The key or the mouse button was released: the next step starts a new
  /// undo step.
  func endRun(_ context: Context) {
    context.draft.endCoalescing()
    runSource = nil
  }

  /// The draft's text changed under the field: an undo, a revert, a read.
  /// A field without typed text follows it; typed text stays.
  func draftChanged(_ context: Context) {
    defer { context.window.noteTyping() }
    guard isEditing else { return }
    let shown = text(context)
    guard shown != base else { return }
    if buffer == base {
      show(shown)
    } else {
      base = shown
    }
  }

  // MARK: - Private

  private func text(_ context: Context) -> String {
    context.draft.text(for: context.field, locale: context.locale) ?? ""
  }

  /// Makes `text`, the draft's, the text of the field.
  private func show(_ text: String) {
    base = text
    guard buffer != text else { return }
    buffer = text
    replacements += 1
  }

  private func take(_ typed: String, _ context: Context) {
    guard typed != buffer else { return }
    buffer = typed
    // The person has read the refusal and is typing again.
    dismissRefusal(context)
  }

  private func end(_ context: Context) {
    isEditing = false
    if let token { context.window.unregisterEdit(token) }
    token = nil
  }

  private func isRegistered(_ context: Context) -> Bool {
    token.map(context.window.isRegistered) ?? false
  }

  private func register(_ context: Context) {
    token = context.window.registerEdit(
      commit: { [weak self] in _ = self?.commit(context) },
      hasTypedText: { [weak self] in self?.hasTypedText ?? false },
      displaced: { [weak self] in self?.displaced(context) })
  }

  /// The window asks another field, or none. The field that has the
  /// keyboard hears of losing it next and commits then; one that kept text
  /// without the keyboard has nobody left to enter it.
  private func displaced(_ context: Context) {
    guard isEditing, !hasKeyboard else { return }
    giveUp(context)
  }

  /// Ends a session whose text is not entered: the draft's text again.
  /// What was said of the text stays in the status row.
  private func giveUp(_ context: Context) {
    show(text(context))
    end(context)
  }

  /// `ofTypedValue` for a value that was typed and not taken: the row heads
  /// it "Not accepted.". A name or a field that takes nothing now says its
  /// own "was not entered".
  private func raise(_ sentence: String, _ context: Context, ofTypedValue: Bool = false) {
    let notice = PageNotice.refused(sentence, ofTypedValue: ofTypedValue)
    context.window.notice = notice
    raised = notice
  }

  /// Takes away the refusal this field raised, if it is still the one in
  /// the status row. A refusal of another field or of the page is not this
  /// field's to dismiss.
  private func dismissRefusal(_ context: Context) {
    if let raised, context.window.notice == raised { context.window.notice = nil }
    raised = nil
  }

  private func closeNameError(_ context: Context) {
    if case .nameError(context.field, _) = context.window.popover { context.window.popover = nil }
  }
}
