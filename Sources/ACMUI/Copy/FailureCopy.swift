import Foundation
import QuadroAppCore
import QuadroKit

/// The alert for each way a write ends without success, and for the
/// questions asked before a restore, a deletion and a quit.
///
/// Every sentence about what the device holds follows from the model's own
/// facts: what went wrong (`WriteFailure.kind`), in which pass and at which
/// step, whether the read after the failure equals the backup, and whether
/// what the device has stored may differ from it. Where the device's
/// behaviour is not observed the wording is "may" or "should".
public enum FailureCopy {
  /// Where a write or a restore that did not end as written goes. `nil`
  /// for one that was written.
  ///
  /// `nothingSent` is asked first: the model clears it at the start of
  /// every call and sets it only when that call sent nothing, while
  /// `failure` stays from an earlier write until one succeeds. So a
  /// restore whose backup cannot be stored, started from a failed write's
  /// alert, is a failed backup and not that earlier failure again.
  ///
  /// A refusal for a block names the rule, in the words of the status row,
  /// when `draft` and `locale` are given to word it from.
  public static func classify(
    outcome: WriteOutcome, failure: WriteFailure?, nothingSent: NothingSentReason?,
    serial: String, draft: DraftContent? = nil, locale: Locale? = nil
  ) -> AlertRoute? {
    switch outcome {
    case .written:
      return nil
    case .refused(let refusal):
      if case .blocked(let issues) = refusal, let block = issues.first, let draft, let locale {
        return .nothingSent(IssueCopy.head(block, in: draft, locale: locale, namesFan: true))
      }
      // Refused before anything started: `failure` is not about this call.
      if let nothingSent { return route(for: nothingSent) }
      return .nothingSent(reason(for: refusal))
    case .cancelled:
      // Cancelled before anything was sent, or it would have failed.
      return nothingSent.map(route(for:)) ?? .nothingSent(cancelled)
    case .failed:
      if let nothingSent { return route(for: nothingSent) }
      guard let failure else { return .writeFailed(serial: serial) }
      switch failure.kind {
      case .disconnected: return .disconnected(serial: serial)
      case .mismatch, .readBackFailed: return .verifyFailed(serial: serial)
      case .sendFailed, .notSent: return .writeFailed(serial: serial)
      }
    }
  }

  /// The alert of `route`.
  ///
  /// - `failure` is the model's, for the routes about a failed write. What
  ///   the alert says of the device and of a power loss is the failure's
  ///   own: its `kind`, its step, `deviceEqualsBackup` and
  ///   `storedMayDifferFromBackup`. Restore Backup… is left out when the
  ///   device was found to equal the backup.
  /// - `plan` is what was to be sent: pass numbers are given only with it,
  ///   and "pass 1 was written, saved and verified" only when it had two.
  /// - `restoresAutomaticBackup`: the restore that failed was Restore
  ///   Backup… after a failed write (`ReviewKind.automaticRestore`). What
  ///   it sent is `failure.backup` itself, and the draft is kept.
  /// - A `.reconnected` route without a `failure` is a relaunch: an earlier
  ///   run of the app left a save unconfirmed, and nothing says what it
  ///   sent. The alert then makes no claim about what the device holds.
  /// - `deviceEqualsBackupNow` and `reread` are for `.reconnected` only, and
  ///   are of the read after the reconnection: whether that read equals
  ///   `failure.backup`, and which of the reports that were sent it holds
  ///   as they were sent. The failure's own facts are older than that read.
  ///   Without a `reread` nothing is said of what the device holds.
  /// - `leadsToTheDraftsReview`, for `.crossUnit` only: the question is
  ///   asked before the review of a draft that holds the other unit's
  ///   settings with edits, so its changes are written and not discarded.
  /// - `restoreStillToWrite`, for `.reconnected` after a restore that
  ///   failed: the reports in which the device, as it was just read, is
  ///   not yet what the backup being restored holds, while what is to be
  ///   written is still that backup. The person had no draft then, so the
  ///   alert speaks of the backup and not of "your draft". `nil` for a
  ///   write, for Restore Backup…, and once the draft was edited since.
  /// Said when the record of unconfirmed saves is damaged: the app then
  /// knows of no save, and treats settings and names as unconfirmed.
  /// It names what counts as unconfirmed now: both reports, or the one
  /// that is left once the other was written and verified.
  static func pendingRecordUnreadable(_ unsaved: Set<WriteStage>) -> String {
    let what =
      unsaved == [.names]
      ? "the names" : unsaved == [.config] ? "the settings" : "the settings and the names"
    // The same list holds a restore that was begun: unreadable, it names
    // none, and the app cannot say there was none.
    return "The app’s list of unconfirmed saves could not be read. It now treats \(what) as not"
      + " saved, and cannot tell whether a restore was left unfinished."
  }

  static let deletesBackupOfFailure =
    "This is the backup taken before the write that failed. After deleting it, Restore Backup…"
    + " works only until the app quits."

  /// What deleting the backup of a restore that was not finished costs.
  public enum RestoreBackupLoss: Equatable, Sendable {
    /// The app holds the backup and can still finish the restore with it,
    /// in this run.
    case untilTheAppQuits
    /// The backup is on record only, or this run sends nothing: without
    /// the stored backup the restore is not finished.
    case forGood
  }

  /// Said in the question about deleting a backup that a restore, not
  /// finished, is still to be finished with.
  static func deletesBackupOfRestore(_ loss: RestoreBackupLoss) -> String {
    let which = "This is the backup of the restore that was not finished. After deleting it, the"
    switch loss {
    case .untilTheAppQuits: return which + " restore can be finished only until the app quits."
    case .forGood: return which + " restore cannot be finished."
    }
  }

  /// `deletesBackupOfRestore` is what deleting the backup costs a restore
  /// that was not finished; `nil` without such a restore.
  public static func alert(
    for route: AlertRoute, failure: WriteFailure?, plan: WritePlan?, facts: DeviceFacts,
    restoresAutomaticBackup: Bool = false, deviceEqualsBackupNow: Bool? = nil,
    reread: Reread? = nil, restoreStillToWrite: Set<WriteStage>? = nil,
    leadsToTheDraftsReview: Bool = false, deletesBackupOfRestore: RestoreBackupLoss? = nil,
    sent: DraftContent? = nil, locale: Locale, timeZone: TimeZone
  ) -> AlertText {
    var alert = text(
      for: route, failure: failure, plan: plan, facts: facts, sent: sent,
      restoresAutomaticBackup: restoresAutomaticBackup,
      deviceEqualsBackupNow: deviceEqualsBackupNow, reread: reread,
      restoreStillToWrite: restoreStillToWrite, leadsToTheDraftsReview: leadsToTheDraftsReview,
      locale: locale, timeZone: timeZone)
    if case .deleteBackup = route, let loss = deletesBackupOfRestore {
      alert.paragraphs.append(Self.deletesBackupOfRestore(loss))
    }
    if facts.listedDevices > 1, isAboutOneDevice(route) {
      alert.title = "\(name(of: facts)): \(alert.title)"
    }
    return alert
  }

