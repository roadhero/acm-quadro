import Foundation
import QuadroAppCore

/// The header's second line for each device state.
public enum SubtitleCopy {
  /// With no device in the window at all.
  public static let noDevice = "No device"

  static let saveNotConfirmed = "save to permanent memory not confirmed"

  /// The line with the device's label before it: "Workstation loop · 2
  /// unwritten changes".
  public static func text(_ device: DeviceFacts, locale: Locale, timeZone: TimeZone) -> String {
    let status = status(device, locale: locale, timeZone: timeZone)
    guard let label = device.label, !label.isEmpty else { return status }
    return "\(label) · \(status)"
  }

  /// What the device's state is, in words: parts joined by " · ", the
  /// first with a capital. The changes still to write stay in the line
  /// beside what became of the last write. While a save is not confirmed it
  /// says so and never "In sync". The offline time is `settingsReadAt`.
  public static func status(_ device: DeviceFacts, locale: Locale, timeZone: TimeZone) -> String {
    var parts: [String] = []
    switch device.state {
    case .connecting:
      // Read before: its page is on show, and this is a second read.
      return device.hasSettings ? DeviceStateCopy.readingAgainSubtitle : "Reading the QUADRO…"
    case .unreadable:
      return "Device could not be read"
    case .writing:
      return "Writing to the device…"
    case .offline:
      var offline = "Disconnected"
      if let readAt = device.settingsReadAt {
        let time = readTime(readAt, today: device.today, locale: locale, timeZone: timeZone)
        offline += " — last read \(time)"
      }
      parts.append(offline)
      if device.changeCount > 0 { parts.append("changes kept") }
      if device.saveNotConfirmed { parts.append(saveNotConfirmed) }
    case .inSync, .draftPending, .verifyFailed, .writeIncomplete:
      // Read Again, or the read before a review: its settings stay on show.
      if device.isReadingAgain { return DeviceStateCopy.readingAgainSubtitle }
      if let changes = changes(device.changeCount) { parts.append(changes) }
      if device.saveNotConfirmed {
        parts.append(saveNotConfirmed)
      } else {
        switch device.state {
        case .verifyFailed: parts.append("last write not verified")
        case .writeIncomplete: parts.append("last write did not finish")
        case .draftPending: if parts.isEmpty { parts.append("unwritten changes") }
        case .inSync: if parts.isEmpty { parts.append("in sync with device") }
        case .connecting, .unreadable, .writing, .offline: break
        }
      }
    }
    let line = parts.joined(separator: " · ")
    return line.prefix(1).uppercased() + line.dropFirst()
  }

  /// A time of day in the locale's format, with seconds: "14:02:11".
  public static func clockTime(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
    date.formatted(
      Date.FormatStyle(date: .omitted, time: .standard, locale: locale, timeZone: timeZone))
  }

  /// When something was read, for a sentence that is shown later: the time
  /// of day when `date` is of the day `today` is in, and the date with it
  /// when it is not, "23 Nov 2026 at 14:02:11", so that yesterday's read
  /// does not read as today's. The day is the time zone's. Without `today`
  /// no day is known, and the time stands alone.
  public static func readTime(
    _ date: Date, today: Date?, locale: Locale, timeZone: TimeZone
  ) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    guard let today, !calendar.isDate(date, inSameDayAs: today) else {
      return clockTime(date, locale: locale, timeZone: timeZone)
    }
    return ReviewModel.dateAndTime(date, locale: locale, timeZone: timeZone)
  }

  /// "1 unwritten change", "3 unwritten changes"; `nil` for none.
  static func changes(_ count: Int) -> String? {
    guard count > 0 else { return nil }
    return count == 1 ? "1 unwritten change" : "\(count) unwritten changes"
  }
}
