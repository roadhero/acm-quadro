import Foundation

/// What the app says of a state of the device, wherever it says it: one
/// sentence for one state. A subtitle may be shorter (`SubtitleCopy`); a
/// refusal, a help tag and a disabled review say these.
public enum DeviceStateCopy {
  /// A write or a restore is running.
  public static let beingWritten = "The device is being written."
  /// The device is away.
  public static let notConnected = "The device is not connected."
  /// The app reads the device again, on Read Again or before a review.
  public static let beingReadAgain = "The device is being read again."
  /// The header's second line meanwhile.
  public static let readingAgainSubtitle = "Reading the QUADRO again…"

  /// A sentence as a help tag has it: without its full stop.
  public static func tag(_ sentence: String) -> String {
    sentence.hasSuffix(".") ? String(sentence.dropLast()) : sentence
  }

  /// A device that is listed and has stopped sending readings: since when,
  /// as `time` words it ("14:04:16", with its date on another day).
  public static func noReadingsSince(_ time: String?) -> String {
    guard let time else { return "No readings have arrived yet." }
    return "No readings have arrived since \(time). The readings shown are from then."
  }

  /// After a relaunch with a save that was not confirmed, when the backup
  /// taken before that write is known: the row's sentence. `date` is the
  /// backup's, as `ReviewModel.dateAndTime` words it.
  ///
  /// It may be shown only when all three hold, and whoever wires it is held
  /// to them:
  /// - the pending record points to the backup taken before the FIRST part
  ///   of that write, so that restoring it undoes the whole write;
  /// - that backup still loads;
  /// - the session can write (not read-only, the device attached and read).
  /// Otherwise the row says its first sentence alone, as it does today.
  /// The record names the backup taken before that write and the store no
  /// longer has it: said after the row's first sentence, with no button.
  public static let backupBeforeThatWriteGone =
    "The backup made before that write is no longer on this Mac."

  public static func unconfirmedSaveWithBackup(date: String, isRead: Bool) -> String {
    "The last write may not be in permanent memory"
      + (isRead ? ", so the device may lose it when it next loses power." : ".")
      + " Restore Backup… puts back the settings and names from before that write (backup from"
      + " \(date))."
  }
}