  /// Whether the alert of `route` is about the one device its facts are of:
  /// a write to it that failed or did not start, or its return. With more
  /// than one device listed such an alert leads with which one, since it may
  /// show over another device's page. The question before a restore across
  /// units names both units itself; deleting a backup and quitting are not
  /// about one device.
  static func isAboutOneDevice(_ route: AlertRoute) -> Bool {
    switch route {
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .backupFailed, .nothingSent:
      true
    case .crossUnit, .deleteBackup, .quit, .openOnHardware, .notOpenedOnHardware:
      false
    }
  }

  /// The device as an alert names it among others: its label as the app
  /// quotes one, or without a label its serial, "QUADRO 01234-56789".
  /// A label another listed device carries too is followed by the serial,
  /// "“Loop” (QUADRO 01234-56789)": the label alone would name two devices.
  static func name(of facts: DeviceFacts) -> String {
    guard let label = facts.label, !label.isEmpty else { return "QUADRO \(facts.serial)" }
    return facts.labelIsUnique ? "“\(label)”" : "“\(label)” (QUADRO \(facts.serial))"
  }

  private static func text(
    for route: AlertRoute, failure: WriteFailure?, plan: WritePlan?, facts: DeviceFacts,
    sent: DraftContent?, restoresAutomaticBackup: Bool, deviceEqualsBackupNow: Bool?,
    reread: Reread?, restoreStillToWrite: Set<WriteStage>?, leadsToTheDraftsReview: Bool,
    locale: Locale, timeZone: TimeZone
  ) -> AlertText {
    let context = Context(
      failure: failure, plan: plan, facts: facts, sent: sent,
      restoresAutomaticBackup: restoresAutomaticBackup,
      deviceEqualsBackupNow: deviceEqualsBackupNow, reread: reread,
      restoreStillToWrite: restoreStillToWrite, leadsToTheDraftsReview: leadsToTheDraftsReview,
      locale: locale, timeZone: timeZone)
    switch route {
    case .verifyFailed, .disconnected, .writeFailed:
      return context.failed(route)
    case .reconnected:
      return context.reconnected()
    case .backupFailed(let reason):
      return AlertText(
        title: "The backup could not be saved",
        paragraphs: [
          // The reason is the model's and says what went wrong with the
          // backup; the lead asserts no cause of its own.
          "Nothing was sent to the device: the app writes only after saving a backup, and the"
            + " backup could not be saved. " + FailureCopy.sentence(reason),
          (context.hasDraftAfterNothingSent ? "Your changes are kept. " : "")
            + "Fix the problem, then write again.",
        ],
        buttons: [ok, .init(title: "Show Backup Folder", action: .showBackupFolder)],
        defaultButton: 0)
    case .nothingSent(let reason):
      return AlertText(
        title: "Nothing was sent to the device",
        paragraphs: [context.didNotStart(reason)]
          // Not where the settings are another QUADRO's: they are not
          // the person's changes.
          + (context.hasDraftAfterNothingSent && reason != Self.anotherUnitNotAnswered
            ? ["Your changes are kept."] : []),
        buttons: [ok], defaultButton: 0)
    case .crossUnit(let confirmation):
      return context.crossUnit(confirmation)
    case .deleteBackup(let backup, let permanently):
      let date = ReviewModel.dateAndTime(backup.date, locale: locale, timeZone: timeZone)
      return AlertText(
        title: "Delete the backup from \(date)?",
        paragraphs: [
          (permanently ? "The backup is deleted permanently." : "The file is moved to the Trash.")
            + " The device is not changed."
        ]
          // `failure` is here that of the device whose Restore Backup…
          // would use this backup. The app keeps that backup in memory.
          + (failure?.backup.id == backup.id ? [deletesBackupOfFailure] : []),
        buttons: [cancel, .init(title: "Delete", action: .deleteBackup, isDestructive: true)],
        defaultButton: 0)
    case .quit(.changes(let count)):
      return AlertText(
        title: "Quit and discard \(ReviewModel.unwrittenChanges(count))?",
        paragraphs: ["Unwritten changes are not kept when the app quits."],
        buttons: [cancel, .init(title: "Quit", action: .quit)], defaultButton: 0)
    case .quit(.unsavedReportsOnly):
      return AlertText(
        title: "Quit while the last save is not confirmed?",
        paragraphs: ["The device may lose the new settings when it loses power."],
        buttons: [cancel, .init(title: "Quit", action: .quit)], defaultButton: 0)
    case .quit(.writeOverdue(let unsaved)):
      return AlertText(
        title: "Quit before the write has finished?",
        paragraphs: [
          "The write is taking longer than it should. \(asFarAsKnown(unsaved)) What the device"
            + " has, and what it has saved, is not known until it is read again."
        ],
        buttons: [cancel, .init(title: "Quit", action: .quit)], defaultButton: 0)
    case .openOnHardware(let readOnly):
      return DemoCopy.openOnHardwareQuestion(readOnly: readOnly)
    case .notOpenedOnHardware(let bundleMissing):
      return DemoCopy.notOpenedOnHardware(bundleMissing: bundleMissing)
    }
  }

  /// What the app has on record of a write that has not ended: the reports
  /// it sent without a confirmed save. The record says nothing of a report
  /// that was being sent when the write stopped answering.
  static func asFarAsKnown(_ unsaved: Set<WriteStage>) -> String {
    let sent: String
    switch (unsaved.contains(.config), unsaved.contains(.names)) {
    case (false, false): return "As far as the app knows, nothing was sent yet."
    case (true, false): sent = "The settings were sent, but their save was"
    case (false, true): sent = "The names were sent, but their save was"
    case (true, true): sent = "The settings and the names were sent, but their saves were"
    }
    return "\(sent) not confirmed."
  }

  /// A reason as a sentence of its own: closed, and begun with a capital.
  /// What to do about a device that stopped answering.
  static let reconnectAdvice = "Disconnect it and connect it again."

  /// Whether the alert about a failure of `kind` quotes the model's reason.
  static func quotesItsReason(_ kind: WriteFailure.Kind) -> Bool {
    switch kind {
    case .readBackFailed, .sendFailed, .notSent: true
    case .mismatch, .disconnected: false
    }
  }

  static func sentence(_ reason: String) -> String {
    let closed = reason.hasSuffix(".") ? reason : reason + "."
    return closed.prefix(1).uppercased() + closed.dropFirst()
  }

  /// What the read after a reconnection says of each report a failed write
  /// had sent: whether the device holds it as it was sent. `nil` for a
  /// report that was not sent.
  public struct Reread: Equatable, Sendable {
    public var settings: Bool?
    public var names: Bool?

    public init(settings: Bool?, names: Bool?) {
      self.settings = settings
      self.names = names
    }
  }

