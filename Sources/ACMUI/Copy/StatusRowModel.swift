import Foundation
import QuadroAppCore
import QuadroKit

/// What the status row under the header says and offers.
public struct StatusRowModel: Equatable, Sendable {
  /// A block on another page, and the button that goes there.
  public struct OtherPage: Equatable, Sendable {
    public var page: Page
    public var text: String
    public var button: String

    public init(page: Page, text: String, button: String) {
      self.page = page
      self.text = text
      self.button = button
    }
  }

  public var tone: Tone
  /// The emphasised start of the row; empty for a row that is all `text`.
  public var head: String
  public var text: String
  /// Where "Show" moves the focus; `nil` for a row without the button.
  public var showTarget: FocusTarget?
  /// The issues of the page beside the one shown.
  public var moreCount: Int
  public var otherPage: OtherPage?
  /// The buttons of the "Save not confirmed" row: `.writeAgain` is
  /// "Write Again…", `.restoreAutomaticBackup` is "Restore Backup…".
  public var actions: [AlertAction]

  public init(
    tone: Tone, head: String = "", text: String = "", showTarget: FocusTarget? = nil,
    moreCount: Int = 0, otherPage: OtherPage? = nil, actions: [AlertAction] = []
  ) {
    self.tone = tone
    self.head = head
    self.text = text
    self.showTarget = showTarget
    self.moreCount = moreCount
    self.otherPage = otherPage
    self.actions = actions
  }

  /// "and 2 more", the button that opens the page's issue list.
  public var moreText: String? { moreCount > 0 ? "and \(moreCount) more" : nil }

  /// The row of its own that stays while a report was sent without a
  /// confirmed save and no write is running: after a reconnection, a
  /// relaunch, or "Keep Device as It Is". Restoring is offered only when the
  /// failed write left its backup.
  ///
  /// What it says of the device is what the alert about the failed write
  /// says of it: the sentences of `device.saveStanding`
  /// (`FailureCopy.rowSentence`). Where the alert says nothing of the
  /// device, after a relaunch, or of a device that is away or could not be
  /// read, the row says that the save was not confirmed, and of a device
  /// that is attached and read that it may lose what was written. With a record of unconfirmed saves that
  /// could not be read it says that, and asserts no save.
  ///
  /// After a relaunch the record may name the backup taken before that
  /// write. "Restore Backup…" is offered for it, and the row names its
  /// date, only while the store has that backup and the session can write:
  /// not read-only, and the device attached and read. A backup the record
  /// names and the store no longer has is said to be gone, with no button.
  public static func saveNotConfirmed(
    _ device: DeviceFacts, locale: Locale = .autoupdatingCurrent,
    timeZone: TimeZone = .autoupdatingCurrent
  ) -> StatusRowModel? {
    guard device.saveNotConfirmed else { return nil }
    let canWrite = device.isRead && !device.isReadOnly
    let onRecord = canWrite ? device.backupOnRecordDate : nil
    var text: String
    // Nothing of this run says what the write sent: the record alone. The
    // sentence on the lights is then said from it, of a device that was
    // read and whose record can be read.
    var saysTheLightsFromTheRecord = false
    if let said = FailureCopy.rowSentence(
      of: device.saveStanding, isRead: device.isRead,
      changedLighting: device.unconfirmedWriteChangedLighting)
    {
      text = said
    } else if device.pendingRecordUnreadable {
      text = FailureCopy.pendingRecordUnreadable(device.unsavedReports)
    } else if let onRecord {
      saysTheLightsFromTheRecord = true
      text = DeviceStateCopy.unconfirmedSaveWithBackup(
        date: ReviewModel.dateAndTime(onRecord, locale: locale, timeZone: timeZone),
        isRead: device.isRead)
    } else {
      saysTheLightsFromTheRecord = true
      text =
        "The last write may not be in permanent memory"
        + (device.isRead ? ", so the device may lose it when it next loses power." : ".")
        + (device.backupGoneDate == nil ? "" : " " + DeviceStateCopy.backupBeforeThatWriteGone)
    }
    if saysTheLightsFromTheRecord, device.isRead, device.unconfirmedWriteChangedLighting {
      text += " " + LightingCopy.lightsMayShowTheOld
    }
    return StatusRowModel(
      tone: .warning, head: "Save not confirmed.", text: text,
      actions: device.hasAutomaticBackup || onRecord != nil
        ? [.writeAgain, .restoreAutomaticBackup] : [.writeAgain])
  }

