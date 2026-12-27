import Foundation
import QuadroAppCore
import QuadroKit

/// The review sheet shown before a write or a restore: what it asks, what
/// it lists, and which button Return presses.
public struct ReviewModel: Equatable, Sendable {
  public typealias Group = ChangeRows.Group

  public var title: String
  public var paragraphs: [String]
  /// One line each: the unverified firmware, then every warning the write
  /// would bring. A restore is checked by no rule and has none of those.
  public var warnings: [String]
  public var groups: [Group]
  /// The header of the third column: "Draft" or "In backup".
  public var draftColumn: String
  /// Return cancels, and the confirm button takes ⌥⌘↩.
  public var cancelIsDefault: Bool
  public var confirmTitle: String
  /// Why the confirm button is disabled; `nil` while it can be pressed.
  public var confirmDisabledReason: String?

  public init(
    title: String, paragraphs: [String], warnings: [String], groups: [Group],
    draftColumn: String, cancelIsDefault: Bool, confirmTitle: String,
    confirmDisabledReason: String?
  ) {
    self.title = title
    self.paragraphs = paragraphs
    self.warnings = warnings
    self.groups = groups
    self.draftColumn = draftColumn
    self.cancelIsDefault = cancelIsDefault
    self.confirmTitle = confirmTitle
    self.confirmDisabledReason = confirmDisabledReason
  }

  /// The review of `kind`.
  ///
  /// - `device` is what the device holds and `target` what it is to hold:
  ///   the draft, or the backup's content for a restore. `changes` are the
  ///   differences from the one to the other (`DraftDiff.changes`).
  /// - `newIssues` are the issues the write would bring
  ///   (`DeviceModel.newIssues`); for a restore, those of the backup.
  /// - `live` is the latest status report; it is left out of account while
  ///   the device is detached or its reports have stopped, so no "Predicted
  ///   now" line stands on a report that is not of now.
  /// - `passes` is the number of reports that will be sent
  ///   (`WritePlan.passes.count`): the duration follows from it.
  ///
  /// - `deviceHoldsBackup`: for a restore, the device was read to hold the
  ///   backup's two reports byte for byte, so restoring would change
  ///   nothing. Rows cannot tell: a report holds more than the app shows.
  /// - `failedRestore`: for a draft, what stands of a restore that failed
  ///   on this device (`RestoreFinishCopy.standing`). While writing
  ///   finishes it, the review is worded as the restore it is, and can be
  ///   confirmed with no row to list: the backup may differ from the device
  ///   only where no field shows it.
  ///
  /// Cancel is the default whenever the firmware is unverified or the
  /// write brings a warning that the fan can stop or will not run, and for
  /// every restore: a restore replaces every setting and name on the unit,
  /// whether or not it also discards a draft. The line about what is
  /// connected is no reason of its own.
  public static func make(
    kind: ReviewKind, device: DraftContent, target: DraftContent, changes: [FieldChange],
    newIssues: [DraftIssue], facts: DeviceFacts, live: StatusReport?, passes: Int,
    locale: Locale, timeZone: TimeZone, deviceHoldsBackup: Bool = false,
    failedRestore: RestoreFinishCopy.Standing? = nil, targetIssues: [DraftIssue]? = nil
  ) -> ReviewModel {
    // A report that is not being renewed is not "now": nothing is
    // predicted from it.
    let live = facts.isAttached && !facts.liveIsStale ? live : nil
    let isRestore: Bool
    switch kind {
    case .draft, .resave:
      // Finishing a failed restore sends the backup itself: a restore, for
      // the wording and for which button is the default.
      if case .finishes = failedRestore { isRestore = true } else { isRestore = false }
    case .restore, .automaticRestore: isRestore = true
    }

    var warnings: [String] = []
    if facts.firmwareUnverified {
      warnings.append(Self.firmwareWarning(facts.firmware))
    }
    warnings += IssueCopy.ranked(newIssues.filter { $0.severity == .warning }).map {
      IssueCopy.head($0, in: target, locale: locale, namesFan: true)
    }

    // What a write again sends: the passes of its plan (`FlowRouter.plan`).
    let again = written(again: facts.unsavedReports, device: device, target: target)
    return ReviewModel(
      title: title(
        kind, changes: changes, target: target, facts: facts, again: again,
        failedRestore: failedRestore, locale: locale, timeZone: timeZone),
      paragraphs: [
        paragraph(
          kind, changes: changes, facts: facts, again: again, passes: passes,
          isRestore: isRestore, deviceHoldsBackup: deviceHoldsBackup,
          failedRestore: failedRestore, locale: locale, timeZone: timeZone)
      ],
      warnings: warnings,
      groups: ChangeRows.groups(
        device: device, target: target, changes: changes, live: live, locale: locale),
      draftColumn: isRestore ? "In backup" : "Draft",
      cancelIsDefault: facts.firmwareUnverified || newIssues.contains(where: \.stopsTheFan)
        || isRestore,
      confirmTitle: isRestore ? "Restore to Device" : "Write to Device",
      confirmDisabledReason: disabledReason(
        kind, device: device, target: target, changes: changes, facts: facts, live: live, locale: locale,
        deviceHoldsBackup: deviceHoldsBackup, finishesARestore: isRestore, passes: passes,
        targetIssues: targetIssues))
  }