  /// What an alert about a failed write says of the device. Every sentence
  /// about what the device holds, runs or has stored is the sentence of one
  /// of these, and each follows from the failure's own facts and from what
  /// is on record as unsaved. Where the device's behaviour is not observed
  /// the sentence says "may" or "should".
  public enum DeviceClaim: Equatable, Sendable, CaseIterable {
    /// It runs what the backup holds and has it stored.
    case runsBackupAndHasItStored
    /// It runs what the backup holds; the save of what was sent was never
    /// sent, and the report is still on record as unsaved.
    case runsBackupSaveNeverSent
    /// It runs what the backup holds; what it has stored is not known.
    case runsBackupStoredUnknown
    /// It could not be read.
    case notRead
    /// It was not asked: a call to it had not returned.
    case callDidNotReturn
    /// The settings read back before the save as neither what was sent
    /// nor the backup, and are not saved.
    case holdsNeitherUnsaved
    /// The names it holds are not what was sent, and are not saved.
    case holdsUnsavedNames
    /// The save was sent, and it reads otherwise than the backup: it runs
    /// what it reported after the save.
    case runsWhatItSaved
    /// A read-back before the save failed: it holds something other than
    /// the backup, unsaved.
    case holdsOtherUnsaved
    /// The write stopped; it holds something other than the backup and may
    /// lose it.
    case mayLoseWhatWasWritten
    /// It ran what the backup holds when it was last read, before it went.
    case ranBackupWhenLastRead
    /// It went before the save: it may hold what was sent, unsaved.
    case mayHoldNewUnsaved
    /// It went while the save was sent: it may go back to what it held.
    case mayReturnToOld
    /// The settings were saved and verified in a pass before the one that
    /// failed.
    case earlierSettingsSaved
    /// Nothing is said of it.
    case nothing
  }

  /// What the alert about `failure` says of the report that failed, as the
  /// device was read after the failure. `unsaved` are the reports on record
  /// as set without a confirmed save.
  ///
  /// "A power loss changes nothing" needs three things: the read equals the
  /// backup, what is stored cannot differ from it, and the report that
  /// failed is not on record as unsaved. While it is on record the page
  /// says that its save is not confirmed, and the alert does not say the
  /// opposite beside it.
  public static func claim(for failure: WriteFailure, unsaved: Set<WriteStage>) -> DeviceClaim {
    let saveWasSent = failure.lastStep == .verifyingSave
    switch failure.kind {
    case .notSent:
      return .nothing
    case .disconnected:
      if failure.deviceEqualsBackup == true { return .ranBackupWhenLastRead }
      switch failure.lastStep {
      case .writing, .verifyingWrite, .waiting: return .mayHoldNewUnsaved
      case .saving: return .mayReturnToOld
      case .reading, .backingUp, .verifyingSave: return .nothing
      }
    case .mismatch, .readBackFailed, .sendFailed:
      switch failure.deviceEqualsBackup {
      case nil:
        return failure.callDidNotReturn ? .callDidNotReturn : .notRead
      case true?:
        if failure.storedMayDifferFromBackup { return .runsBackupStoredUnknown }
        return unsaved.contains(failure.report)
          ? .runsBackupSaveNeverSent : .runsBackupAndHasItStored
      case false?:
        switch failure.kind {
        case .sendFailed: return .mayLoseWhatWasWritten
        case .readBackFailed: return saveWasSent ? .runsWhatItSaved : .holdsOtherUnsaved
        case .mismatch, .disconnected, .notSent:
          if saveWasSent { return .runsWhatItSaved }
          return failure.report == .names ? .holdsUnsavedNames : .holdsNeitherUnsaved
        }
      }
    }
  }

  /// What the alert says of the settings when it is the names pass that
  /// failed: saved and verified in their own pass, when the plan had one.
  public static func earlierPassClaim(for failure: WriteFailure, plan: WritePlan?) -> DeviceClaim {
    failure.report == .names && plan?.passes == [.config, .names] ? .earlierSettingsSaved : .nothing
  }

  /// The sentence of `claim` about the settings or the names; `nil` for
  /// `.nothing`. `isRestore`: the backup was taken before a restore, not
  /// before a write.
  /// Without `givesAdvice`, for an alert whose reason has just said what to
  /// do about a device that stopped answering: the advice is said once.
  static func sentence(
    of claim: DeviceClaim, isNames: Bool, isRestore: Bool, restoresAutomaticBackup: Bool,
    givesAdvice: Bool = true
  ) -> String? {
    let what = isNames ? "names" : "settings"
    let origin = isRestore ? "restore" : "write"
    let mayChange = "so they may change when it next loses power."
    switch claim {
    case .runsBackupAndHasItStored:
      return "The device is running its previous \(what), and a power loss changes nothing."
    case .runsBackupSaveNeverSent:
      return "The device is running its previous \(what). The save of the new ones was never sent."
    case .runsBackupStoredUnknown:
      // After Restore Backup… the device holds the backup because it was
      // just sent it, not because it held it before.
      let running =
        restoresAutomaticBackup
        ? "The device is running the \(what) of the backup."
        : "The device is running the \(what) it had before this \(origin)."
      return "\(running) What it has in permanent memory may differ, \(mayChange)"
    case .notRead:
      return "The device could not be read after the failure, so what it has now is not known."
    case .callDidNotReturn:
      return "The device has not answered a request, so what it has now is not known."
        + (givesAdvice ? " \(reconnectAdvice)" : "")
    case .holdsNeitherUnsaved:
      let neither: String
      if restoresAutomaticBackup {
        // What was sent is the backup: there are not two things to differ from.
        neither = "The device does not have the \(what) of the backup that was written to it."
      } else {
        neither =
          "The device has \(what) that are neither "
          + (isRestore
            ? "the ones of the backup being restored nor the ones from before the restore."
            : "the new ones nor the ones from before the write.")
      }
      return "\(neither) They are not saved, \(mayChange)"
    case .holdsUnsavedNames:
      return "The names it has now are not saved, \(mayChange)"
    case .runsWhatItSaved:
      // What it saved is known only from the read after the save, and is
      // said as that. "should keep": that a save keeps what was written is
      // not said as a fact.
      return isNames
        ? "The device is running the names that were read back after the save and should keep"
          + " them after a power loss."
        : "The device is running what was read back after the save and should keep it after a"
          + " power loss."
    case .holdsOtherUnsaved:
      return "The device does not have the \(what) from before the \(origin). What it has is"
        + " not saved, so it may change when it next loses power."
    case .mayLoseWhatWasWritten:
      return "The device does not have the \(what) from before the \(origin), and may lose what"
        + " was written when it next loses power."
    case .ranBackupWhenLastRead:
      return "When it was last read, it was running the \(what) it had before the \(origin)."
    case .mayHoldNewUnsaved:
      return "It may have the new \(what) now and may return to the old ones when it next loses"
        + " power."
    case .mayReturnToOld:
      return "It may return to the old \(what) when it next loses power."
    case .earlierSettingsSaved:
      return "The settings were written, saved and verified; the device should keep them after a"
        + " power loss."
    case .nothing:
      return nil
    }
  }

  /// Whether `claim` about the settings is followed by the sentence on the
  /// lights (`LightingCopy.lightsMayShowTheOld`) when the write changed the
  /// lighting: the settings were sent, their save is not confirmed, and the
  /// device is not said to have the settings from before. It is also said
  /// where the device runs what it had before this write and may have
  /// something else stored: that is what storing again ("Write Again…")
  /// leaves when its save fails too. Never of the names.
  static func addsTheLights(to claim: DeviceClaim, isNames: Bool) -> Bool {
    guard !isNames else { return false }
    switch claim {
    case .holdsNeitherUnsaved, .holdsOtherUnsaved, .mayLoseWhatWasWritten, .mayHoldNewUnsaved,
      .mayReturnToOld, .runsBackupStoredUnknown:
      return true
    case .runsBackupAndHasItStored, .runsBackupSaveNeverSent, .notRead,
      .callDidNotReturn, .holdsUnsavedNames, .runsWhatItSaved, .ranBackupWhenLastRead,
      .earlierSettingsSaved, .nothing:
      return false
    }
  }