  /// The row about the device that stands above its pages: about a restore
  /// that was not finished when there is one, and else about a save that
  /// was not confirmed. The restore has the row to itself, with something
  /// unsaved on record or with nothing: the reports count as unsaved
  /// because of it, and "the last write's save" would name the wrong thing.
  /// It names its backup by date, hence the locale and the time zone.
  public static func deviceRow(
    _ device: DeviceFacts, locale: Locale, timeZone: TimeZone
  ) -> StatusRowModel? {
    unfinishedRestore(device, locale: locale, timeZone: timeZone)
      ?? saveNotConfirmed(device, locale: locale, timeZone: timeZone)
  }

  /// The row about a restore that was begun on the device and not finished,
  /// with nothing unsaved on record or with something: what stands of it and
  /// what writing does about it (`UnfinishedRestoreCopy`). `nil` without
  /// one, and while a write is running. Started read-only the app offers
  /// no write, and the row says why.
  public static func unfinishedRestore(
    _ device: DeviceFacts, locale: Locale, timeZone: TimeZone
  ) -> StatusRowModel? {
    guard let restore = device.unfinishedRestore else { return nil }
    if case .writing = device.state { return nil }
    // Read-only the row names no way out: each is a write, and none is offered.
    var text = UnfinishedRestoreCopy.row(
      of: restore, on: device.serial, draftHasChanges: device.changeCount > 0,
      offersWrite: !device.isReadOnly, locale: locale, timeZone: timeZone)
    if device.isReadOnly { text += " " + ReadOnlyCopy.nothingIsSent }
    var actions: [AlertAction] = []
    if !device.isReadOnly {
      actions = device.hasAutomaticBackup ? [.writeAgain, .restoreAutomaticBackup] : [.writeAgain]
    }
    return StatusRowModel(
      tone: .warning, head: UnfinishedRestoreCopy.head, text: text, actions: actions)
  }

  /// The one row of `page`. The device's state decides first: offline, being
  /// read and unreadable have rows of their own, whatever content an
  /// earlier read left. Then, in order: a refused entry, the top issue of
  /// the page (`IssueCopy.ranked`), an info notice, settings that changed
  /// while the device was away, an empty channel, clear.
  ///
  /// An issue is the page's when `IssueCopy.belongs` says so: a follower's
  /// issue is also its leader's page's, where its caption stands, and is
  /// worded there with the follower named. The page is never clear while
  /// one is shown on it.
  ///
  /// `issues` are all of the draft's and `content` is the draft's.
  /// `deviceContent` is what the device holds: its start boost, not the
  /// draft's, decides what an empty channel reports. Without it the draft's
  /// is taken. The offline time is `settingsReadAt`, never `lastReportAt`.
  public static func make(
    page: Page, device: DeviceFacts, issues: [DraftIssue], content: DraftContent?,
    notice: PageNotice?, live: StatusReport?, locale: Locale, timeZone: TimeZone,
    deviceContent: DraftContent? = nil
  ) -> StatusRowModel {
    switch device.state {
    case .offline:
      return offline(device, locale: locale, timeZone: timeZone)
    case .connecting where content == nil:
      return reading
    case .unreadable:
      return StatusRowModel(tone: .blocked, text: "The device could not be read.")
    // Read again with its page on show: the row goes on saying what it
    // said. That it is being read is the header's second line.
    case .connecting, .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete:
      break
    }
    // Read, by its state, yet without content: nothing can be said of the page.
    guard let content else { return reading }

    var row = primary(
      page: page, device: device, issues: issues, content: content, notice: notice, live: live,
      locale: locale, timeZone: timeZone, deviceContent: deviceContent ?? content)
    if let block = issues.first(where: {
      $0.severity == .block && !IssueCopy.belongs($0, to: page)
    }) {
      let other = IssueCopy.page(of: block)
      let name = FieldLabels.page(other)
      row.otherPage = OtherPage(
        page: other,
        text: other == .sensors ? "The Sensors page has a problem." : "\(name) has a problem.",
        button: "Go to \(name)")
    }
    return row
  }

