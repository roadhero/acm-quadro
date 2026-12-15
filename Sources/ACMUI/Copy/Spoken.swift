import Foundation
import QuadroAppCore
import QuadroKit

/// What assistive technology reads for fields and rows: units by name, a
/// range as "0 to 100", and never a symbol it would skip or misread.
public enum Spoken {
  /// Appended to the value of a changed field.
  public static let changed = "changed, not yet written"
  /// The label of the marker's button.
  public static let unprovenMarker = "Not yet confirmed. Show details."

  public static func label(_ field: FieldID) -> String {
    FieldLabels.label(field)
  }

  /// The same, with a zone's settings called what its effect calls them:
  /// "Zone 1 speed" where the effect of zone 1 in `content` has a speed.
  public static func label(_ field: FieldID, in content: DraftContent?) -> String {
    FieldLabels.label(field, in: content)
  }

  /// The field's unit by name: "percent", "degrees Celsius". `nil` for a
  /// field without one.
  public static func unit(_ field: FieldID) -> String? {
    Wording.spokenUnit(of: field)
  }

  /// "95 percent", "33.5 degrees Celsius", "On", "Follows Fan 1", a name.
  /// Empty for a field the content does not have.
  public static func value(of field: FieldID, in content: DraftContent, locale: Locale) -> String {
    switch content.value(of: field) {
    case .number(let raw):
      Wording(locale: locale, isSpoken: true, content: content).value(raw, of: field)
    case .flag(let isOn): isOn ? "On" : "Off"
    case .mode(let mode): FieldLabels.mode(mode)
    case .source(let source): FieldLabels.source(source)
    case .text(let name): name
    case .effect(let kind): FieldLabels.effect(kind)
    case .lightSource(let source): FieldLabels.lightSource(source)
    case nil: ""
    }
  }

  /// "Minimum power, 95 percent".
  public static func field(_ field: FieldID, in content: DraftContent, locale: Locale) -> String {
    let value = value(of: field, in: content, locale: locale)
    return value.isEmpty ? label(field) : "\(label(field)), \(value)"
  }

  /// The issue's caption at `field`, as the field's accessibility hint.
  public static func hint(
    _ issue: DraftIssue, in content: DraftContent, locale: Locale, at field: FieldID? = nil
  ) -> String {
    IssueCopy.caption(
      issue, in: content, wording: Wording(locale: locale, isSpoken: true), at: field)
  }

  /// "Fan 1, Front intake, 4 unwritten changes, warning". The selection
  /// ("Current page") is the system's to add.
  public static func sidebarRow(_ row: SidebarModel.Row) -> String {
    var parts = [row.title]
    if !row.name.isEmpty, row.name != row.title { parts.append(row.name) }
    if let changes = SubtitleCopy.changes(row.changeCount) { parts.append(changes) }
    switch row.issue {
    case .blocked: parts.append("blocked")
    case .warning: parts.append("warning")
    case .clear, .neutral, nil: break
    }
    return parts.joined(separator: ", ")
  }

  /// A sentence with its tone in words, for a row or a banner whose tone is
  /// shown by symbol and colour only: "Warning: " before a warning, as a
  /// caption has it. The other tones are in the sentence's own words
  /// ("Cannot write: …", "Offline."). Nothing stays nothing.
  public static func toned(_ sentence: String, _ tone: Tone) -> String {
    guard tone == .warning, !sentence.isEmpty else { return sentence }
    return "Warning: \(sentence)"
  }

  /// A status row's head and text as one sentence with its tone: "Warning:
  /// Save not confirmed. The device reports these settings."
  public static func statusRow(head: String, text: String, tone: Tone) -> String {
    toned([head, text].filter { !$0.isEmpty }.joined(separator: " "), tone)
  }

  /// How far a row of the write sheet is, beside its name.
  public static func writeRow(_ state: WriteSheetModel.RowState) -> String {
    switch state {
    case .pending: "Not started"
    case .active: "In progress"
    case .done: "Done"
    }
  }

  /// A row of the write sheet by its name with its note: "Backing up,
  /// automatic backup".
  public static func writeRowName(_ row: WriteSheetModel.Row) -> String {
    row.note.map { "\(row.name), \($0)" } ?? row.name
  }
}
