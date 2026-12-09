import QuadroAppCore
import SwiftUI

/// A switch bound to one flag of a draft, as a form row. It takes the
/// keyboard when `WindowState.pendingFocus` names its field.
public struct DraftToggle: View {
  private let field: FieldID
  private let device: DeviceModel
  private let label: String
  private let hint: String
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  public init(_ field: FieldID, device: DeviceModel, label: String, hint: String) {
    self.field = field
    self.device = device
    self.label = label
    self.hint = hint
  }

  public var body: some View {
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: FieldPresentation.suppressesMarkers(for: field, proven: root.model.proven),
      hint: hint, locale: locale)
    FormRow(label: label, field: field, presentation: shown) {
      Toggle(shown.spokenLabel, isOn: isOn)
        .labelsHidden()
        .toggleStyle(.switch)
        .disabled(!shown.isEditable)
        .takesPendingFocus(for: field, isEditable: shown.isEditable)
        .accessibilityLabel(shown.spokenLabel)
        .accessibilityValue(shown.spokenValue)
        .accessibilityHint(shown.spokenHint)
    }
  }

  private var isOn: Binding<Bool> {
    Binding(
      get: { device.draft.value(of: field) == .flag(true) },
      set: { isOn in
        // A draft that takes no edit now leaves the switch on its value.
        _ = FieldCommit.choose(.flag(isOn), for: field, in: device.draft, window: root.window)
      })
  }
}
