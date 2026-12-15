import Foundation
import QuadroAppCore
import QuadroKit

/// How one field is shown and spoken.
///
/// Read-only and locked are two states. A read-only field is a follower's
/// copy of a setting of its leader: it says where the value comes from. A
/// locked field cannot be edited for now, because a write is running or the
/// device is not connected: it keeps the caption it has, and the status row
/// says why editing is paused.
public struct FieldPresentation: Equatable {
  /// What the field shows: `Draft.text(for:locale:)`, empty for a field
  /// without text.
  public var text: String
  public var isChanged: Bool
  public var isReadOnly: Bool
  public var isLocked: Bool
  public var showsUnproven: Bool
  /// An issue that blocks writing stands at the field.
  public var isInvalid: Bool
  /// The line under the field: its foremost issue, else where a read-only
  /// value comes from, else the hint.
  public var caption: String
  public var tone: Tone
  public var spokenLabel: String
  public var spokenValue: String
  public var spokenHint: String

  /// Whether the control takes input.
  public var isEditable: Bool { !isReadOnly && !isLocked }

  @MainActor public static func make(
    _ field: FieldID, draft: Draft, isAttached: Bool, proven: ProvenRegistry,
    suppressMarkers: Bool, hint: String, locale: Locale
  ) -> FieldPresentation {
    // A value a follower takes from its leader was changed on the leader.
    let isChanged = draft.changes.contains { $0.field == field && !$0.isDerived }
    let isReadOnly = draft.isReadOnly(field)
    let issues = foremost(draft.issues(for: field), at: field)

    var caption = hint
    var spokenHint = hint
    var tone = Tone.neutral
    if let issue = issues.first, let content = draft.content {
      caption = IssueCopy.caption(issue, in: content, locale: locale, at: field)
      spokenHint = Spoken.hint(issue, in: content, locale: locale, at: field)
      tone = issue.severity == .block ? .blocked : .warning
    } else if isReadOnly, let leader = leader(of: field, in: draft) {
      caption = "From \(FieldLabels.fan(leader))."
      spokenHint = caption
    }

    var spokenValue = draft.content.map { Spoken.value(of: field, in: $0, locale: locale) } ?? ""
    if isChanged {
      spokenValue = spokenValue.isEmpty ? Spoken.changed : "\(spokenValue), \(Spoken.changed)"
    }

    return FieldPresentation(
      text: draft.text(for: field, locale: locale) ?? "",
      isChanged: isChanged,
      isReadOnly: isReadOnly,
      isLocked: draft.isLocked || !isAttached,
      showsUnproven: !suppressMarkers
        && (!proven.isProven(field, in: draft.content) || behaviourUnobserved(field, in: draft)),
      isInvalid: issues.contains { $0.severity == .block },
      caption: caption,
      tone: tone,
      // A zone's setting by what its effect calls it, "Zone 1 speed", not
      // by its place.
      spokenLabel: Spoken.label(field, in: draft.content),
      spokenValue: spokenValue,
      spokenHint: spokenHint)
  }

  /// Whether the fields of `field`'s channel carry no marker: on a channel
  /// whose settings are mostly unproven, one sentence lists the proven ones
  /// instead (`ProvenSummary.mostUnverified`).
  public static func suppressesMarkers(for field: FieldID, proven: ProvenRegistry) -> Bool {
    guard case .fan(let fan, _) = field,
      case .mostUnverified = ProvenSummary.make(fan: fan, registry: proven)
    else { return false }
    return true
  }

  /// The issues at `field`, the one to show first: a block before a
  /// warning, then the field's own fan's before a follower's that stands
  /// here because the follower takes the setting from this fan, then in the
  /// order of the status row.
  private static func foremost(_ issues: [DraftIssue], at field: FieldID) -> [DraftIssue] {
    let ranked = IssueCopy.ranked(issues)
    func isOwn(_ issue: DraftIssue) -> Bool {
      guard case .fan(let fan, _) = field, let issueFan = issue.fan else { return true }
      return issueFan == fan
    }
    return [Finding.Severity.block, .warning].flatMap { severity in
      let ofSeverity = ranked.filter { $0.severity == severity }
      return ofSeverity.filter(isOwn) + ofSeverity.filter { !isOwn($0) }
    }
  }

  /// Whether what the device does with `field` is not observed in the mode
  /// its fan has in the draft (`ProvenSummary.behaviourUnobserved`).
  @MainActor private static func behaviourUnobserved(_ field: FieldID, in draft: Draft) -> Bool {
    guard case .fan(let fan, let setting) = field,
      case .mode(let mode) = draft.value(of: .fan(fan, .mode))
    else { return false }
    return ProvenSummary.behaviourUnobserved(setting, in: mode)
  }

  /// The fan a read-only field takes its value from.
  @MainActor private static func leader(of field: FieldID, in draft: Draft) -> Int? {
    guard case .fan(let fan, _) = field,
      case .mode(.follow(let leader)) = draft.value(of: .fan(fan, .mode))
    else { return nil }
    return leader
  }
}