  /// The same of a device that was read again: it has the settings that
  /// were sent, and their save is not confirmed.
  static func addsTheLights(to group: RereadGroup) -> Bool {
    group.claim == .heldSaveOpen && group.reports.contains(settingsReport)
  }

  /// The settings among the reports of a `RereadGroup`.
  static let settingsReport = "settings"

  // MARK: After a reconnection

  /// What the alert after a reconnection says of one report the failed
  /// write had sent, from the read after the reconnection.
  public enum RereadClaim: Equatable, Sendable, CaseIterable {
    /// The device reports it as it was sent, and nothing of it is on
    /// record as unsaved.
    case heldAndSaved
    /// It reports it as it was sent; its save was not confirmed.
    case heldSaveOpen
    /// It reads as before the write, and the save was never sent: what was
    /// sent was not saved.
    case asBeforeNeverSaved
    /// It reads as before the write, and a save was sent and not
    /// confirmed: what it stored is not known.
    case asBeforeSaveUnknown
    /// It does not report it, and does not read as before the write either.
    case notReported
  }

  /// The claim about one report. `isHeld`: the device reports it as it was
  /// sent. `isUnsaved`: it is on record as set without a confirmed save.
  /// `equalsBackupNow`: the whole device reads as the backup taken before
  /// the write; only `true` says so. `saveWasSent`: the pass of this report
  /// had sent its save.
  public static func rereadClaim(
    isHeld: Bool, isUnsaved: Bool, equalsBackupNow: Bool?, saveWasSent: Bool
  ) -> RereadClaim {
    if isHeld { return isUnsaved ? .heldSaveOpen : .heldAndSaved }
    guard equalsBackupNow == true else { return .notReported }
    return saveWasSent ? .asBeforeSaveUnknown : .asBeforeNeverSaved
  }

  /// Whether the pass of `stage` had sent its save when `failure` ended the
  /// write: the pass that failed had at `.saving` and `.verifyingSave`, and
  /// the settings pass before a names pass that failed had altogether.
  public static func saveWasSent(of stage: WriteStage, before failure: WriteFailure) -> Bool {
    if failure.report == stage {
      return failure.lastStep == .saving || failure.lastStep == .verifyingSave
    }
    return stage == .config && failure.report == .names
  }

  /// The sentence of `claim` about `reports` ("settings", "names", or
  /// both). `isAllThatWasSent`: these are all the reports the write sent.
  static func sentence(
    of claim: RereadClaim, reports: [String], isAllThatWasSent: Bool, isRestore: Bool
  ) -> String {
    let what = reports.joined(separator: " and ")
    let job = isRestore ? "restore" : "write"
    let sentIt = isRestore ? "that the restore wrote" : "that were written"
    let mayBeLost = "so it may lose them when it next loses power."
    switch claim {
    case .heldAndSaved:
      return "It has the \(what) \(sentIt)."
    case .heldSaveOpen:
      return isAllThatWasSent
        ? "It has the new \(what), but their save was not confirmed, \(mayBeLost)"
        : "It has the \(what) \(sentIt), but their save was not confirmed, \(mayBeLost)"
    case .asBeforeNeverSaved:
      return "It has the \(what) from before the \(job): the new \(what) were not saved."
    case .asBeforeSaveUnknown:
      return "It has the \(what) from before the \(job). A save of the new \(what) was sent"
        + " but not confirmed, so which \(what) the device has saved is not known."
    case .notReported:
      if isAllThatWasSent, reports.count == 1 {
        return isRestore
          ? "It does not have what the restore wrote." : "It does not have what was written."
      }
      return "It does not have the \(what) \(sentIt)."
    }
  }

  // MARK: What alert and row both say

  /// The reports that share one claim after a reconnection, by the names
  /// the sentence gives them: "settings", "names".
  public struct RereadGroup: Equatable, Sendable {
    public var reports: [String]
    public var claim: RereadClaim

    public init(reports: [String], claim: RereadClaim) {
      self.reports = reports
      self.claim = claim
    }
  }

  /// What is said of a device whose failed write is on record: the claims
  /// the alert about that write is worded from. The "Save not confirmed"
  /// row is worded from the same value, so the two cannot say different
  /// things of one device.
  public enum SaveStanding: Equatable, Sendable {
    /// As the device was read after the failure, and not since: the claim
    /// about the report that failed and, when that was the names, the one
    /// about the settings before them.
    case afterFailure(
      report: WriteStage, claim: DeviceClaim, earlier: DeviceClaim, isRestore: Bool,
      restoresAutomaticBackup: Bool)
    /// As it was read again since the failure: one claim for each group of
    /// the reports that were sent.
    case reread([RereadGroup], isRestore: Bool)
    /// No failed write on record, as after a relaunch, or nothing to
    /// compare the device with: nothing is said of what it holds.
    case unknown
  }

  /// The standing of a device that was not read again since `failure`.
  public static func standing(
    after failure: WriteFailure, plan: WritePlan?, unsaved: Set<WriteStage>,
    restoresAutomaticBackup: Bool
  ) -> SaveStanding {
    .afterFailure(
      report: failure.report, claim: claim(for: failure, unsaved: unsaved),
      earlier: earlierPassClaim(for: failure, plan: plan), isRestore: plan?.isRestore ?? false,
      restoresAutomaticBackup: restoresAutomaticBackup)
  }

  /// The claims about the reports `failure`'s write had sent, as the device
  /// was read again: one group for each claim, in the order the reports
  /// were sent. Empty when the write had sent nothing.
  public static func rereadGroups(
    _ reread: Reread, after failure: WriteFailure, unsaved: Set<WriteStage>,
    equalsBackupNow: Bool?
  ) -> [RereadGroup] {
    let sent: [(name: String, claim: RereadClaim)] = [
      (WriteStage.config, settingsReport, reread.settings), (.names, "names", reread.names),
    ].compactMap { stage, name, isHeld in
      isHeld.map {
        (
          name,
          rereadClaim(
            isHeld: $0, isUnsaved: unsaved.contains(stage), equalsBackupNow: equalsBackupNow,
            saveWasSent: saveWasSent(of: stage, before: failure))
        )
      }
    }
    var claims: [RereadClaim] = []
    for report in sent where !claims.contains(report.claim) { claims.append(report.claim) }
    return claims.map { claim in
      RereadGroup(reports: sent.filter { $0.claim == claim }.map(\.name), claim: claim)
    }
  }

  /// The sentences of `groups`, as the alert after a reconnection has them.
  /// `changedLighting`: the write changed the lighting, and the group that
  /// has its settings with their save open adds the sentence on the lights.
  static func sentences(
    of groups: [RereadGroup], isRestore: Bool, changedLighting: Bool = false
  ) -> [String] {
    groups.map {
      sentence(
        of: $0.claim, reports: $0.reports, isAllThatWasSent: groups.count == 1,
        isRestore: isRestore)
        + (changedLighting && addsTheLights(to: $0) ? " " + LightingCopy.lightsMayShowTheOld : "")
    }
  }

