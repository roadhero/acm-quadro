import Foundation
import QuadroAppCore
import QuadroKit

/// What is announced to assistive technology, and when: `nil` is nothing.
///
/// Announced are the stages of a write, how it ended, a block or a warning
/// when it appears, and a curve point that was stopped at its neighbour.
/// Readings are not: they change with every report, and nothing here words
/// one.
public enum AnnouncementPlanner {
  /// "Pass 1 of 2, settings. Waiting before saving, step 4 of 6, fixed
  /// 4-second pause.": the stage a write has reached, in the write sheet's
  /// own names. Said when the stage or the pass is another than at `old`,
  /// so the two steps of "Backing up" are said once. `nil` for a pass that
  /// `plan` does not have.
  ///
  /// Only where the write is: stages that passed since `old` are not made
  /// up for. `saveDelay` is the pause that is named, as for the sheet.
  public static func forProgress(
    _ old: WriteProgress?, _ new: WriteProgress, plan: WritePlan,
    saveDelay: Duration = AppEnvironment.defaultSaveDelay
  ) -> String? {
    guard let pass = plan.passes.firstIndex(of: new.report) else { return nil }
    if let old, old.report == new.report,
      WriteSheetModel.row(of: old.step) == WriteSheetModel.row(of: new.step)
    {
      return nil
    }
    let sheet = WriteSheetModel.make(
      plan: plan, progress: new, done: false, saveDelay: saveDelay)
    guard let stage = sheet.rows.first(where: { $0.state == .active }) else { return nil }

    let report = new.report == .config ? "settings" : "names"
    let passText = "Part \(pass + 1) of \(plan.passes.count), \(report)."
    var stageText = "\(stage.name), step \(stage.id + 1) of \(sheet.rows.count)"
    if let note = stage.note { stageText += ", \(note)" }
    return "\(passText) \(stageText)."
  }

  /// How a write ended: the title of `alert`, which is the failure's, or
  /// without one the title of the write sheet once it is done.
  ///
  /// `newIssues` is what the write brought (`forIssues`): it follows a
  /// write that was verified in the same announcement, "Written and
  /// verified. Warning: Fan 4 can stop at its 0 percent preset.", since an
  /// announcement of its own would cut the outcome off. A failure is its
  /// title alone.
  public static func forOutcome(_ alert: AlertText?, newIssues: String? = nil) -> String? {
    if let alert { return alert.title }
    let nothingLeft = WritePlan(passes: [], isRestore: false)
    let written = WriteSheetModel.make(plan: nothingLeft, progress: nil, done: true).title
    return newIssues.map { "\(written). \($0)" } ?? written
  }

  /// The blocks and warnings among `new` that `old` did not have, each as
  /// the sentence of the status row with its fan named and in spoken
  /// wording: "Cannot write: Fan 1’s minimum power is above its maximum
  /// power." Blocks come first, in the status row's order.
  ///
  /// An issue is new when its sentence is: one that only moves to other
  /// fields says nothing again. A block a follower has from its leader is
  /// the leader's and is said once (`IssueCopy.countedBlocks`), among `old`
  /// as among `new`: it is said when it becomes the follower's own.
  ///
  /// `content` is the draft that has `new`, and `before` the one that had
  /// `old`; without it `old` is read in `content`. With `device`, the name
  /// of the device comes first: "Workstation loop. Warning: …".
  public static func forIssues(
    old: [DraftIssue], new: [DraftIssue], content: DraftContent, locale: Locale,
    before: DraftContent? = nil, device: String? = nil
  ) -> String? {
    let standing = Set(sentences(of: old, in: before ?? content, locale: locale))
    let added = sentences(of: new, in: content, locale: locale).filter { !standing.contains($0) }
    return announcement(of: added, device: device)
  }

  /// "Stopped at point 9.": a point being moved has reached the temperature
  /// of its neighbour `point`, counted from 0, and cannot pass it.
  public static func forStop(atNeighbour point: Int?) -> String? {
    point.map { "Stopped at point \($0 + 1)." }
  }

  // MARK: - Internal

