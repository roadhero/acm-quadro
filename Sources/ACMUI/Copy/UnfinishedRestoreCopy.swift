import Foundation
import QuadroAppCore
import QuadroKit

/// What the app says of a restore that was begun and is not known to have
/// ended (`DeviceModel.unfinishedRestore`): in the row above the pages, in
/// the alert after a relaunch, and in the review of the write that ends it.
///
/// Everything is said from the fact alone. After a relaunch the app knows
/// which backup was being restored and what the device reports now; it does
/// not know what was sent, or when. So nothing here says what the device
/// holds beyond what a read proved: with only the names left to send, that
/// the device reports the backup's settings; otherwise that it may hold part
/// of the backup. The backup is named by its own date, which is on record;
/// when the restore failed is not.
public enum UnfinishedRestoreCopy {
  /// The head of the row.
  static let head = "Restore not finished."
  /// The title of the alert after a relaunch.
  static let alertTitle = "A restore was not finished"
  /// Said wherever more of the backup than was read may be on the device.
  static let mayHoldPart = "The device may have part of that backup."

  /// "the backup from 21 Nov 2026 at 09:41:55", and for a backup of another
  /// unit than `serial`'s "… of QUADRO 01235-20418".
  static func backup(
    of restore: UnfinishedRestore, on serial: String, locale: Locale, timeZone: TimeZone
  ) -> String {
    let date = ReviewModel.dateAndTime(restore.date, locale: locale, timeZone: timeZone)
    let unit = restore.backupSerial == serial ? "" : " of QUADRO \(restore.backupSerial)"
    return "the backup from \(date)\(unit)"
  }

  /// "settings and names", "names" or "settings": what `passes` send.
  static func reports(_ passes: [WriteStage]) -> String {
    let names = passes.contains(.names)
    let settings = passes.contains(.config)
    return names && settings ? "settings and names" : names ? "names" : "settings"
  }

  /// What stands of the restore, for the device with `serial`: one to three
  /// sentences that name the backup, say what is still to be written or
  /// why nothing of it can be, and what of it the device may hold.
  static func standing(
    of restore: UnfinishedRestore, on serial: String, locale: Locale, timeZone: TimeZone
  ) -> [String] {
    let backup = backup(of: restore, on: serial, locale: locale, timeZone: timeZone)
    switch restore.standing {
    case .finishable(let passes) where passes == [.names]:
      // The read that left only the names to send is what proves this.
      return [
        "The restore of \(backup) was not finished: the device has the backup’s settings;"
          + " its names are still to be written."
      ]
    case .finishable(let passes):
      return [
        "The restore of \(backup) was not finished: its \(reports(passes)) are still to be"
          + " written.",
        mayHoldPart,
      ]
    case .givenUp:
      return [
        "The restore of \(backup) was not finished, and the settings were edited since.",
        mayHoldPart,
      ]
    case .backupGone(let reason):
      let gone =
        "The restore of \(backup) cannot be finished: the app can no longer read that backup."
      return [gone] + (reason.map { [sentence($0)] } ?? []) + [mayHoldPart]
    }
  }

  /// What a write sends once the restore is no longer being finished: the
  /// draft, when it has changes, and else what the device reports. "should
  /// store": that a save keeps what was written is not said as a fact.
  /// `isShort` is for the row, which has less room: the same claim
  /// without the list of what is written.
  static func writeSends(draftHasChanges: Bool, isShort: Bool = false) -> String {
    if draftHasChanges {
      return isShort
        ? "Writing your changes abandons the restore."
        : "If you write now, the settings as shown are written and the restore is abandoned."
    }
    return isShort
      ? "Write Again… should save what the device has now."
      : "Write Again… writes the settings and names the device has now, which should save them."
  }

  /// What writing does about it, and the other way there is, for the
  /// alert. Every one is a write: a session that sends nothing is told none
  /// of them. The row says only what its button does: with the other way
  /// too it would be over its limit of 45 words, and the alert that
  /// comes with the row has said it.
  static func wayOut(of restore: UnfinishedRestore, draftHasChanges: Bool) -> [String] {
    switch restore.standing {
    case .finishable(let passes):
      return [
        "Write Again… finishes it by writing the backup’s \(reports(passes))."
      ]
    case .givenUp:
      return [
        writeSends(draftHasChanges: draftHasChanges),
        "To finish the restore instead, restore that backup from the Device page.",
      ]
    case .backupGone:
      return [
        writeSends(draftHasChanges: draftHasChanges),
        "To put a backup on the device instead, restore one from the Device page.",
      ]
    }
  }