  /// What the "Save not confirmed" row says of the device: the sentences
  /// the alert has for `standing`, with the device named where the alert
  /// says "it". `nil` when the alert says nothing of the device, and the
  /// row then says only that the save was not confirmed.
  ///
  /// `isRead`: the device is attached and its last read succeeded
  /// (`DeviceFacts.isRead`). Of a device that is away, or back and not
  /// read, nothing is said in the present tense: the claims of a
  /// disconnection, which say what it held when it was last read and what
  /// it may hold, are the only ones kept.
  ///
  /// `changedLighting`: the write on record changed the lighting
  /// (`DeviceFacts.unconfirmedWriteChangedLighting`).
  public static func rowSentence(
    of standing: SaveStanding, isRead: Bool, changedLighting: Bool = false
  ) -> String? {
    switch standing {
    case .unknown:
      return nil
    case .afterFailure(let report, let claim, let earlier, let isRestore, let restoresBackup):
      guard isRead || isSaidOfADeviceThatIsAway(claim) else { return nil }
      func said(_ claim: DeviceClaim, isNames: Bool) -> String? {
        sentence(
          of: claim, isNames: isNames, isRestore: isRestore && !restoresBackup,
          restoresAutomaticBackup: restoresBackup)
      }
      guard let own = said(claim, isNames: report == .names) else { return nil }
      let lights =
        changedLighting && addsTheLights(to: claim, isNames: report == .names)
        ? LightingCopy.lightsMayShowTheOld : nil
      return
        ([said(earlier, isNames: false), own].compactMap(\.self).map(namingTheDevice)
        + [lights].compactMap(\.self))
        .joined(separator: " ")
    case .reread(let groups, let isRestore):
      guard isRead, !groups.isEmpty else { return nil }
      return sentences(of: groups, isRestore: isRestore, changedLighting: changedLighting)
        .map(namingTheDevice).joined(separator: " ")
    }
  }

  /// The claims that speak of the past or of what may be, and so hold of a
  /// device that is not attached.
  static func isSaidOfADeviceThatIsAway(_ claim: DeviceClaim) -> Bool {
    switch claim {
    case .ranBackupWhenLastRead, .mayHoldNewUnsaved, .mayReturnToOld:
      true
    case .runsBackupAndHasItStored, .runsBackupSaveNeverSent, .runsBackupStoredUnknown, .notRead,
      .holdsNeitherUnsaved, .holdsUnsavedNames, .runsWhatItSaved, .holdsOtherUnsaved,
      .mayLoseWhatWasWritten, .earlierSettingsSaved, .nothing, .callDidNotReturn:
      // The last tells the person to disconnect the device, which one that
      // is away already is.
      false
    }
  }

  /// A sentence of an alert, which follows one that named the device, as it
  /// stands alone in the row.
  private static func namingTheDevice(_ sentence: String) -> String {
    for (said, named) in [
      ("It ", "The device "), ("When it was last read, ", "When the device was last read, "),
      ("The names it has now ", "The names the device has now "),
    ] where sentence.hasPrefix(said) {
      return named + sentence.dropFirst(said.count)
    }
    return sentence
  }

  // MARK: - Internal

  static let ok = AlertText.Button(title: "OK", action: .dismiss)
  static let cancel = AlertText.Button(title: "Cancel", action: .dismiss)
  static let keepDevice = AlertText.Button(title: "Keep Device as It Is", action: .dismiss)
  static let restoreBackup = AlertText.Button(
    title: "Restore Backup…", action: .restoreAutomaticBackup)

  // MARK: - Private

  /// The reason a route carries for a call that was cancelled before
  /// anything was sent: made here from the model's kind, and read by
  /// `didNotStart`.
  static let cancelled = "cancelled"

  /// The reason of a write the model refused because it would send another
  /// QUADRO's settings unasked. Read by the alert, which then does not
  /// call those settings the person's changes.
  static let anotherUnitNotAnswered =
    "the settings are from a backup of a different QUADRO, and the question about that "
    + "was not answered"

  private static func route(for reason: NothingSentReason) -> AlertRoute {
    switch reason {
    case .backupFailed(let text): .backupFailed(text)
    case .other(let text): .nothingSent(text)
    case .cancelled: .nothingSent(cancelled)
    }
  }

  private static func reason(for refusal: WriteRefusal) -> String {
    switch refusal {
    case .notConnected: "the device is not connected"
    case .busy: "the device is busy"
    case .blocked: "a setting has a value that cannot be written"
    case .nothingToWrite: "there is nothing to write"
    case .staleConfirmation:
      "your changes or the device’s settings changed after the review opened"
    case .anotherUnitNotAnswered: anotherUnitNotAnswered
    case .readOnly: "the app was started read-only"
    case .deviceChanged: "the device’s settings changed since the app last read them"
    }
  }
}

/// What the alerts about one failed write are worded from.
private struct Context {
  var failure: WriteFailure?
  var plan: WritePlan?
  var facts: DeviceFacts
  /// What the device was to have: a number whose meaning is its effect's
  /// is worded as that effect has it. Without it every field has its own
  /// format.
  var sent: DraftContent?
  var restoresAutomaticBackup: Bool
  var deviceEqualsBackupNow: Bool?
  var reread: FailureCopy.Reread?
  var restoreStillToWrite: Set<WriteStage>?
  /// The question about another unit's backup is asked before the review
  /// of the draft, which holds that backup's settings with the person's
  /// edits: continuing leads to a write of those edits, not to a restore
  /// that discards them.
  var leadsToTheDraftsReview = false
  var locale: Locale
  var timeZone: TimeZone

  private var wording: Wording { Wording(locale: locale, content: sent) }
  private var isRestore: Bool { plan?.isRestore ?? false }

  /// "write" or "restore": what the alert is about.
  var job: String { isRestore ? "restore" : "write" }

  /// A draft that was being written is kept, and so is the one Restore
  /// Backup… goes back from. Any other restore gave its draft up.
  var keepsDraft: Bool { !isRestore || restoresAutomaticBackup }

  /// Nothing was sent, so nothing was given up: a write's draft is there,
  /// and a restore's if it had one.
  var hasDraftAfterNothingSent: Bool { !isRestore || facts.changeCount > 0 }

  /// What `failure.backup` was taken before: the restore that failed, or,
  /// for Restore Backup…, the write that failed before it.
  private var origin: String { isRestore && !restoresAutomaticBackup ? "restore" : "write" }

  /// `lead` with the reason for it. The model's own reasons are fragments
  /// ("the device did not answer in time") and stand after a colon; the
  /// system's are sentences ("The file couldn’t be saved…") and stand on
  /// their own. Either way there is one full stop.
  /// Why nothing was sent. A write that was cancelled is said as that, and
  /// not as a reason behind a colon. One cancelled between its passes sent
  /// its settings and is a failure (`namesNotSent`), not this.
  func didNotStart(_ reason: String) -> String {
    if reason == FailureCopy.cancelled { return "The \(job) was cancelled before it started." }
    return because("The \(job) did not start", reason)
  }

  func because(_ lead: String, _ reason: String) -> String {
    let closed = reason.hasSuffix(".") ? reason : reason + "."
    return reason.first?.isUppercase == true ? "\(lead). \(closed)" : "\(lead): \(closed)"
  }

