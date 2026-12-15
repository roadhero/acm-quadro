import QuadroAppCore
import SwiftUI

/// A text field bound to one field of a draft: a number with its stepper
/// and unit, or a name.
///
/// The view is a shell. What it shows is `FieldPresentation`; what typing,
/// Return, Escape, the arrow keys, the stepper and losing the focus do is
/// `FieldEditor`.
///
/// The field takes the keyboard when `WindowState.pendingFocus` names it.
/// Its page scrolls to it, by the field as the view's id, and clears the
/// request.
///
/// A name that is not entered as typed is said under the field
/// (`PopoverRoute.nameError`), drawn in the window so that the field keeps
/// the keyboard. A view above with `fieldCalloutHost()` draws it, over
/// everything below the field. Without such a view the field draws it in
/// place, where the views after the field's container cover it.
///
/// As a `cell` the field asks `EnvironmentValues.cellNavigation` to move to
/// a neighbouring cell: on ↑, ↓ and Return, and on ← and → when the caret
/// stands at that edge of the text with nothing selected. It commits its
/// text first and does not ask when that text was refused.
/// Where a cell of a table asks to go.
public enum CellMove: Equatable, Sendable { case up, down, left, right, submit }

/// How a table moves the editing from one of its cells to a neighbour.
public struct CellNavigation {
  /// Moves, and says whether it did: `false` leaves the key to the field.
  public var move: @MainActor (CellMove) -> Bool

  public init(move: @escaping @MainActor (CellMove) -> Bool) {
    self.move = move
  }
}

extension EnvironmentValues {
  /// Set by a table for the `cell` fields inside it; `nil` outside a
  /// table. A field of another style never calls it.
  @Entry public var cellNavigation: CellNavigation?
}

public struct DraftField: View {
  /// `row` is a whole form row with label, caption, changed dot and marker.
  /// `inline` is label, field, stepper and unit on one line; an empty label
  /// shows none. `cell` is the text field alone, without a stepper, and
  /// leaves the arrow keys to the table it stands in. `control` is the
  /// field with its stepper and unit and nothing else: no label, no changed
  /// dot and no marker, for a table that shows those itself or not at all.
  public enum Style { case row, inline, cell, control }

  private let field: FieldID
  private let device: DeviceModel
  private let label: String
  private let unit: String?
  private let hint: String
  private let prompt: String?
  private let step: Int?
  private let width: CGFloat
  private let style: Style

  /// `unit` and `step` default to the field's own (`FieldLabels.unit`,
  /// `FieldCommit.defaultStep`); an empty unit shows none. The default
  /// width is `Metrics.numberField`, which a public default cannot name; a
  /// name field left at it is as wide as a name of 23 characters.
  ///
  /// `prompt` is what an empty field shows in place of its text; without
  /// one that is the label, which is also what the field is called.
  public init(
    _ field: FieldID, device: DeviceModel, label: String, unit: String? = nil, hint: String = "",
    prompt: String? = nil, step: Int? = nil, width: CGFloat = 64, style: Style = .row
  ) {
    self.field = field
    self.device = device
    self.label = label
    self.unit = unit
    self.hint = hint
    self.prompt = prompt
    self.step = step
    self.width = width
    self.style = style
  }

  public var body: some View {
    // The editing state belongs to one field: another field in the same
    // place starts with a state of its own.
    DraftFieldBody(
      field: field, device: device, label: label,
      unit: unit ?? FieldLabels.unit(field, in: device.draft.content) ?? "",
      hint: hint, prompt: prompt, step: step ?? FieldCommit.defaultStep(for: field),
      width: Self.width(width, of: field), style: style
    )
    .id(field)
  }

  /// From the edge of a `cell` to its text, on either side. A table insets
  /// the text of its other cells by the same, so a number stands where it
  /// stood when its cell takes the field.
  nonisolated static let cellInset: CGFloat = 6

  nonisolated static func width(_ width: CGFloat, of field: FieldID) -> CGFloat {
    field.format == nil && width == Metrics.numberField ? Metrics.textField : width
  }
}

/// The look of a `cell` around its plain text field: bare text at rest, so
/// a table of them reads as a table; with the keyboard, the field's fill
/// and the focus ring. An invalid value is in the blocked colour.
private struct CellFace: ViewModifier {
  let isFocused: FocusState<Bool>.Binding
  let isInvalid: Bool
  @Environment(\.accessibilitySettings) private var settings

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 5)
    let isFocused = isFocused.wrappedValue
    content
      .foregroundStyle(isInvalid ? AnyShapeStyle(Theme.blocked(settings)) : AnyShapeStyle(.primary))
      .padding(.horizontal, DraftField.cellInset)
      .frame(height: FormRowMetrics.line)
      .background {
        if isFocused { shape.fill(Color(nsColor: .textBackgroundColor)) }
      }
      .overlay {
        if isFocused {
          shape.strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
            .allowsHitTesting(false)
        }
      }
  }
}