  // MARK: - Private

  private static func offline(
    _ device: DeviceFacts, locale: Locale, timeZone: TimeZone
  ) -> StatusRowModel {
    var sentences: [String] = []
    if let readAt = device.settingsReadAt {
      let time = SubtitleCopy.readTime(
        readAt, today: device.today, locale: locale, timeZone: timeZone)
      sentences.append("Showing the settings read at \(time).")
    }
    sentences.append(
      device.changeCount > 0 ? "Editing is paused; your changes are kept." : "Editing is paused.")
    return StatusRowModel(
      tone: .neutral, head: "Disconnected.", text: sentences.joined(separator: " "))
  }

  private static let reading = StatusRowModel(tone: .neutral, text: "Reading the QUADRO…")

  private static func primary(
    page: Page, device: DeviceFacts, issues: [DraftIssue], content: DraftContent,
    notice: PageNotice?, live: StatusReport?, locale: Locale, timeZone: TimeZone,
    deviceContent: DraftContent?
  ) -> StatusRowModel {
    if case .refused(let sentence, let ofTypedValue) = notice {
      return StatusRowModel(
        tone: .blocked, head: ofTypedValue ? "Not accepted." : "", text: sentence)
    }

    // Within a rank the page's own fan comes before a follower shown on it.
    let shown = issues.filter { IssueCopy.belongs($0, to: page) }
    let here = IssueCopy.ranked(
      shown.filter { IssueCopy.page(of: $0) == page }
        + shown.filter { IssueCopy.page(of: $0) != page })
    if let top = here.first {
      let isBlock = top.severity == .block
      let head = IssueCopy.head(
        top, in: content, locale: locale, namesFan: IssueCopy.page(of: top) != page)
      return StatusRowModel(
        tone: isBlock ? .blocked : .warning, head: (isBlock ? "Cannot write: " : "") + head,
        showTarget: IssueCopy.target(top, in: content, on: page),
        // A block a follower has from its leader is the leader's problem,
        // counted once.
        moreCount: here.count(where: { $0.severity != .block })
          + IssueCopy.countedBlocks(here, in: content).count - 1)
    }

    if case .info(let sentence) = notice {
      return StatusRowModel(tone: .clear, text: sentence)
    }
    if device.deviceChangedWhileAway {
      return StatusRowModel(
        tone: .neutral, text: "The device’s settings differ from the last time the app read them.")
    }
    if let row = emptyChannel(
      page: page, device: device, live: live, locale: locale, deviceContent: deviceContent)
    {
      return row
    }

    // Nothing is wrong on the page, and its readings are not the
    // device's of now: that is said where "no problems" would be.
    if let stopped = device.readingsRefusal(locale: locale, timeZone: timeZone) {
      return StatusRowModel(tone: .warning, text: stopped)
    }
    let canBeWritten =
      device.state == .draftPending && device.changeCount > 0
      && !issues.contains { $0.severity == .block }
    return StatusRowModel(
      tone: .clear,
      text: "No problems on this page." + (canBeWritten ? " Your changes can be written." : ""))
  }

  /// A fan page whose channel is driven and neither turns nor draws current,
  /// by a report that is not stale.
  private static func emptyChannel(
    page: Page, device: DeviceFacts, live: StatusReport?, locale: Locale,
    deviceContent: DraftContent?
  ) -> StatusRowModel? {
    guard case .fan(let fan) = page, let live, !device.liveIsStale else { return nil }
    let readings = live.fans
    guard readings.indices.contains(fan) else { return nil }
    let reading = readings[fan]
    guard reading.rpm == 0, reading.current == 0, reading.power > 0 else { return nil }

    var text = "No fan is connected, or it is not turning."
    // Observed, cause not established: "may".
    let fans = deviceContent?.config.fans ?? []
    if fans.indices.contains(fan), fans[fan].setup.startBoost {
      text += " With start boost on, the device may then show 100\u{00A0}%."
    }
    let power = ReadingFormat.power(reading.power, locale: locale)
    return StatusRowModel(
      tone: .neutral, head: "0\u{00A0}rpm and 0\u{00A0}A at \(power)\u{00A0}% fan power.", text: text)
  }
}