  /// The settings were sent, saved and verified in a pass before the names.
  private var settingsPassSucceeded: Bool {
    failure?.report == .names && plan?.passes == [.config, .names]
  }

  /// A names pass was to follow the settings pass that failed.
  private var namesPassNotStarted: Bool {
    failure?.report == .config && plan?.passes == [.config, .names]
  }

  /// "pass 1" in a write of two passes; `nil` in a write of one, and
  /// without the plan.
  private func named(_ backup: Backup) -> String {
    "the backup from \(ReviewModel.dateAndTime(backup.date, locale: locale, timeZone: timeZone))"
  }

  // MARK: What the device holds

  /// What the alert says of the report that failed, as the device was read
  /// after the failure: the sentence of the failure's claim
  /// (`FailureCopy.claim`), or nothing.
  ///
  /// After a write that changed the lighting, a claim that the settings
  /// were sent and are not saved is followed by the sentence on the lights.
  private func holding(_ failure: WriteFailure) -> String? {
    let claim = FailureCopy.claim(for: failure, unsaved: facts.unsavedReports)
    let isNames = failure.report == .names
    guard
      let said = FailureCopy.sentence(
        of: claim, isNames: isNames, isRestore: isRestore && !restoresAutomaticBackup,
        restoresAutomaticBackup: restoresAutomaticBackup,
        // The reason of a call that did not return ends with the advice, and
        // these alerts quote the reason.
        givesAdvice: !(failure.callDidNotReturn && FailureCopy.quotesItsReason(failure.kind)))
    else { return nil }
    guard facts.unconfirmedWriteChangedLighting,
      FailureCopy.addsTheLights(to: claim, isNames: isNames)
    else { return said }
    return said + " " + LightingCopy.lightsMayShowTheOld
  }

  /// What it says of the settings when it is the names pass that failed.
  private func earlierSettings(_ failure: WriteFailure) -> String? {
    FailureCopy.sentence(
      of: FailureCopy.earlierPassClaim(for: failure, plan: plan), isNames: false,
      isRestore: isRestore && !restoresAutomaticBackup,
      restoresAutomaticBackup: restoresAutomaticBackup)
  }

  /// Restore Backup… is offered while there is a backup the device was not
  /// found to equal.
  private func offersRestore(_ failure: WriteFailure) -> Bool {
    failure.deviceEqualsBackup != true
  }

  private func buttons(_ failure: WriteFailure) -> [AlertText.Button] {
    offersRestore(failure)
      ? [FailureCopy.keepDevice, FailureCopy.restoreBackup] : [FailureCopy.keepDevice]
  }

  /// " Restore Backup returns the device to the backup from 23 Nov 2026 at
  /// 14:32:07, before the whole write."
  /// What the app does once a device that went away during a write is
  /// back. What is kept comes first: it is what the person asks.
  private var reads: String {
    keepsDraft
      ? "Your changes are kept. When the QUADRO is connected again, the app reads it and shows"
        + " how it differs."
      : "When the QUADRO is connected again, the app reads it again."
  }

  private func restoreReturns(_ failure: WriteFailure) -> String {
    guard offersRestore(failure) else { return "" }
    let date = ReviewModel.dateAndTime(failure.backup.date, locale: locale, timeZone: timeZone)
    return " Restore Backup… puts back the settings and names from before the \(origin)"
      + " (backup from \(date))."
  }

  /// The second paragraph of a failure in the settings pass.
  private func settingsOutcome(_ failure: WriteFailure) -> String {
    var sentences = [holding(failure)].compactMap(\.self)
    if namesPassNotStarted { sentences.append("The names were not written.") }
    if keepsDraft { sentences.append("Your changes are kept.") }
    return sentences.joined(separator: " ") + restoreReturns(failure)
  }

  // MARK: A failed write

  /// The alert of a failure, by what went wrong. `route` decides only
  /// while there is no failure on record to word it from.
  func failed(_ route: AlertRoute) -> AlertText {
    guard let failure else { return withoutRecord(route) }
    switch failure.kind {
    case .mismatch:
      if failure.report == .names { return namesDiffer(failure) }
      return failure.lastStep == .verifyingSave
        ? savedDifferently(failure) : notAccepted(failure)
    case .readBackFailed:
      return notReadBack(failure)
    case .sendFailed:
      return sendFailed(failure)
    case .notSent:
      return namesNotSent(failure)
    case .disconnected:
      return disconnected(failure)
    }
  }

  private func withoutRecord(_ route: AlertRoute) -> AlertText {
    switch route {
    case .disconnected:
      // The title says what happened; the text does not say it again.
      return AlertText(
        title: "The QUADRO was disconnected during the \(job)",
        paragraphs: [reads],
        buttons: [FailureCopy.ok], defaultButton: 0)
    case .verifyFailed:
      return AlertText(
        title: "The \(job) could not be verified",
        paragraphs: ["The device did not read back what was written."],
        buttons: [FailureCopy.keepDevice], defaultButton: 0)
    default:
      return AlertText(
        title: "The \(job) did not finish",
        paragraphs: ["The app does not know how far the \(job) got."],
        buttons: [FailureCopy.keepDevice], defaultButton: 0)
    }
  }

  // MARK: Verification

  /// The names read back differently, before or after their save.
  private func namesDiffer(_ failure: WriteFailure) -> AlertText {
    let wasSaved = failure.lastStep == .verifyingSave
    var first: [String] = []
    if let mismatch = failure.mismatches.first {
      let answered = value(mismatch.new, mismatch.field)
      let sent = value(mismatch.old, mismatch.field)
      // After the save the read says what the device has, not what it
      // saved: the same form as for settings that were saved.
      first.append(
        (wasSaved
          ? "The names were saved but read back differently:"
            + " \(subject(mismatch.field)) reads \(answered), not \(sent)."
          : "\(capitalized(subject(mismatch.field))) read back as \(answered), not"
            + " \(sent): the name was not saved.")
          + others(failure.mismatches.count - 1, "name", "names"))
    } else {
      first.append("The names read back differently, in a part this app does not show.")
    }

    // That the settings went through is said once, here.
    var second = [earlierSettings(failure), holding(failure)].compactMap(\.self)
    if keepsDraft {
      second.append(
        "Your \(failure.mismatches.count > 1 ? "names are" : "name is") kept in the app.")
    }
    return AlertText(
      title: "The names did not read back correctly",
      paragraphs: [
        first.joined(separator: " "),
        second.joined(separator: " ") + restoreReturns(failure),
      ],
      buttons: buttons(failure), defaultButton: 0)
  }

  /// The read-back before the save differed, so no save was sent.
  private func notAccepted(_ failure: WriteFailure) -> AlertText {
    var first = "The device did not accept the settings; nothing was saved."
    if let mismatch = failure.mismatches.first {
      let read =
        "\(subject(mismatch.field)) read back as \(value(mismatch.new, mismatch.field)), not"
        + " \(value(mismatch.old, mismatch.field))."
      first +=
        " " + capitalized(read) + others(failure.mismatches.count - 1, "setting", "settings")
    } else {
      first += " They read back differently, in a part this app does not show."
    }

    return AlertText(
      title: "The new settings did not read back correctly",
      paragraphs: [first, settingsOutcome(failure)],
      buttons: buttons(failure), defaultButton: 0)
  }

