import QuadroAppCore
import SwiftUI

/// A pop-up button bound to one field of a draft: a source sensor, or the
/// fan to follow. It takes the keyboard when `WindowState.pendingFocus`
/// names its field.
struct DraftPicker: View {
  /// One entry of the menu. A disabled one is shown and cannot be chosen;
  /// its title says why.
  struct Option: Equatable {
    var value: FieldValue
    var title: String
    var isEnabled = true
  }

  enum Style { case row, inline }

  private let field: FieldID
  private let device: DeviceModel
  private let label: String
  private let hint: String
  private let options: [Option]
  private let style: Style
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings

  init(
    _ field: FieldID, device: DeviceModel, label: String, hint: String = "",
    options: [Option], style: Style = .row
  ) {
    self.field = field
    self.device = device
    self.label = label
    self.hint = hint
    self.options = options
    self.style = style
  }

  var body: some View {
    let shown = FieldPresentation.make(
      field, draft: device.draft, isAttached: device.isAttached, proven: root.model.proven,
      suppressMarkers: FieldPresentation.suppressesMarkers(for: field, proven: root.model.proven),
      hint: hint, locale: locale)
    switch style {
    case .row:
      FormRow(label: label, field: field, presentation: shown) { picker(shown) }
    case .inline:
      HStack(spacing: Metrics.gap) {
        ChangedDot(isChanged: shown.isChanged)
        FieldLabel(label: label, unproven: shown.showsUnproven ? field : nil)
        picker(shown)
      }
    }
  }

  private func picker(_ shown: FieldPresentation) -> some View {
    let entries = Self.entries(
      options, current: device.draft.value(of: field),
      currentTitle: device.draft.content.map { Spoken.value(of: field, in: $0, locale: locale) }
        ?? "")
    let spokenLabel = Self.spokenLabel(label, of: shown)
    return HuggingUpTo(width: Metrics.pickerMaxWidth) {
      // The title is what the button is called; a label on top of it would
      // be said twice.
      Picker(spokenLabel, selection: selection(entries)) {
        ForEach(Array(entries.enumerated()), id: \.offset) { index, option in
          Text(option.title)
            .tag(Optional(index))
            .disabled(!option.isEnabled)
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
    }
    .overlay {
      if shown.isInvalid {
        RoundedRectangle(cornerRadius: 5)
          .strokeBorder(Theme.blocked(settings), lineWidth: 1)
          .allowsHitTesting(false)
      }
    }
    .disabled(!shown.isEditable)
    .takesPendingFocus(for: field, isEditable: shown.isEditable)
    .accessibilityValue(shown.spokenValue)
    .accessibilityHint(Self.spokenHint(of: shown, systemSpeaksValue: Self.systemSpeaksValue))
  }

  /// Whether the system speaks the value a menu picker is given. macOS 26
  /// speaks the selected entry as the menu shows it instead, whatever the
  /// value (seen on 26.7.2), so what the value adds is lost there.
  nonisolated static var systemSpeaksValue: Bool {
    if #available(macOS 27, *) { true } else { false }
  }

  /// What the button is given as its hint. Where the system does not speak
  /// the given value, the hint begins with what that value adds to the
  /// entry's title, that the setting is changed and not yet written:
  /// "Changed, not yet written. Blocked: choose another fan."
  nonisolated static func spokenHint(of shown: FieldPresentation, systemSpeaksValue: Bool)
    -> String
  {
    guard shown.isChanged, !systemSpeaksValue else { return shown.spokenHint }
    let changed = Spoken.changed.prefix(1).uppercased() + Spoken.changed.dropFirst() + "."
    return shown.spokenHint.isEmpty ? changed : "\(changed) \(shown.spokenHint)"
  }

  /// What the button is called: the label it is shown with, as the person
  /// reads it beside the button ("Use settings of", which is the mode
  /// field), else the field's own.
  nonisolated static func spokenLabel(_ label: String, of shown: FieldPresentation) -> String {
    label.isEmpty ? shown.spokenLabel : label
  }

  /// The entries of the menu: `options`, and before them the draft's value
  /// when it is none of them, shown and not to be chosen. So a value the
  /// app does not offer is neither hidden nor replaced by opening the menu.
  nonisolated static func entries(
    _ options: [Option], current: FieldValue?, currentTitle: String
  ) -> [Option] {
    guard let current, !options.contains(where: { $0.value == current }) else { return options }
    return [Option(value: current, title: currentTitle, isEnabled: false)] + options
  }

  /// The entry that is the draft's value; `nil` before the first read.
  nonisolated static func selected(_ entries: [Option], current: FieldValue?) -> Int? {
    entries.firstIndex { $0.value == current }
  }

  private func selection(_ entries: [Option]) -> Binding<Int?> {
    Binding(
      get: { Self.selected(entries, current: device.draft.value(of: field)) },
      set: { index in
        // A draft that takes no edit now leaves the menu on its value.
        _ = Self.choose(index, of: entries, for: field, in: device.draft, window: root.window)
      })
  }

  /// Makes the entry at `index` the draft's value. `nil`, and nothing
  /// happens, for an entry that is disabled or that the menu does not have.
  @MainActor static func choose(
    _ index: Int?, of entries: [Option], for field: FieldID, in draft: Draft, window: WindowState
  ) -> FieldCommit.Outcome? {
    guard let index, entries.indices.contains(index), entries[index].isEnabled else { return nil }
    return FieldCommit.choose(entries[index].value, for: field, in: draft, window: window)
  }
}

/// Gives its one view the width it asks for, up to `width` and to what is
/// offered: a pop-up button as wide as its entry, which a long entry does
/// not push past the limit.
private struct HuggingUpTo: Layout {
  let width: CGFloat

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: Subviews, cache: inout Void
  ) -> CGSize {
    guard let subview = subviews.first else { return .zero }
    let capped = capped(proposal, for: subview)
    let size = subview.sizeThatFits(capped)
    // A view that asks for more than it was offered is held to the offer.
    return CGSize(width: min(size.width, capped.width ?? size.width), height: size.height)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void
  ) {
    guard let subview = subviews.first else { return }
    subview.place(
      at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
  }

  private func capped(_ proposal: ProposedViewSize, for subview: LayoutSubview) -> ProposedViewSize
  {
    let ideal = subview.sizeThatFits(.unspecified).width
    let offered = proposal.width ?? .infinity
    return ProposedViewSize(width: min(ideal, width, offered), height: proposal.height)
  }
}