  /// The row's sentence: what stands, and what a write does where that is
  /// not the finishing of the restore. Without `offersWrite`, in a session
  /// that sends nothing, what stands and no more.
  static func row(
    of restore: UnfinishedRestore, on serial: String, draftHasChanges: Bool, offersWrite: Bool,
    locale: Locale, timeZone: TimeZone
  ) -> String {
    var sentences = standing(of: restore, on: serial, locale: locale, timeZone: timeZone)
    switch restore.standing {
    case .finishable: break
    case .givenUp, .backupGone:
      // What the row's button does. The other way, a restore from the
      // Device page, is said in the alert, which has the room.
      if offersWrite {
        sentences.append(writeSends(draftHasChanges: draftHasChanges, isShort: true))
      }
    }
    return sentences.joined(separator: " ")
  }

  /// The alert when a device is read after a relaunch and a restore is on
  /// record for it. Nothing is written by dismissing it; the row stays.
  public static func alert(
    for restore: UnfinishedRestore, facts: DeviceFacts, locale: Locale, timeZone: TimeZone
  ) -> AlertText {
    // Among several devices it says which one, as every alert about one
    // device does.
    let title =
      facts.listedDevices > 1 ? "\(FailureCopy.name(of: facts)): \(alertTitle)" : alertTitle
    let wayOut = wayOut(of: restore, draftHasChanges: facts.changeCount > 0)
    return AlertText(
      title: title,
      paragraphs: [
        standing(of: restore, on: facts.serial, locale: locale, timeZone: timeZone)
          .joined(separator: " "),
        (wayOut + ["Nothing is written until you choose."]).joined(separator: " "),
      ],
      buttons: [
        .init(title: "Not Now", action: .dismiss),
        .init(title: "Write Again…", action: .writeAgain),
      ], defaultButton: 0)
  }

  /// The title of the review of the write that stores what the device
  /// reports, where the restore cannot be finished.
  static let storeTitle = "Save what the device has now?"

  /// What confirming sends when the draft has no change to list: what the
  /// device reports. "should store": as every write again says it.
  static let storesReports =
    "Writing again writes the settings and names the device has now, which should save them;"
    + " the restore is abandoned."

  /// The paragraph of that review: why the restore is not finished, and
  /// what confirming sends.
  static func storesWhatTheDeviceReports(
    _ restore: UnfinishedRestore, on serial: String, locale: Locale, timeZone: TimeZone
  ) -> [String] {
    standing(of: restore, on: serial, locale: locale, timeZone: timeZone) + [storesReports]
  }

  /// A reason as a sentence of its own.
  private static func sentence(_ reason: String) -> String {
    let closed = reason.hasSuffix(".") ? reason : reason + "."
    return closed.prefix(1).uppercased() + closed.dropFirst()
  }
}

/// Sentences that name a way out where the app has none of its own.
public enum WayOutCopy {
  /// While a serial is listed more than once: which, and what the app does
  /// about it.
  public static func repeatedSerial(_ serials: [String]) -> String {
    let named = serials.sorted()
    let which =
      named.count == 1
      ? "the serial \(named[0])" : "the serials \(NameInput.list(named))"
    return "More than one connected device gives \(which)."
      + " Only the first one listed is shown and used."
  }

  /// The whole notice after a file of settings alone was imported.
  public static func importedSettingsOnly(serial: String, firmware: Int) -> String {
    "Imported 1 backup. Nothing was written to the device. "
      + rawImport(serial: serial, firmware: firmware)
  }

  /// For a device that cannot be read again and again: what can put
  /// settings back when the app cannot.
  public static let unreadableAgain =
    "If this keeps happening, this app cannot put settings back on the device."
    + " The vendor’s software may be able to."

  /// After a file of settings alone was imported: such a file names no
  /// unit and no firmware, and the backup made of it was given the
  /// connected unit's.
  public static func rawImport(serial: String, firmware: Int) -> String {
    "The file has settings only and names no QUADRO. The backup is listed under the connected"
      + " QUADRO’s serial, \(serial), and firmware, \(firmware)."
  }
}