  /// The save was sent and taken, and the read-back after it differed.
  /// "should keep": that a save keeps what was written is not said as a
  /// fact.
  private func savedDifferently(_ failure: WriteFailure) -> AlertText {
    let first: String
    if let mismatch = failure.mismatches.first {
      first =
        "The settings were saved but read back differently: \(subject(mismatch.field)) reads"
        + " \(value(mismatch.new, mismatch.field)), not \(value(mismatch.old, mismatch.field))."
        + others(failure.mismatches.count - 1, "setting", "settings")
    } else {
      first =
        "The settings were saved but read back differently, in a part this app does not show."
    }
    return AlertText(
      title: "The settings were saved but read back differently",
      paragraphs: [first, settingsOutcome(failure)],
      buttons: buttons(failure), defaultButton: 0)
  }

  /// A read-back that failed or was not a valid report: nothing could be
  /// compared, before the save or after it.
  private func notReadBack(_ failure: WriteFailure) -> AlertText {
    let isNames = failure.report == .names
    let what = isNames ? "names" : "settings"
    let wasSaved = failure.lastStep == .verifyingSave
    let first =
      wasSaved
      ? because(
        "The \(what) were saved, but could not be read back after the save", failure.message)
      : because(
        "The \(what) were written, but could not be read back before the save",
        failure.message) + " Nothing was saved."

    var second = [earlierSettings(failure), holding(failure)].compactMap(\.self)
    if isNames, keepsDraft { second.append("Your changes are kept.") }
    return AlertText(
      title: wasSaved
        ? "The saved \(what) could not be read back" : "The \(what) could not be read back",
      paragraphs: [
        first,
        isNames
          ? second.joined(separator: " ")
            + restoreReturns(failure)
          : settingsOutcome(failure),
      ],
      buttons: buttons(failure), defaultButton: 0)
  }

  // MARK: A set or a save that failed

  /// The set threw, the wait before the save was cut short, or the save
  /// threw. Of a save that threw nothing says whether it was taken.
  private func sendFailed(_ failure: WriteFailure) -> AlertText {
    let isNames = failure.report == .names
    let what = isNames ? "names" : "settings"
    var first = [
      because("The \(job) stopped \(during(failure.lastStep, what))", failure.message)
    ]
    switch failure.lastStep {
    case .waiting: first.append("The save was never sent.")
    case .saving: first.append("The device may not have saved them.")
    case .reading, .backingUp, .writing, .verifyingWrite, .verifyingSave: break
    }

    var second = [earlierSettings(failure), holding(failure)].compactMap(\.self)
    if namesPassNotStarted { second.append("The names were not written.") }
    if keepsDraft { second.append("Your changes are kept.") }
    return AlertText(
      title: "The \(job) did not finish",
      paragraphs: [
        first.joined(separator: " "),
        second.joined(separator: " ") + restoreReturns(failure),
      ],
      buttons: buttons(failure), defaultButton: 0)
  }

  /// The names pass ended at its read or its backup, after the settings
  /// pass stored its report. The model does not read the device then. A
  /// write that was cancelled there is said as that, from the model's fact
  /// and not from its message.
  private func namesNotSent(_ failure: WriteFailure) -> AlertText {
    AlertText(
      title: "The \(job) did not finish",
      paragraphs: [
        failure.wasCancelled
          ? "The \(job) was cancelled before the names were written."
          : because(
            "The names were not written: the \(job) stopped"
              + " \(during(failure.lastStep, "names"))", failure.message),
        (FailureCopy.sentence(
          of: .earlierSettingsSaved, isNames: false, isRestore: isRestore,
          restoresAutomaticBackup: restoresAutomaticBackup) ?? "")
          + (keepsDraft ? " Your names are kept in the app." : "")
          + restoreReturns(failure),
      ],
      buttons: buttons(failure), defaultButton: 0)
  }

  /// The device went away during the write. With what the failure says
  /// of pass and step, and never "unplugged", which the app cannot know.
  private func disconnected(_ failure: WriteFailure) -> AlertText {
    let what = failure.report == .config ? "settings" : "names"
    let when = "The QUADRO was disconnected \(during(failure.lastStep, what))"
    var sentences: [String] = []
    switch failure.lastStep {
    case .reading, .backingUp:
      sentences += ["\(when).", "The \(what) were not written."]
    case .writing, .verifyingWrite:
      sentences.append("\(when), before they were saved.")
    case .waiting:
      // "while waiting before saving" names nothing "they" could be.
      sentences.append("The QUADRO was disconnected before the \(what) were saved.")
    case .saving:
      sentences += ["\(when).", "The device may not have saved them."]
    case .verifyingSave:
      sentences += ["\(when).", "The save was sent, but it could not be confirmed."]
    }
    // What it held when it was last read, if it answered once more before
    // it was gone; else what it may hold.
    if let held = holding(failure) { sentences.append(held) }
    if settingsPassSucceeded {
      sentences.append(
        FailureCopy.sentence(
          of: .earlierSettingsSaved, isNames: false, isRestore: isRestore,
          restoresAutomaticBackup: restoresAutomaticBackup) ?? "")
    } else if namesPassNotStarted {
      sentences.append("The names were not written.")
    }
    return AlertText(
      title: "The QUADRO was disconnected during the \(job)",
      paragraphs: [sentences.joined(separator: " "), reads],
      buttons: [FailureCopy.ok], defaultButton: 0)
  }

  /// "while waiting before saving": the step a pass had reached.
  private func during(_ step: WriteStep, _ what: String) -> String {
    switch step {
    case .reading: "while the device was being read"
    case .backingUp: "while the backup was being saved"
    case .writing: "while the \(what) were being written"
    case .verifyingWrite: "while the \(what) were being checked"
    case .waiting: "while waiting before saving"
    case .saving: "while the \(what) were being saved"
    case .verifyingSave: "while the save was being verified"
    }
  }

  // MARK: Reconnection

