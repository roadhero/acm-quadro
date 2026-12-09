import QuadroAppCore
import QuadroKit
import SwiftUI

/// One labelled row of a form: the changed dot, the label with the marker
/// of a setting that is not yet confirmed, the control at the trailing
/// edge, on the label's line, and a caption under both.
struct FormRow<Control: View>: View {
  private let label: String
  private let caption: String
  private let tone: Tone
  private let isChanged: Bool
  private let unproven: FieldID?
  private let control: Control
  @Environment(\.accessibilitySettings) private var settings

  /// `unproven` is the field whose marker the label carries; `nil` for none.
  init(
    label: String, caption: String = "", tone: Tone = .neutral, isChanged: Bool = false,
    unproven: FieldID? = nil, @ViewBuilder control: () -> Control
  ) {
    self.label = label
    self.caption = caption
    self.tone = tone
    self.isChanged = isChanged
    self.unproven = unproven
    self.control = control()
  }

  /// A row for `field` as `presentation` shows it.
  init(
    label: String, field: FieldID, presentation: FieldPresentation,
    @ViewBuilder control: () -> Control
  ) {
    self.init(
      label: label, caption: presentation.caption, tone: presentation.tone,
      isChanged: presentation.isChanged, unproven: presentation.showsUnproven ? field : nil,
      control: control)
  }

  var body: some View {
    HStack(alignment: .top, spacing: Metrics.gap) {
      ChangedDot(isChanged: isChanged)
        .frame(height: FormRowMetrics.line)
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: Metrics.gap) {
          FieldLabel(label: label, unproven: unproven)
            .frame(height: FormRowMetrics.line)
          Spacer(minLength: Metrics.gap)
          control
            .frame(minHeight: FormRowMetrics.line)
        }
        // Under the label and the control, at the row's width: a caption
        // wraps only when the whole row is too narrow for it, not at the
        // control's column.
        if !caption.isEmpty {
          Text(caption)
            .font(Typography.caption)
            .foregroundStyle(Theme.color(for: tone, settings))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    .padding(.horizontal, FormRowMetrics.horizontalPadding)
    // With a one-line caption the row is `Metrics.formRow` high.
    .padding(.vertical, Metrics.formRowVerticalPadding)
    .frame(maxWidth: .infinity, minHeight: Metrics.formRow, alignment: .leading)
  }
}

enum FormRowMetrics {
  /// The height of the label's line, which is a text field's: the dot, the
  /// label and the control share its centre.
  static let line: CGFloat = 24
  static let horizontalPadding: CGFloat = 12
}

/// A field's label, with the marker when the field is not yet confirmed.
struct FieldLabel: View {
  let label: String
  let unproven: FieldID?

  var body: some View {
    HStack(spacing: 0) {
      if !label.isEmpty {
        Text(label)
          .lineLimit(1)
          // The control beside it speaks the label.
          .accessibilityHidden(true)
      }
      if let unproven {
        FieldMarker(field: unproven)
      }
    }
  }
}

extension View {
  /// Makes the control of `field` the one its page scrolls to, by the field
  /// as the view's id, and the one that takes the keyboard when
  /// `WindowState.pendingFocus` names the field. For a control that is no
  /// text field: a menu, a switch. The system lets the keyboard reach
  /// those only with its keyboard navigation on; without it the control is
  /// not asked, since a request it cannot take lands on the next text
  /// field instead, and the keyboard stays where it was. The page brings
  /// the control into view and clears the request either way.
  ///
  /// `isEditable` is whether the control takes input now. One that does
  /// not is not asked either: it cannot take the keyboard, and a request
  /// it cannot take is passed on to the next field.
  func takesPendingFocus(for field: FieldID, isEditable: Bool = true) -> some View {
    modifier(PendingFocus(field: field, isEditable: isEditable))
  }
}

struct PendingFocus: ViewModifier {
  let field: FieldID
  var isEditable = true
  @Environment(AppRoot.self) private var root
  @Environment(\.isEnabled) private var isEnabled
  @FocusState private var isFocused: Bool

  /// Whether a control that is no text field is asked to take the
  /// keyboard: only where the keyboard reaches such controls, and only
  /// one that takes input now.
  nonisolated static func asks(keyboardNavigation: Bool, takesInput: Bool) -> Bool {
    keyboardNavigation && takesInput
  }

  func body(content: Content) -> some View {
    content
      .focused($isFocused)
      .onChange(of: root.window.pendingFocus, initial: true) { _, target in
        if target == .field(field),
          Self.asks(
            keyboardNavigation: root.environment.isFullKeyboardAccessEnabled(),
            takesInput: isEditable && isEnabled)
        {
          isFocused = true
        }
      }
      .id(field)
  }
}

/// The marker of one field and the popover that says why it is there.
struct FieldMarker: View {
  let field: FieldID
  @Environment(AppRoot.self) private var root

  var body: some View {
    UnprovenMarker(setting: Spoken.label(field)) {
      root.window.popover = isShown ? nil : .unproven(field)
    }
    .rootedPopover(isPresented: shown, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 2) {
        Text(ProvenSummary.markerTitle)
          .fontWeight(.semibold)
        Text(ProvenSummary.detail(for: field, registry: root.model.proven, mode: mode))
      }
      .font(Typography.secondary)
      .fixedSize(horizontal: false, vertical: true)
      .padding(12)
      .frame(width: Metrics.unprovenPopover, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  }

  private var isShown: Bool { root.window.popover == .unproven(field) }

  /// The mode of the field's fan in the draft of the device whose page
  /// shows: what the device does with a setting is not observed in every
  /// mode.
  private var mode: FanMode? {
    guard case .fan(let fan, _) = field,
      let device = root.window.route.flatMap({ root.model.device(serial: $0.serial) }),
      case .mode(let mode) = device.draft.value(of: .fan(fan, .mode))
    else { return nil }
    return mode
  }

  /// Closing the popover clears the route only while it is still this one.
  private var shown: Binding<Bool> {
    Binding(
      get: { isShown },
      set: { show in
        if show {
          root.window.popover = .unproven(field)
        } else if isShown {
          root.window.popover = nil
        }
      })
  }
}
