import Foundation
import QuadroAppCore
import QuadroKit

/// What the review of a write says while a restore that failed is on record
/// for the device: that writing finishes it, with which reports, or that
/// the draft was edited since and the restore is given up.
///
/// Nothing here says what the device holds beyond what it was last read to
/// hold, and nothing says what the device does with what it is sent.
public enum RestoreFinishCopy {
  /// What stands of the failed restore when the draft is reviewed.
  public enum Standing: Equatable, Sendable {
    /// Writing finishes the restore: `passes` are sent as the backup of
    /// `date` holds them, byte for byte. Empty when nothing is left to send.
    case finishes(backup: Date, passes: [WriteStage])
    /// The draft was edited since: writing sends the draft's settings, not
    /// the backup of `date`.
    case givenUp(backup: Date)
    /// The backup is not among the backups the app can read, so the restore
    /// cannot be finished: writing stores what the device with `serial`
    /// reports, or with changes in the draft sends those.
    case backupGone(UnfinishedRestore, on: String)
  }

  /// The standing of the restore that failed on `device`; `nil` without one.
  @MainActor public static func standing(of device: DeviceModel) -> Standing? {
    if let unfinished = device.restoreToFinish {
      return .finishes(backup: unfinished.backup.date, passes: unfinished.passes)
    }
    if let restore = device.unfinishedRestore, case .backupGone = restore.standing {
      return .backupGone(restore, on: device.id)
    }
    return device.restoreGivenUp.map { .givenUp(backup: $0.date) }
  }

  /// "Finish restoring the backup from 21 Nov 2026 at 09:41:55?"
  static func title(backup date: Date, locale: Locale, timeZone: TimeZone) -> String {
    "Finish restoring the backup from \(named(date, locale: locale, timeZone: timeZone))?"
  }

  /// What confirming sends to finish the restore. The names alone are sent
  /// only where the device was read to hold the backup's settings; that
  /// read is all the sentence claims.
  static func finishes(passes: [WriteStage]) -> [String] {
    let notFinished = "The restore of this backup did not finish."
    if passes == [.names] {
      return [
        notFinished,
        "When it was last read the device had the backup’s settings, so only the backup’s names"
          + " are written.",
      ]
    }
    return [
      notFinished,
      "Writing again writes the backup’s settings and names, including settings this app does"
        + " not show.",
    ]
  }

  /// What confirming sends once the draft no longer equals the backup.
  static func givenUp(backup date: Date, locale: Locale, timeZone: TimeZone) -> [String] {
    [
      "The restore of the backup from \(named(date, locale: locale, timeZone: timeZone)) did not"
        + " finish, and the settings were edited since.",
      "Confirming writes the settings as listed, not the backup: the restore is abandoned,"
        + " and settings this app does not show are written back unchanged.",
    ]
  }

  private static func named(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
    ReviewModel.dateAndTime(date, locale: locale, timeZone: timeZone)
  }
}

/// What the status row says while the device is read before a review: its
/// last read was older than something the app had sent it.
public enum ReadFirstCopy {
  static let reading = "Reading the device…"
}