  /// A device that is back after a failure: one that reports what was
  /// written, unsaved, one that does not, and every other.
  ///
  /// What is said of the device is from the read after the reconnection
  /// (`reread`, `deviceEqualsBackupNow`): the failure's own fact is of the
  /// read after the failure, and a power loss may lie between the two. Of
  /// each report that was sent it says one thing (`FailureCopy.RereadClaim`).
  /// Only a disconnection was an interruption. Without a failure on record,
  /// after a relaunch, and without a comparison, nothing is said of what
  /// the device holds, and the title says only what is on record: that a
  /// save was not confirmed. Whether that write was interrupted, and
  /// whether the device was ever away, the app does not know.
  func reconnected() -> AlertText {
    let notNow = AlertText.Button(title: "Not Now", action: .dismiss)
    guard let failure else {
      // After a relaunch: no record of the write, so nothing to compare the
      // device with and no backup to offer.
      // The title says what is on record; the text says what the app does
      // not know and what to do. With a record that could not be read the
      // app knows of no save at all, and says that instead.
      let unreadable = facts.pendingRecordUnreadable
      return AlertText(
        title: unreadable
          ? "The app’s list of unconfirmed saves could not be read"
          : "A save was not confirmed before the app last quit",
        paragraphs: [
          unreadable
            ? FailureCopy.pendingRecordUnreadable(facts.unsavedReports)
            : "The app no longer knows what that write contained, so it cannot tell whether the"
              + " device still has it.",
          "Choose Write Again… to save the settings the device has now.",
        ],
        buttons: [notNow, .init(title: "Write Again…", action: .writeAgain)], defaultButton: 0)
    }

    let title: String
    switch failure.kind {
    case .disconnected: title = "Reconnected after an interrupted \(job)"
    case .mismatch, .readBackFailed: title = "Reconnected after a \(job) that was not verified"
    case .sendFailed, .notSent: title = "Reconnected after a \(job) that did not finish"
    }
    let backup = "\(capitalized(named(failure.backup))) has the settings from before the \(job)."
    let read = "The device was read again."
    // After a restore that failed, what is still to be written is the
    // backup's, not a draft's: the restore gave the draft up.
    let differs: String
    if let restoreStillToWrite {
      let names = restoreStillToWrite.contains(.names)
      let settings = restoreStillToWrite.contains(.config)
      let what = names && settings ? "settings and names" : names ? "names" : "settings"
      differs =
        restoreStillToWrite.isEmpty
        ? "" : " The \(what) of the backup being restored are still to be written."
    } else {
      differs =
        facts.changeCount > 0
        ? " You have \(ReviewModel.unwrittenChanges(facts.changeCount))." : ""
    }
    var review =
      facts.changeCount > 0
      ? [AlertText.Button(title: "Review Changes…", action: .reviewChanges)] : []
    // A backup still to be restored may differ from the device only where
    // no field shows it: then there is no change to review, and the
    // restore is still to be finished.
    if review.isEmpty, restoreStillToWrite?.isEmpty == false {
      review = [.init(title: "Write Again…", action: .writeAgain)]
    }
    // Restoring is offered until the device reads as the backup again.
    let restore = deviceEqualsBackupNow == true ? [] : [FailureCopy.restoreBackup]
    let untilChosen = "Nothing is written until you choose. \(backup)"

    guard let reread else {
      return AlertText(
        title: title,
        paragraphs: [
          "\(read) It could not be compared with "
            + (isRestore ? "what the restore wrote" : "what was written") + ".\(differs)",
          untilChosen,
        ],
        buttons: [notNow] + restore + review, defaultButton: 0)
    }

    let groups = FailureCopy.rereadGroups(
      reread, after: failure, unsaved: facts.unsavedReports,
      equalsBackupNow: deviceEqualsBackupNow)
    guard !groups.isEmpty else {
      return AlertText(
        title: title,
        paragraphs: ["\(read) The \(job) had written nothing to it.\(differs)", backup],
        buttons: [FailureCopy.ok] + restore + review, defaultButton: 0)
    }

    // One sentence for each claim, about the reports that share it, in the
    // order the reports were sent.
    let claims = groups.map(\.claim)
    let reports = FailureCopy.sentences(
      of: groups, isRestore: isRestore, changedLighting: facts.unconfirmedWriteChangedLighting)
      .joined(separator: " ")

    let isAllHeld = claims.allSatisfy { $0 == .heldAndSaved || $0 == .heldSaveOpen }
    if isAllHeld, claims.contains(.heldSaveOpen) {
      // After a restore, writing again also writes what the restore had
      // not come to.
      let finishes = restoreStillToWrite != nil
      return AlertText(
        title: title,
        paragraphs: [
          "\(read) \(reports)\(finishes ? differs : "")",
          "\(finishes ? "Write again to finish the restore." : "Write again to save them.")"
            + " \(backup)",
        ],
        buttons: [notNow] + restore + [.init(title: "Write Again…", action: .writeAgain)],
        defaultButton: 0)
    }
    if isAllHeld {
      return AlertText(
        title: title, paragraphs: ["\(read) \(reports)\(differs)", backup],
        buttons: [FailureCopy.ok] + restore + review, defaultButton: 0)
    }
    // With a draft to review that is Return's; without one the safe button is.
    return AlertText(
      title: title, paragraphs: ["\(read) \(reports)\(differs)", untilChosen],
      buttons: review.isEmpty ? [notNow] + restore : review + restore + [notNow],
      defaultButton: 0)
  }

  // MARK: Restore from another unit

  /// The question before a backup of another unit is restored.
  func crossUnit(_ confirmation: RestoreConfirmation) -> AlertText {
    let date = ReviewModel.dateAndTime(
      confirmation.backup.date, locale: locale, timeZone: timeZone)
    var unit = "This QUADRO: \(confirmation.targetSerial)"
    if let label = facts.label, !label.isEmpty { unit += " “\(label)”" }

    var second = [
      "A restore replaces all settings and names on this QUADRO, including some this app does"
        + " not show."
    ]
    if let plan {
      second.append(
        "It takes \(ReviewModel.duration(passes: plan.passes.count, of: facts, namesPauses: false))."
      )
    }
    if leadsToTheDraftsReview, facts.changeCount > 0 {
      // The review that follows is the draft's, and writes them.
      second.append(
        "Your \(ReviewModel.unwrittenChanges(facts.changeCount))"
          + " \(facts.changeCount == 1 ? "is" : "are") written with the backup’s settings.")
    } else if confirmation.discardsDraft, facts.changeCount > 0 {
      second.append(
        "Your \(ReviewModel.unwrittenChanges(facts.changeCount)) will be discarded.")
    }
    if confirmation.firmwareDiffers {
      second.append(
        "The backup was taken on firmware \(confirmation.backup.firmware); this QUADRO runs"
          + " \(confirmation.targetFirmware). Settings may be laid out differently on that"
          + " firmware.")
    }
    return AlertText(
      title: "Restore a backup from a different QUADRO?",
      paragraphs: [
        "Backup: \(confirmation.sourceSerial), \(date). \(unit).", second.joined(separator: " "),
      ],
      buttons: [
        FailureCopy.cancel, .init(title: "Continue to Review…", action: .continueToReview),
      ],
      defaultButton: 0)
  }

  // MARK: Fields and values

  /// "Fan 1’s maximum power", "Fan 1’s name", "Sensor 1 offset".
  private func subject(_ field: FieldID) -> String {
    switch field {
    case .fan(let fan, _): "\(FieldLabels.fan(fan))’s \(FieldLabels.inSentence(field))"
    case .sensorOffset, .sensorName, .strip, .light: FieldLabels.label(field, in: sent)
    }
  }

  private func value(_ value: FieldValue, _ field: FieldID) -> String {
    switch value {
    case .number(let raw): wording.value(raw, of: field)
    case .flag(let isOn): isOn ? "On" : "Off"
    case .mode(let mode): FieldLabels.mode(mode)
    case .source(let source): FieldLabels.source(source)
    case .text(let name): "“\(name)”"
    case .effect(let kind): FieldLabels.effect(kind)
    case .lightSource(let source): FieldLabels.lightSource(source)
    }
  }

  /// " 2 other settings also read back differently."
  private func others(_ count: Int, _ one: String, _ many: String) -> String {
    guard count > 0 else { return "" }
    return " \(count) other \(count == 1 ? one : many) also read back differently."
  }

  private func capitalized(_ text: String) -> String {
    text.prefix(1).uppercased() + text.dropFirst()
  }
}