  /// `forIssues` between two moments of one device.
  static func forIssues(
    from old: IssueSnapshot, to new: IssueSnapshot, device: String?, locale: Locale
  ) -> String? {
    guard let content = new.content else { return nil }
    return forIssues(
      old: old.issues, new: new.issues, content: content, locale: locale, before: old.content,
      device: device)
  }

  /// What a device is called where several are attached: its label, as the
  /// sidebar shows it, or else its serial.
  static func deviceName(label: String?, serial: String) -> String {
    if let label, !label.isEmpty { return label }
    return serial
  }

  /// The name an issue announcement of `device` starts with: `nil` while
  /// it is the only device, which needs none.
  @MainActor static func deviceName(of device: DeviceModel, in model: AppModel) -> String? {
    guard model.devices.count > 1 else { return nil }
    return deviceName(label: model.labels.label(for: device.id), serial: device.id)
  }

  /// One sentence for each issue the person is told of, in the status
  /// row's order, none twice.
  static func sentences(
    of issues: [DraftIssue], in content: DraftContent, locale: Locale
  ) -> [String] {
    let wording = Wording(locale: locale, isSpoken: true)
    let counted = IssueCopy.countedBlocks(issues, in: content)
    let told = IssueCopy.ranked(issues.filter { $0.severity != .block || counted.contains($0) })
    var sentences: [String] = []
    for issue in told {
      let head = IssueCopy.head(issue, in: content, wording: wording, namesFan: true)
      let sentence = (issue.severity == .block ? "Cannot write: " : "Warning: ") + head
      if !sentences.contains(sentence) { sentences.append(sentence) }
    }
    return sentences
  }

  static func announcement(of sentences: [String], device: String?) -> String? {
    guard !sentences.isEmpty else { return nil }
    return ((device.map { ["\($0)."] } ?? []) + sentences).joined(separator: " ")
  }
}

/// What is known of one device's issues at one moment.
struct IssueSnapshot: Equatable {
  var issues: [DraftIssue]
  /// The draft the issues are of.
  var content: DraftContent?
  /// What the device holds, as it was last read.
  var settings: DraftContent?
  var readAt: Date?
  var isWriting: Bool

  init(
    issues: [DraftIssue], content: DraftContent?, settings: DraftContent?, readAt: Date?,
    isWriting: Bool
  ) {
    self.issues = issues
    self.content = content
    self.settings = settings
    self.readAt = readAt
    self.isWriting = isWriting
  }

  @MainActor init(_ device: DeviceModel) {
    var isWriting = false
    if case .writing = device.state { isWriting = true }
    self.init(
      issues: device.draft.issues, content: device.draft.content, settings: device.draft.device,
      readAt: device.settingsReadAt, isWriting: isWriting)
  }
}

/// Decides, for one device, which changes of its issues are announced as
/// they happen.
///
/// - What a device holds when it is read is not new: it is in the status
///   row. Only what changes after that is said.
/// - During a write or a restore nothing is said: its outcome is, and what
///   it brought with it (`AnnouncementPlanner.forOutcome`).
/// - A sentence is said once for as long as the draft, the device's
///   settings and its last read stay as they are. A warning that comes and
///   goes with the readings, as for a loose sensor, is so said once.
struct IssueAnnouncer {
  /// The sentences said since the draft, the settings or the read changed.
  private var said: Set<String> = []

  /// What to announce now that the device went from `old` to `new`; `nil`
  /// is nothing. `device` is its name where several are attached.
  mutating func heard(
    from old: IssueSnapshot, to new: IssueSnapshot, device: String?, locale: Locale
  ) -> String? {
    let wasRead = old.settings != new.settings || old.readAt != new.readAt
    if wasRead || old.content != new.content { said = [] }
    guard !wasRead, !old.isWriting, !new.isWriting, let content = new.content else { return nil }

    let standing = Set(
      AnnouncementPlanner.sentences(of: old.issues, in: old.content ?? content, locale: locale))
    let added = AnnouncementPlanner.sentences(of: new.issues, in: content, locale: locale)
      .filter { !standing.contains($0) && !said.contains($0) }
    said.formUnion(added)
    return AnnouncementPlanner.announcement(of: added, device: device)
  }
}