/// Whether a field's binding is taking a typed change right now. Not view
/// state: nothing is drawn from it.
@MainActor private final class Taking {
  var isOn = false
}

private struct DraftFieldBody: View {
  let field: FieldID
  let device: DeviceModel
  let label: String
  let unit: String
  let hint: String
  let prompt: String?
  let step: Int?
  let width: CGFloat
  let style: DraftField.Style

  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.hasFieldCalloutHost) private var hasCalloutHost
  @Environment(\.cellNavigation) private var cellNavigation
  @State private var editor = FieldEditor()
  /// What the text field itself holds while it is edited. It is the
  /// editor's text, except for the moment after a typed change the editor
  /// did not take as typed: the field has to be given another text than
  /// the one it reported to drop what was typed into it.
  @State private var typed = ""
  @State private var taking = Taking()
  @State private var selection: TextSelection?
  @FocusState private var isFocused: Bool

  private var context: FieldEditor.Context {
    FieldEditor.Context(
      field: field, draft: device.draft, window: root.window, locale: locale,
      isAttached: { [device] in device.isAttached },
      isUnreadable: { [device] in
        if case .unreadable = device.state { true } else { false }
      }, announce: root.environment.announce)
  }

  var body: some View {
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: FieldPresentation.suppressesMarkers(for: field, proven: root.model.proven),
      hint: hint, locale: locale)
    Group {
      switch style {
      case .row:
        FormRow(label: label, field: field, presentation: shown) { cluster(shown) }
      case .inline:
        HStack(spacing: Metrics.gap) {
          ChangedDot(isChanged: shown.isChanged)
          FieldLabel(label: label, unproven: shown.showsUnproven ? field : nil)
          cluster(shown)
        }
      case .cell:
        textField(shown)
      case .control:
        cluster(shown)
      }
    }
    // Drawn in place, the name refusal hangs over what follows the field in
    // the same container.
    .zIndex(nameRefusal == nil ? 0 : 1)
    .onChange(of: shown.text) { editor.draftChanged(context) }
    .onDisappear { editor.disappear(context) }
  }

  /// The field with its stepper and unit.
  private func cluster(_ shown: FieldPresentation) -> some View {
    HStack(spacing: 3) {
      textField(shown)
      if let step {
        Stepper(
          shown.spokenLabel,
          onIncrement: { editor.step(up: true, by: step, from: .stepper, context) },
          onDecrement: { editor.step(up: false, by: step, from: .stepper, context) },
          // The press ends the run before it, the release its own.
          onEditingChanged: { _ in editor.endRun(context) }
        )
        // Its title is what it is called; a label on top is said twice.
        .labelsHidden()
        .disabled(!shown.isEditable)
        .accessibilityValue(shown.spokenValue)
      }
      if !unit.isEmpty {
        Text(unit)
          .foregroundStyle(.secondary)
          .padding(.leading, 5)
          .frame(minWidth: Self.unitSlot, alignment: .leading)
          // The field speaks its unit by name.
          .accessibilityHidden(true)
      }
    }
    // One line, whatever height the system gives its stepper.
    .frame(height: FormRowMetrics.line)
  }

  /// Wide enough for "rpm", so the fields of a group end on one line.
  private static let unitSlot: CGFloat = 32

  /// The text field in the look of its style, which a field keeps for as
  /// long as it is there.
  @ViewBuilder private func textField(_ shown: FieldPresentation) -> some View {
    if style == .cell {
      textField(
        shown, style: .plain,
        face: CellFace(isFocused: $isFocused, isInvalid: shown.isInvalid))
    } else {
      textField(shown, style: .roundedBorder, face: EmptyModifier())
    }
  }

  private func textField(
    _ shown: FieldPresentation, style look: some TextFieldStyle, face: some ViewModifier
  ) -> some View {
    TextField(
      shown.spokenLabel, text: text(shown), selection: $selection,
      prompt: prompt.map { Text(verbatim: $0) }
    )
      .textFieldStyle(look)
      .modifier(face)
      .labelsHidden()
      .multilineTextAlignment(field.format == nil ? .leading : .trailing)
      .frame(width: width)
      .focused($isFocused)
      .onChange(of: isFocused) { _, isFocused in
        if isFocused {
          editor.focus(context)
          typed = editor.buffer
        } else {
          editor.blur(context)
        }
      }
      .onChange(of: root.window.pendingFocus, initial: true) { _, target in
        if target == .field(field), shown.isEditable { isFocused = true }
      }
      .onChange(of: editor.buffer) { follow() }
      .onChange(of: editor.replacements) { selectAll() }
      .onSubmit {
        if style == .cell { _ = move(.submit) } else { editor.commit(context) }
      }
      .onExitCommand { editor.cancel(context) }
      .onKeyPress(keys: [.upArrow, .downArrow], phases: .all) { press in
        arrowKey(press)
      }
      .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
        sidewaysKey(press)
      }
      .disabled(!shown.isEditable)
      .overlay {
        // A cell says an invalid value in its text's colour, not in a border.
        if (shown.isInvalid && style != .cell) || nameRefusal != nil {
          RoundedRectangle(cornerRadius: 5)
            .strokeBorder(Theme.blocked(settings), lineWidth: 1)
            .allowsHitTesting(false)
        }
      }
      .anchorPreference(key: FieldCalloutKey.self, value: .bounds) { bounds in
        nameRefusal.map { [FieldCallout(sentence: $0, anchor: bounds)] } ?? []
      }
      .overlay(alignment: .topLeading) {
        if let nameRefusal, !hasCalloutHost {
          NameRefusal(sentence: nameRefusal)
            .offset(y: FormRowMetrics.line + NameRefusal.gap)
        }
      }
      .accessibilityLabel(shown.spokenLabel)
      .accessibilityValue(editor.hasTypedText ? editor.buffer : shown.spokenValue)
      .accessibilityHint(shown.spokenHint)
  }

  /// The draft's text, and while the field is edited the text typed into it.
  private func text(_ shown: FieldPresentation) -> Binding<String> {
    Binding(
      get: { editor.isEditing ? typed : shown.text },
      set: { text in
        typed = text
        do {
          taking.isOn = true
          defer { taking.isOn = false }
          editor.type(text, context)
        }
        // Where the editor made another text of it, `typed` follows once
        // the key is dealt with: the field is only rewritten when its
        // text changes between two updates. The view cannot be left to
        // notice by itself. After an update in the middle of the key it
        // runs no other until something else changes. In every mode of
        // the run loop: a refused character must not stay in the field
        // for as long as a menu or a panel tracks.
        if editor.buffer != text {
          RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { follow() } }
        }
      })
  }

  /// Gives the field the editor's text, but never while a typed change is
  /// being taken. Changing the editor's text lets the view run what it
  /// still owes for the key before, in the middle of this one, when the
  /// editor's text is an older one than the field's. Left in `typed`, it
  /// is written back over the next key, which is then lost.
  private func follow() {
    guard !taking.isOn else { return }
    typed = editor.buffer
  }

  /// ↑ and ↓ step the value. A key that is held is one run, and so one undo
  /// step; pressing it again starts the next. In a cell they go to the row
  /// above or below.
  private func arrowKey(_ press: KeyPress) -> KeyPress.Result {
    if style == .cell {
      guard press.phase != .up else { return .ignored }
      return move(press.key == .upArrow ? .up : .down)
    }
    guard let step else { return .ignored }
    if press.phase == .up {
      editor.endRun(context)
      return .handled
    }
    if press.phase == .down { editor.endRun(context) }
    editor.step(up: press.key == .upArrow, by: step, from: .key, context)
    return .handled
  }

  /// ← and → leave a cell only from a caret at that edge of its text;
  /// anywhere else they move the caret.
  private func sidewaysKey(_ press: KeyPress) -> KeyPress.Result {
    guard style == .cell, cellNavigation != nil,
      case .selection(let range) = selection?.indices, range.isEmpty
    else { return .ignored }
    let isLeft = press.key == .leftArrow
    let text = editor.isEditing ? typed : editor.buffer
    guard isLeft ? range.lowerBound <= text.startIndex : range.lowerBound >= text.endIndex else {
      return .ignored
    }
    return move(isLeft ? .left : .right)
  }

  /// Commits the cell's text and asks the table to move. Text that was
  /// refused keeps the editing where it is.
  private func move(_ move: CellMove) -> KeyPress.Result {
    switch editor.commit(context) {
    case .refused, .nameRefused, .notStored: return .handled
    case .unchanged, .stored, .restored: break
    }
    guard let cellNavigation else { return .ignored }
    return cellNavigation.move(move) ? .handled : .ignored
  }

  private func selectAll() {
    guard editor.isEditing else { return }
    let text = editor.buffer
    selection = TextSelection(range: text.startIndex..<text.endIndex)
  }

  /// The sentence of a name that was not entered as typed, while it is shown.
  private var nameRefusal: String? {
    if case .nameError(field, let sentence) = root.window.popover { sentence } else { nil }
  }
}