  /// A backup's date as a title names it, in the system's format with
  /// seconds: "21 Nov 2026 at 09:41:55".
  static func dateAndTime(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
    date.formatted(
      Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale, timeZone: timeZone))
  }

  static let restoreIsAbandoned = "The restore that was not finished is abandoned."
  static let failedWritesSettingsStay =
    "The settings of the failed write stay as unwritten changes."

  /// "1 unwritten change", "3 unwritten changes".
  static func unwrittenChanges(_ count: Int) -> String {
    count == 1 ? "1 unwritten change" : "\(count) unwritten changes"
  }

  /// "about 6 seconds", or "about 12 seconds (two 4‑second pauses)" for two
  /// passes: the waits of a write as `AppEnvironment.writeDuration` adds
  /// them up. Each pass waits `saveDelay` between its write and its save,
  /// which is the pause named; it is left out when the write sheet could
  /// not name it either (`WriteSheetModel.pauseSeconds`). The hyphen is the
  /// non-breaking one, so no line ends in "4-". Without times, those an
  /// environment starts with.
  static func duration(
    passes: Int, saveDelay: Duration = AppEnvironment.defaultSaveDelay,
    settleTime: Duration = AppEnvironment.defaultSettleTime
  ) -> String {
    let total = AppEnvironment.writeDuration(
      passes: passes, saveDelay: saveDelay, settleTime: settleTime)
    let seconds = Int((total / .seconds(1)).rounded())
    let whole = "about \(seconds) \(seconds == 1 ? "second" : "seconds")"
    guard passes > 1, let pause = WriteSheetModel.pauseSeconds(saveDelay) else { return whole }
    return "\(whole) (two \(pause)\u{2011}second pauses)"
  }

  /// The duration of a write to the device `facts` are of: from the times
  /// of the environment its model writes with.
  /// Without `namesPauses`, the total alone: "about 12 seconds".
  /// The warning about a firmware the settings layout was not confirmed
  /// on, with its number when the device was read.
  public static func firmwareWarning(_ firmware: Int?) -> String {
    let which = firmware.map { "firmware \($0)" } ?? "this device’s firmware"
    return "This app has not been verified on \(which)."
      + " Writing may leave the device misconfigured or not working."
  }

  static func duration(passes: Int, of facts: DeviceFacts, namesPauses: Bool = true) -> String {
    duration(
      passes: namesPauses ? passes : 1,
      saveDelay: namesPauses ? facts.saveDelay : facts.saveDelay * passes,
      settleTime: namesPauses ? facts.settleTime : facts.settleTime * passes)
  }

  // MARK: - Private

  /// Said of a read, which is all the app has: not that the device holds
  /// the backup.
  private static let alreadyHeld =
    "The device has the same settings as this backup. Nothing would change."

  private static func title(
    _ kind: ReviewKind, changes: [FieldChange], target: DraftContent, facts: DeviceFacts,
    again: String, failedRestore: RestoreFinishCopy.Standing?, locale: Locale, timeZone: TimeZone
  ) -> String {
    switch (kind, failedRestore) {
    case (.draft, .finishes(let backup, _)), (.resave, .finishes(let backup, _)):
      return RestoreFinishCopy.title(backup: backup, locale: locale, timeZone: timeZone)
    // A write that stores what the device reports because the restore
    // cannot be finished is no "write the settings again"; with changes in
    // the draft it is the write of a draft.
    // The same after a Revert of a restore that was given up: nothing is
    // listed, and what the device reports is what is sent.
    case (_, .backupGone), (_, .givenUp):
      if changes.isEmpty { return UnfinishedRestoreCopy.storeTitle }
    default: break
    }
    var kind = kind
    if case .backupGone = failedRestore, case .resave = kind { kind = .draft }
    switch kind {
    case .draft:
      let count = changes.countedChanges(in: target)
      let device =
        if let label = facts.label, !label.isEmpty { "“\(label)”" } else {
          "QUADRO \(facts.serial)"
        }
      return "Write \(count) \(count == 1 ? "change" : "changes") to \(device)?"
    case .resave:
      return "Write the \(again) again to save them?"
    case .restore(let confirmation):
      let date = dateAndTime(confirmation.backup.date, locale: locale, timeZone: timeZone)
      return "Restore the backup from \(date)?"
    case .automaticRestore:
      return "Restore the backup taken before the write?"
    }
  }

  static let returnsBeforeTheFailedWrite =
    "This returns the device to what it had before the write that failed."
  static let returnsBeforeTheUnsavedWrite =
    "This returns the device to what it had before the write whose save was not confirmed."

  /// What a write again sends, as its review names it: "settings", "names"
  /// or "settings and names". It sends a report that is on record as sent
  /// without a confirmed save, and one in which the draft differs from the
  /// device: the passes of its plan, not the record alone. A draft that
  /// changes a name beside unsaved settings is not a write of "the
  /// settings".
  private static func written(
    again unsaved: Set<WriteStage>, device: DraftContent, target: DraftContent
  ) -> String {
    let settings = unsaved.contains(.config) || target.config != device.config
    let names = unsaved.contains(.names) || target.names != device.names
    return names && settings ? "settings and names" : names ? "names" : "settings"
  }

  private static func paragraph(
    _ kind: ReviewKind, changes: [FieldChange], facts: DeviceFacts, again: String, passes: Int,
    isRestore: Bool, deviceHoldsBackup: Bool, failedRestore: RestoreFinishCopy.Standing?,
    locale: Locale, timeZone: TimeZone
  ) -> String {
    // A restore offered though the device reads equal to the backup: why
    // its list is empty, as the review of writing again says it.
    let noValuesDiffer: String? =
      isRestore && deviceHoldsBackup && !facts.unsavedReports.isEmpty
      ? "No values differ: the device has the same settings as this backup, but their save"
        + " to permanent memory was not confirmed."
      : nil
    let replacesAll =
      "A restore replaces all settings and names on this QUADRO, including some this app"
      + " does not show."
    var sentences: [String] = []
    var kind = kind
    switch (kind, failedRestore) {
    case (.draft, .finishes(_, let sent)), (.resave, .finishes(_, let sent)):
      // What is sent is the backup, whatever a write again would store.
      sentences += RestoreFinishCopy.finishes(passes: sent)
      kind = .draft
    case (.draft, .givenUp(let backup)), (.resave, .givenUp(let backup)):
      if changes.isEmpty {
        // After a Revert nothing is listed and no draft is sent: the write
        // stores what the device reports, and says that. From the fact
        // when the facts carry it, else from the backup's date.
        if let restore = facts.unfinishedRestore {
          sentences += UnfinishedRestoreCopy.storesWhatTheDeviceReports(
            restore, on: facts.serial, locale: locale, timeZone: timeZone)
        } else {
          let date = dateAndTime(backup, locale: locale, timeZone: timeZone)
          sentences += [
            "The restore of the backup from \(date) did not finish.",
            UnfinishedRestoreCopy.storesReports,
          ]
        }
        kind = .draft
      } else {
        sentences += RestoreFinishCopy.givenUp(backup: backup, locale: locale, timeZone: timeZone)
      }
    case (.draft, .backupGone(let restore, let serial)),
      (.resave, .backupGone(let restore, let serial)):
      // Its own paragraph, in place of "the last write's save was not
      // confirmed": the reports count as unsaved because of the restore.
      // What is sent is the draft when it has changes, and else what the
      // device reports.
      if changes.isEmpty {
        sentences += UnfinishedRestoreCopy.storesWhatTheDeviceReports(
          restore, on: serial, locale: locale, timeZone: timeZone)
      } else {
        sentences += UnfinishedRestoreCopy.standing(
          of: restore, on: serial, locale: locale, timeZone: timeZone)
        sentences.append(
          "Confirming writes the settings as listed, and the restore is abandoned.")
      }
      kind = .draft
    default: break
    }
    switch kind {
    case .draft:
      break
    case .resave:
      // "should store": that a save keeps what was written is not said as a fact.
      let what = again
      if changes.isEmpty {
        sentences.append(
          "No values differ: the device already has these \(what), but their save to"
            + " permanent memory was not confirmed.")
        sentences.append("Writing again should save them.")
      } else {
        sentences.append("The last write may not be in permanent memory.")
        sentences.append("Writing again should save the \(what).")
      }
    case .restore(let confirmation):
      if let noValuesDiffer { sentences.append(noValuesDiffer) }
      sentences.append(replacesAll)
      if confirmation.discardsDraft, facts.changeCount > 0 {
        sentences.append("\(unwrittenChanges(facts.changeCount)) will be discarded.")
      }
      if confirmation.firmwareDiffers {
        sentences.append(
          "The backup was taken on firmware \(confirmation.backup.firmware); this QUADRO runs"
            + " \(confirmation.targetFirmware).")
        if confirmation.isCrossUnit {
          sentences.append("Settings may be laid out differently on that firmware.")
        }
      }
    case .automaticRestore:
      if let noValuesDiffer { sentences.append(noValuesDiffer) }
      // After a relaunch nothing is known to have failed: the backup is
      // the one the record names, of a write whose save was not confirmed.
      sentences.append(
        facts.backupOnRecordDate == nil ? returnsBeforeTheFailedWrite : returnsBeforeTheUnsavedWrite)
      sentences.append(replacesAll)
      // What the model will do with the draft. A draft that is the backup
      // of a failed restore holds no change the person made.
      switch (facts.draftOnGoingBack, facts.changeCount > 0) {
      case (.restoreAbandoned, true):
        sentences += [restoreIsAbandoned, "Its settings are no longer shown as unwritten changes."]
      case (.restoreAbandoned, false):
        sentences.append(restoreIsAbandoned)
      case (.editsDiscarded, true):
        sentences.append("\(unwrittenChanges(facts.changeCount)) will be discarded.")
      case (.editsDiscarded, false):
        // Edits that are not shown as changes: nothing to say of changes.
        break
      case (.keptRestoreOnRecordAbandoned, true), (.keptRestoreAbandoned, true):
        sentences += [restoreIsAbandoned, "Unwritten changes are kept."]
      case (.keptRestoreOnRecordAbandoned, false), (.keptRestoreAbandoned, false):
        sentences.append(restoreIsAbandoned)
      case (.kept, true):
        sentences.append("Unwritten changes are kept.")
      case (.kept, false):
        // No change is shown: nothing to say of changes that are.
        break
      }
      // The device took what the failed write sent, so none of it shows as
      // a change now; back on the backup, all of it is one again.
      if facts.changeCount == 0, facts.failedWritesSettingsStayOnGoingBack {
        sentences.append(failedWritesSettingsStay)
      }
    }
    // A draft sent in two passes takes a backup before each; a restore takes one.
    sentences.append(
      passes > 1 && !isRestore
        ? "A backup is saved before the settings and before the names."
        : "A backup is saved first.")
    sentences.append(
      "Writing takes \(duration(passes: passes, of: facts)) and cannot be interrupted.")
    return sentences.joined(separator: " ")
  }

  private static func disabledReason(
    _ kind: ReviewKind, device: DraftContent, target: DraftContent, changes: [FieldChange], facts: DeviceFacts,
    live: StatusReport?, locale: Locale, deviceHoldsBackup: Bool, finishesARestore: Bool,
    passes: Int, targetIssues: [DraftIssue]?
  ) -> String? {
    guard facts.isAttached else { return DeviceStateCopy.notConnected + " Connect it to continue." }
    switch facts.state {
    case .offline: return DeviceStateCopy.notConnected + " Connect it to continue."
    case .connecting: return "The device is being read."
    case .unreadable: return "The device could not be read."
    case .writing: return DeviceStateCopy.beingWritten
    case .inSync, .draftPending, .verifyFailed, .writeIncomplete: break
    }
    switch kind {
    case .draft, .resave:
      // A restore being finished is a backup written as it is, checked by
      // no rule. It may have no row: its backup can differ from the device
      // only where no field shows it.
      if finishesARestore { return passes > 0 ? nil : "There is nothing to write." }
      // Only a draft is checked against the rules: with the issues the
      // draft already has of itself where they were given. No block
      // depends on the status.
      let issues = targetIssues ?? DraftIssues.check(target, status: live, device: device)
      if let block = issues.first(where: { $0.severity == .block }) {
        return "Cannot write: " + IssueCopy.head(block, in: target, locale: locale, namesFan: true)
      }
      if changes.isEmpty && facts.unsavedReports.isEmpty { return "There is nothing to write." }
      return nil
    // What was read is the device's running settings. While a save is not
    // confirmed it says nothing of what the device has stored, and a
    // restore sends a save: something would change.
    case .restore(let confirmation):
      // A restore that discards a draft changes something all the same.
      let nothingChanges =
        deviceHoldsBackup && !confirmation.discardsDraft && facts.unsavedReports.isEmpty
      return nothingChanges ? alreadyHeld : nil
    case .automaticRestore:
      guard facts.hasAutomaticBackup || facts.backupOnRecordDate != nil else {
        return "The backup taken before the write is no longer available."
      }
      return deviceHoldsBackup && facts.unsavedReports.isEmpty ? alreadyHeld : nil
    }
  }
}
