import Foundation
import Observation
import QuadroAppCore
import QuadroKit

/// The write and restore flows: from the request through the review to the
/// outcome. `confirm` is the only place the app writes to a device.
///
/// A review is opened only here, and what it showed is kept: the draft and
/// what the device held. `confirm` sends only what a review opened here
/// still shows. A sheet that something else put up is not a review of
/// anything, and confirming it writes nothing.
@MainActor @Observable public final class FlowController {
  /// A write or a restore that ended written, saved and verified.
  public struct Written: Equatable, Sendable {
    public var serial: String
    /// What was sent: its passes are the ones that ran.
    public var plan: WritePlan
    /// The backups stored during this write, newest first.
    public var backups: [Backup]
    /// It changed a byte of the lighting, as the review it was confirmed
    /// from showed the device.
    public var changedLighting = false
  }

  /// The last write, once it is written and verified; `nil` from the moment
  /// the next review opens. The write sheet is done when this names its
  /// device, and only then: a device that is no longer `.writing` has not
  /// thereby been written.
  public private(set) var written: Written?

  /// Why the last confirmation of the review that is open wrote nothing;
  /// `nil` from the moment a review opens until one is refused, and once
  /// it is closed. The review sheet shows it.
  public private(set) var reviewRefusal: String?

  /// What a review showed when it opened.
  private struct Reviewed: Equatable {
    var serial: String
    var kind: ReviewKind
    var draft: DraftContent?
    var device: DraftContent?
    /// The restore confirming a draft would finish, with its passes: they
    /// follow from bytes of the device that no field of `device` shows.
    var finishing: RestoreToFinish?

    @MainActor init(_ kind: ReviewKind, of device: DeviceModel) {
      self.serial = device.id
      self.kind = kind
      self.draft = device.draft.content
      self.device = device.draft.device
      switch kind {
      case .draft, .resave: self.finishing = device.restoreToFinish
      case .restore, .automaticRestore: break
      }
    }
  }

  /// A write or a restore of one device that was confirmed and did not end
  /// written: what its alerts are worded from.
  private struct Attempt {
    var plan: WritePlan
    /// What the device was to hold: the draft as it was confirmed, or the
    /// backup. The draft may have been edited since.
    var sent: DraftContent
    var restoresAutomaticBackup: Bool
    /// What was to be sent changed a byte of the lighting, as the device
    /// was last read before the write.
    var changedLighting: Bool
    /// The device's last read when the failure of this attempt was put on
    /// record: the failure's own read, or the one before the write when the
    /// device did not answer after it. A later read is another value.
    var readAtFailure: DeviceSnapshot?
  }

  /// A try that sent nothing: see `tries`.
  private struct Try {
    var alert: AlertRoute
    var serial: String
    var attempt: Attempt
  }

  /// Stands between a serial and a reason in the payload of an alert about
  /// a write that sent nothing: see `conclude`. Never shown.
  private static let serialSeparator: Character = "\u{1F}"

  private let model: AppModel
  private let window: WindowState
  private let environment: UIEnvironment
  /// The serial of the device a confirmed write is running on.
  private var confirming: String?
  /// When the running write was confirmed, in seconds on the environment's
  /// clock that only moves forward, and what it sends.
  private var writeStarted: (at: TimeInterval, plan: WritePlan)?
  /// How long a write of a plan may run before it is overdue, in seconds:
  /// every call to the device at its deadline, the pauses before the saves,
  /// and a margin. `nil` while the app does not know the session's
  /// deadline; no write is overdue then, and quitting waits for it.
  ///
  /// To be set where the root is made, from the deadline the session's
  /// environment carries, once that deadline exists.
  public var writeTimeLimit: (@MainActor (WritePlan) -> TimeInterval)?

  /// The most calls to the device one pass of a write makes: the two reads
  /// it starts with, the set, the save, a read-back after each, tried
  /// twice, and the wait for a status report after the set and after the
  /// save.
  nonisolated static let callsOfAPass = 10

  /// `writeTimeLimit` for the models' environment: for each pass every
  /// call at the session's deadline, the waits of the pass and the pause
  /// before each second try of a read-back, and one deadline more as a
  /// margin. `nil` for an environment without a deadline, whose writes
  /// are never overdue.
  ///
  /// A call that passes its deadline ends the write by itself. Only a
  /// write that has outlasted every one of its calls doing so is overdue.
  nonisolated public static func writeTimeLimit(
    in environment: AppEnvironment
  ) -> (@MainActor (WritePlan) -> TimeInterval)? {
    guard let deadline = environment.transportDeadline else { return nil }
    let pass =
      deadline * callsOfAPass + environment.writeDuration(passes: 1)
      + environment.readRetryPause * 2
    return { plan in
      let limit = pass * max(plan.passes.count, 1) + deadline
      return TimeInterval(limit.components.seconds)
        + TimeInterval(limit.components.attoseconds) / 1e18
    }
  }
  /// What the open review showed when it opened. Observed: the sheet asks
  /// whether it is still current.
  private var reviewed: Reviewed?
  /// By serial: the write or restore whose failure the model has on record
  /// for that device. It is kept with that failure and with no later try:
  /// a try that sent nothing leaves the failure, and what the device is
  /// compared with, as they were. An entry goes when a write of that
  /// device ends written.
  @ObservationIgnored private var attempts: [String: Attempt] = [:]
  /// The tries that sent nothing, each with the alert it raised and the
  /// device it was of. An alert about such a try is worded from its own:
  /// a later try of the same device has an alert and an entry of its own,
  /// unless that alert is the very one still in line, which then stays
  /// about the try that raised it. A device's entries go when a write of
  /// it ends written.
  @ObservationIgnored private var tries: [Try] = []
  /// The devices that were read again since the failure on record for
  /// them: what is said of such a device is from that read, as the alert
  /// about its reconnection says it, and no longer from the failure's own.
  /// A device stays here when it goes away again: what the failure's read
  /// said of it was overtaken by the later one.
  @ObservationIgnored private var rereadSinceFailure: Set<String> = []
  /// The devices that were asked, in this run, about a restore an earlier
  /// run left unfinished.
  @ObservationIgnored private var askedAboutRestore: Set<String> = []
  /// How many attaches of each device had their first answered read when
  /// its state last became readable (`DeviceModel.firstReadsAfterAttach`).
  @ObservationIgnored private var firstReadsSeen: [String: Int] = [:]
  /// The devices whose different-QUADRO question was asked before a write
  /// of a draft that holds the other unit's settings, with the kind of
  /// review its answer leads to; and those where it was answered in this
  /// run, for as long as that restore stands.
  /// The restore of an earlier run each device's alert was queued about.
  @ObservationIgnored private var restoreAskedAbout: [String: UnfinishedRestore] = [:]
  @ObservationIgnored private var askedBeforeTheDraftsReview: [String: ReviewKind] = [:]
  /// By device, the backup the answer was about: an answer about one
  /// backup of another unit is none about another.
  @ObservationIgnored private var answeredAboutAnotherUnit: [String: Backup.ID] = [:]
  /// The units, each on its firmware, that the notice before a write to
  /// hardware was accepted for in this run, whatever became of the record.
  @ObservationIgnored private var noticeAccepted: Set<FirstWriteNoticeRecord.Unit> = []
  /// And those it was accepted for in this run before a write that
  /// changes the lighting.
  @ObservationIgnored private var noticeAcceptedForLighting: Set<FirstWriteNoticeRecord.Unit> = []
  /// The app is being opened on real devices and has not yet said what
  /// became of it. Observed: the buttons that ask for it wait.
  private var isOpeningOnHardware = false
  /// The app has opened on real devices in this run, and this one is
  /// still here. Observed: it is not offered a second time.
  private var isOpenOnHardware = false
  /// What the field being edited left in the status row when a button of
  /// an alert had it enter its text: see `nameInTheRow`.
  @ObservationIgnored private var lineOfTheField: PageNotice?
  /// Counts the changes of `attempts` and `rereadSinceFailure`. Observed,
  /// so that a view that showed `saveStanding` asks for it again.
  private var standingRevision = 0

  public init(model: AppModel, window: WindowState, environment: UIEnvironment) {
    self.model = model
    self.window = window
    self.environment = environment
    followSheet()
  }

  // MARK: - What quitting and closing ask

  /// A confirmed write is running, or a device is being written to. From
  /// the confirmation until the outcome is on screen.
  ///
  /// Quitting and closing ask this, not the devices' states: a device that
  /// was disconnected during a write reads `.offline` while the write is
  /// still running.
  public var isWriting: Bool {
    confirming != nil
      || model.devices.contains { device in
        if case .writing = device.state { true } else { false }
      }
  }

  /// A confirmed write has run past the time it may take and has not
  /// ended: the reports on record as sent without a confirmed save, of the
  /// device it runs on. `nil` while no write runs, while the running one
  /// still has time, and while no limit is known.
  ///
  /// A write ends by itself when a call to the device times out. This is
  /// for the write that does not: quitting is then let through after a
  /// question, where it would otherwise wait for ever. Asked when quitting
  /// is; nothing here watches the clock.
  public var overdueWrite: Set<WriteStage>? {
    guard let serial = confirming, let started = writeStarted,
      let limit = writeTimeLimit?(started.plan), environment.uptime() - started.at > limit
    else { return nil }
    return model.device(serial: serial)?.unsavedReports ?? []
  }

  /// A draft with edits, or a save that was not confirmed, on any device.
  public var hasUnwrittenChanges: Bool { model.hasUnwrittenChanges }

  // MARK: - Asking

  /// Commits the pending edit and opens the review of the draft: of storing
  /// it again, when the draft has no edits and a save was not confirmed.
  ///
  /// No review opens while a sheet is open, when the commit was refused, or
  /// while the draft has a block: then the first block's page is shown with
  /// the focus on the field that raises it. Nor does one open for a device
  /// that is away, being read or written, or has nothing to write: the
  /// status row says which.
  ///
  /// A device whose last read is older than something the app sent it
  /// (`DeviceModel.lastReadIsOutdated`) is read first, and the review opens
  /// when that read is in: see `readFirst`.
  public func requestWrite(on device: DeviceModel) {
    afterReading(device) { [self] in openDraftsReview(on: device) }
  }

  /// The review `requestWrite` asks for, at once: of the draft, or of what
  /// a failed write left to store again when the draft holds no edit.
  private func openDraftsReview(on device: DeviceModel) {
    let storesAgain = !device.draft.isDirty && !device.unsavedReports.isEmpty
    openWriteReview(storesAgain ? .resave : .draft, on: device)
  }

  /// Asks about restoring `backup` onto `device`. A device that is away or
  /// was never read, and a backup equal to what the device holds, only say
  /// so. A backup of another unit asks in an alert before the review. A
  /// device whose last read is outdated is read first, as for
  /// `requestWrite`.
  public func requestRestore(_ backup: Backup, onto device: DeviceModel) {
    afterReading(device) { [self] in
      guard window.sheet == nil, commitPendingEdit() else { return }
      openRestoreReview(of: backup, onto: device, asksAboutAnotherUnit: true)
    }
  }

  /// Closes the review without writing, and forgets what it showed. Cancel
  /// and Escape of the review sheet call this.
  public func cancelReview() {
    guard case .review = window.sheet else { return }
    window.sheet = nil
    forgetReview()
  }

  /// Whether the review open on `device` still shows what would be sent:
  /// the draft and what the device holds are what they were when it
  /// opened. `true` with no review open on it. A review that is not
  /// current is not written when confirmed; it is shown again, current.
  public func isReviewCurrent(on device: DeviceModel) -> Bool {
    guard let reviewed, reviewed.serial == device.id else { return true }
    return reviewed == Reviewed(reviewed.kind, of: device)
  }

  // MARK: - Confirming

  /// The only write call site.
  ///
  /// Sends what the review of `kind` on `device` showed. A confirmation of
  /// anything but the review that is open, or while a confirmed write is
  /// running, is ignored. A draft or a device that changed since the review
  /// opened is not written: the review is shown again, for a restore with
  /// its question built anew. A device that is away, busy, unreadable or,
  /// for a draft, blocked is not written either. Each of these says why in
  /// the status row.
  ///
  /// The review becomes the write sheet in place. Written and verified, the
  /// sheet stays and `written` says so. Anything else closes the sheet and
  /// enqueues the alert `FailureCopy.classify` gives.
  public func confirm(_ kind: ReviewKind, on device: DeviceModel) async {
    guard confirming == nil, window.sheet == .review(serial: device.id, kind) else { return }
    guard reviewed == Reviewed(kind, of: device) else {
      showAgain(kind, on: device)
      return
    }
    if let reason = readOnly(device) ?? unavailable(device) ?? nothingToSend(kind, to: device)
      ?? block(against: kind, on: device)
    {
      window.notice = .refused(reason)
      reviewRefusal = reason
      return
    }
    guard let plan = plan(for: kind, on: device), let sent = target(of: kind, on: device) else {
      return
    }
    // Everything says the write would go ahead. Before a first write to
    // hardware the notice stands between: nothing was sent, no backup was
    // stored, and declining leaves no trace. The review is kept, and is
    // what its Cancel goes back to.
    if needsFirstWriteNotice(before: kind, on: device) {
      window.sheet = .firstWriteNotice(
        serial: device.id, kind, lighting: changesLighting(kind, on: device))
      return
    }

    let listedBefore = Set(model.backups.backups.map(\.id))
    let issuesBefore = IssueSnapshot(device)
    // Asked before the write: after it the device has what was sent.
    // Storing again what a failed write left on the device changes no
    // byte, and is still the write that changed the lighting.
    let changedLighting =
      changesLighting(kind, on: device)
      || (kind == .resave && unconfirmedWriteChangedLighting(on: device))
    confirming = device.id
    writeStarted = (environment.uptime(), plan)
    defer {
      confirming = nil
      writeStarted = nil
    }
    forgetReview()
    written = nil
    window.sheet = .writing(serial: device.id, plan)
    let saveDelay = device.saveDelay
    let progress = WriteProgressFollower(device) { [environment] old, new in
      if let text = AnnouncementPlanner.forProgress(old, new, plan: plan, saveDelay: saveDelay) {
        environment.announce(text)
      }
    }

    let outcome: WriteOutcome
    switch kind {
    // The write of a draft that holds another unit's settings names the
    // backup the question was answered for; the model refuses it without.
    case .draft, .resave:
      outcome = await device.write(answeredFor: answeredAboutAnotherUnit[device.id])
    case .restore(let confirmation): outcome = await device.restore(confirmation)
    case .automaticRestore:
      if let confirmation = device.confirmationForRestoringAutomaticBackup() {
        outcome = await device.restoreAutomaticBackup(
          confirmation, answeredFor: answeredAboutAnotherUnit[device.id])
      } else {
        outcome = .refused(.nothingToWrite)
      }
    }

    progress.stop()
    // The write has ended, whatever came of it: nobody is asked about
    // quitting under it any more, before its outcome is shown.
    window.quitUnderWrite = nil
    let attempt = Attempt(
      plan: plan, sent: sent, restoresAutomaticBackup: kind == .automaticRestore,
      changedLighting: changedLighting)
    conclude(
      outcome, of: kind, attempt, on: device, listedBefore: listedBefore,
      issuesBefore: issuesBefore)
  }

  // MARK: - The notice before a first write to hardware

  /// Whether a write to `device` is preceded by the notice: its writes
  /// reach hardware, and the notice was accepted neither in this run nor
  /// on record for this unit on the firmware it runs. A unit whose
  /// firmware was not read was accepted for nothing.
  func needsFirstWriteNotice(for device: DeviceModel) -> Bool {
    guard environment.isHardware else { return false }
    guard let unit = noticeUnit(of: device) else { return true }
    return !noticeAccepted.contains(unit)
      && !environment.firstWriteNotice.acceptedUnits().contains(unit)
  }

  /// Whether confirming `kind` on `device` is preceded by the notice:
  /// before the first write to this unit on its firmware, and once more
  /// before the first that changes a byte of the lighting. The app cannot
  /// see the LEDs, so that write is accepted for itself.
  func needsFirstWriteNotice(before kind: ReviewKind, on device: DeviceModel) -> Bool {
    guard environment.isHardware else { return false }
    if needsFirstWriteNotice(for: device) { return true }
    guard changesLighting(kind, on: device) else { return false }
    guard let unit = noticeUnit(of: device) else { return true }
    return !noticeAcceptedForLighting.contains(unit)
      && !environment.firstWriteNotice.acceptedForLighting().contains(unit)
  }

  /// What the notice is accepted for on `device`: the unit and the
  /// firmware it was last read to run; `nil` for one that was not read.
  private func noticeUnit(of device: DeviceModel) -> FirstWriteNoticeRecord.Unit? {
    guard let firmware = device.snapshot?.status.firmware else { return nil }
    return FirstWriteNoticeRecord.Unit(serial: device.id, firmware: firmware)
  }

  /// Whether `kind`, confirmed on `device`, changes a byte of its lighting,
  /// a byte no field reads too. A restore sends its backup whole; so does
  /// a write that finishes a restore. What cannot be compared counts as a
  /// change.
  func changesLighting(_ kind: ReviewKind, on device: DeviceModel) -> Bool {
    guard let held = device.snapshot?.config else { return true }
    func differs(_ backup: Backup?) -> Bool {
      guard let backup else { return true }
      return backup.config.lightingBytes != held.lightingBytes
    }
    switch kind {
    case .draft, .resave:
      if let finish = device.restoreToFinish { return differs(finish.backup) }
      guard let content = device.draft.content else { return true }
      return Self.changesLighting(sending: content, to: held)
    case .restore(let confirmation): return differs(confirmation.backup)
    case .automaticRestore: return differs(device.automaticBackup)
    }
  }

  /// Whether sending `content` to a device that holds `config` changes a
  /// byte of its lighting. A content without lighting leaves those bytes
  /// as the device has them.
  nonisolated static func changesLighting(sending content: DraftContent, to config: ConfigBlob)
    -> Bool
  {
    var sent = config
    do {
      try sent.apply(content.config)
    } catch {
      return true
    }
    return sent.lightingBytes != config.lightingBytes
  }

  /// Cancel and Escape of the notice: nothing is sent, and the review it
  /// came from is on screen again.
  public func cancelFirstWriteNotice() {
    guard case .firstWriteNotice(let serial, let kind, _) = window.sheet else { return }
    window.sheet = .review(serial: serial, kind)
  }

  /// "I understand, write": the unit and its firmware are put on record,
  /// and the review is confirmed again, by the one path that writes. A
  /// record that cannot be written holds for this run, and the notice
  /// comes again in the next.
  public func acceptFirstWriteNotice() async {
    // Accepted for what the notice said: whether the write changes the
    // lighting is the route's, as found when the notice was put up.
    guard case .firstWriteNotice(let serial, let kind, let lighting) = window.sheet,
      let device = model.device(serial: serial)
    else { return }
    if let unit = noticeUnit(of: device) {
      noticeAccepted.insert(unit)
      if lighting { noticeAcceptedForLighting.insert(unit) }
      try? environment.firstWriteNotice.accept(unit, lighting: lighting)
    }
    window.sheet = .review(serial: serial, kind)
    await confirm(kind, on: device)
  }

  // MARK: - Alerts

  /// What a button of an alert, or of the "Save not confirmed" row, asks
  /// for. `alert` is the alert the button belongs to, and `nil` from the
  /// row. `device` is the one the row is about. An alert about a device
  /// acts on that device; with another one passed as `device`, nothing is
  /// done.
  ///
  /// No button writes or restores: "Restore Backup…", "Write Again…",
  /// "Review Changes…" and "Continue to Review…" open the review.
  /// "Keep Device as It Is", "Not Now", "OK" and "Cancel" change nothing.
  public func resolve(
    _ action: AlertAction, on device: DeviceModel?, alert: AlertRoute? = nil
  ) async {
    let named = alert.flatMap(self.device(of:))
    if let named, let device, named !== device { return }
    let device = named ?? device
    let noticeBefore = window.notice
    lineOfTheField = nil
    defer { nameInTheRow(device, since: noticeBefore) }

    switch action {
    case .dismiss:
      break
    case .restoreAutomaticBackup:
      guard let device, !isSheetInTheWay(), await readFirst(device) else { return }
      guard device.automaticBackup != nil else {
        window.notice = .info("The backup taken before the write is no longer available.")
        return
      }
      openReview(.automaticRestore, on: device)
    case .writeAgain:
      guard let device, !isSheetInTheWay(), await readFirst(device) else { return }
      openWriteReview(.resave, on: device)
    case .reviewChanges:
      guard let device, !isSheetInTheWay(), await readFirst(device) else { return }
      // Read above where it could be: what is refused now is said before
      // this returns, and not by a task after it.
      openDraftsReview(on: device)
    case .continueToReview:
      guard let device, case .crossUnit(let confirmation) = alert, !isSheetInTheWay(),
        await readFirst(device)
      else { return }
      // Asked before a write of a draft that holds the other unit's
      // settings with edits: that write's review, and not the restore's,
      // which would give the edits up. Only while the draft is still that.
      if let kind = askedBeforeTheDraftsReview.removeValue(forKey: device.id),
        device.restoreGivenUp == confirmation.backup, device.draft.isDirty
      {
        answeredAboutAnotherUnit[device.id] = confirmation.backup.id
        openWriteReview(kind, on: device)
        return
      }
      // Asked anew: the draft may have changed while the alert was up.
      openRestoreReview(of: confirmation.backup, onto: device, asksAboutAnotherUnit: false)
    case .showBackupFolder:
      environment.reveal(environment.directories.backups)
    case .deleteBackup:
      guard case .deleteBackup(let backup, let permanently) = alert else { return }
      await delete(backup, permanently: permanently)
    case .quit:
      window.quitConfirmed = true
      environment.terminate()
      // Still here: the quit was refused, or nothing quits (a staged
      // frame). The agreement was for this one quit.
      window.quitConfirmed = false
    case .openOnHardware(let readOnly):
      await openOnHardware(readOnly: readOnly)
    }
  }

  // MARK: - Opening on real devices

  /// Whether the window's buttons that open the app on real devices take
  /// a press now: the launch offers it, and nothing stands in the way of
  /// this app quitting once the other is open, which a sheet or a write
  /// would.
  public var canOpenOnHardware: Bool {
    environment.offersHardware && window.sheet == nil && !isWriting && !isOpeningOnHardware
      && !isOpenOnHardware
  }

  /// Said in the page's row when the app has opened on real devices and
  /// this one could not quit.
  static let openElsewhere =
    "The app is open on the QUADRO in another window. This demo window can be closed."

  /// Asks, in an alert, whether to open the app again on real devices,
  /// to write or, with `readOnly`, only to read. Nothing is started
  /// before the answer.
  public func requestOpenOnHardware(readOnly: Bool) {
    guard canOpenOnHardware else { return }
    window.enqueue(.openOnHardware(readOnly: readOnly))
  }

  /// The answer to that question: the app is opened again, and once it
  /// has finished launching this one quits. The question said that the
  /// demo's changes are not carried over, so the quit asks nothing more.
  /// A launch that did not open leaves this app as it is and says so.
  private func openOnHardware(readOnly: Bool) async {
    guard canOpenOnHardware, let open = environment.openOnHardware else { return }
    isOpeningOnHardware = true
    let outcome = await open(readOnly)
    isOpeningOnHardware = false
    switch outcome {
    case .opened:
      window.quitConfirmed = true
      environment.terminate()
      // Still here: the quit was refused, by a sheet, a write or a field
      // that came up while the other launch was awaited. The app is open
      // there all the same: this window says so and offers it no more.
      window.quitConfirmed = false
      isOpenOnHardware = true
      window.notice = .info(Self.openElsewhere)
    case .notOpened:
      window.enqueue(.notOpenedOnHardware(bundleMissing: false))
    case .bundleMissing:
      window.enqueue(.notOpenedOnHardware(bundleMissing: true))
    }
  }

  /// What a button of an alert left in the status row since `before`, said
  /// of `device`: the row belongs to the page that is showing, and an
  /// alert can be about a device whose page is not. The line then leads
  /// with the device it is about, as the alert's title names it. A line
  /// about the device that is showing names none.
  ///
  /// Only the flows' own line is named. What the field of the showing page
  /// said when it was asked to enter its text is about that page, and the
  /// field takes it back by its wording: it is left as it is.
  private func nameInTheRow(_ device: DeviceModel?, since before: PageNotice?) {
    guard let device, let notice = window.notice, notice != before, notice != lineOfTheField
    else { return }
    if let named = inTheRow(notice, about: device) { window.notice = named }
  }

  /// `notice` as the row says it of `device`: led by the device's name
  /// while another device's page is showing, as it is for the showing
  /// device. `nil` while no page is showing.
  private func inTheRow(_ notice: PageNotice, about device: DeviceModel) -> PageNotice? {
    guard let shown = window.route?.serial else { return nil }
    guard shown != device.id else { return notice }
    let name = FailureCopy.name(of: DeviceFacts(device, in: model))
    switch notice {
    case .refused(let text, let ofTypedValue):
      return .refused("\(name): \(text)", ofTypedValue: ofTypedValue)
    case .info(let text):
      return .info("\(name): \(text)")
    }
  }

  /// Whether a sheet is open, under which no review can open. A button
  /// that asked for one does not go unanswered: the status row says why.
  private func isSheetInTheWay() -> Bool {
    guard window.sheet != nil else { return false }
    window.notice = .refused("Close the open sheet, then choose the command again.")
    return true
  }

  /// Called for every change of a device's state. A device that is back and
  /// read, with a failed write or an unconfirmed save on record, gets the
  /// alert about the interrupted write. A device that went away loses that
  /// alert, shown or waiting: nothing can be said of it, or done to it,
  /// until it is read again.
  ///
  /// A device that is no longer unreadable takes back the refusal that it
  /// could not be read, where the window still says so of it: under its
  /// name while another device's page is showing.
  public func deviceChanged(_ device: DeviceModel, from old: DeviceState, to new: DeviceState) {
    if case .offline = new {
      dropReconnectionAlerts(of: device.id)
      // Whatever alert comes when it is back is about that reconnection.
      restoreAskedAbout[device.id] = nil
    }
    if case .unreadable = old, !Self.isUnreadable(new), let notice = window.notice,
      notice == inTheRow(.refused(Self.couldNotBeRead), about: device)
    {
      window.notice = nil
    }
    let route = FlowRouter.afterAttach(
      serial: device.id, old: old, new: new, sent: attempts[device.id]?.sent,
      device: device.draft.device, unsaved: device.unsavedReports,
      hasFailure: device.failure != nil,
      isFirstReadSinceAttach: device.firstReadsAfterAttach != firstReadsSeen[device.id, default: 0])
    // Counted as seen by the state this call is told of, which is the one
    // the alert was decided by, and not by where the device has gone since.
    if Self.isRead(new) { firstReadsSeen[device.id] = device.firstReadsAfterAttach }
    guard let route else { return }
    // A restore of an earlier run has the alert to itself, and has it once.
    if let restore = device.unfinishedRestore, restore.isFromEarlierRun {
      askAboutUnfinishedRestore(on: device)
      return
    }
    window.enqueue(route)
    rereadSinceFailure.insert(device.id)
    standingRevision += 1
  }

  /// Called whenever what stands of a restore that was not finished on
  /// `device` changes (`DeviceModel.unfinishedRestore`): by the views'
  /// watcher, for the fact itself, whatever states the device went
  /// through. A restore on record from an earlier run is asked about when
  /// the device is first read to have it, also with nothing unsaved and
  /// after a first read that failed. One that is no longer unfinished
  /// takes its alert with it.
  public func unfinishedRestoreChanged(on device: DeviceModel) {
    if device.unfinishedRestore == nil {
      // The question about another unit was answered for that restore.
      restoreAskedAbout[device.id] = nil
      answeredAboutAnotherUnit[device.id] = nil
      askedBeforeTheDraftsReview[device.id] = nil
      if askedAboutRestore.contains(device.id), device.unsavedReports.isEmpty,
        device.failure == nil
      {
        dropReconnectionAlerts(of: device.id)
      }
      return
    }
    askAboutUnfinishedRestore(on: device)
  }

  /// Queues the alert about a restore of an earlier run, once in this run
  /// for each device, whatever re-reads and reconnections follow: the row
  /// above the pages stays for as long as the restore does. Started
  /// read-only nothing is asked; the row states it.
  ///
  /// The alert is the one about a device that is back with something on
  /// record, which is worded from what the models hold when it is shown:
  /// `alertText` words it of the restore.
  private func askAboutUnfinishedRestore(on device: DeviceModel) {
    guard let restore = device.unfinishedRestore, restore.isFromEarlierRun,
      !model.isReadOnly, !device.isReadOnly, unavailable(device) == nil,
      askedAboutRestore.insert(device.id).inserted
    else { return }
    // Worded of the restore as it stands now, for as long as this alert
    // may wait: a finish that fails meanwhile makes the restore one of
    // this run, and the alert would be read as a reconnection's.
    restoreAskedAbout[device.id] = restore
    window.enqueue(.reconnected(serial: device.id, holdsNewSettings: false))
  }

  /// Called with the serials of the devices the app lists, whenever that
  /// list changes. Of a device that is no longer listed nothing is kept:
  /// not the record of its failed write, not its tries that sent nothing,
  /// and no alert about such a try, which would otherwise be worded of
  /// nothing or taken for another device's.
  public func devicesChanged(to serials: [String]) {
    let gone = tries.filter { !serials.contains($0.serial) }.map(\.alert)
    tries.removeAll { !serials.contains($0.serial) }
    if !gone.isEmpty { window.removeAlerts { gone.contains($0) } }
    let forgotten = attempts.keys.filter { !serials.contains($0) }
    for serial in forgotten { attempts[serial] = nil }
    rereadSinceFailure.formIntersection(serials)
    askedAboutRestore.formIntersection(serials)
    firstReadsSeen = firstReadsSeen.filter { serials.contains($0.key) }
    answeredAboutAnotherUnit = answeredAboutAnotherUnit.filter { serials.contains($0.key) }
    restoreAskedAbout = restoreAskedAbout.filter { serials.contains($0.key) }
    askedBeforeTheDraftsReview = askedBeforeTheDraftsReview.filter { serials.contains($0.key) }
    if !forgotten.isEmpty { standingRevision += 1 }
  }

  /// Whether the write of `device` that was confirmed and did not end
  /// written changed the lighting: what is said of a save that is not
  /// confirmed then adds the sentence on the lights. It is so when the
  /// attempt of this run changed it, or when the device's record of its
  /// unsaved settings says an earlier write did: after a relaunch, and
  /// under a later write that changed none and failed too.
  public func unconfirmedWriteChangedLighting(on device: DeviceModel) -> Bool {
    _ = standingRevision
    return Self.leftLightingUnsaved(attempts[device.id], on: device)
  }

  /// What going back to the backup from before the write does with the
  /// draft of `device`: the model's decision, with the answer to the
  /// question about another unit given in this run.
  public func draftOnGoingBack(on device: DeviceModel) -> DraftOnGoingBack {
    _ = standingRevision
    return device.draftOnGoingBack(answeredFor: answeredAboutAnotherUnit[device.id])
  }

  /// The lighting is in the settings: an attempt that changed it counts
  /// only while the settings are among what is not saved. With the names
  /// alone left, the lights show what was written.
  private static func leftLightingUnsaved(_ attempt: Attempt?, on device: DeviceModel) -> Bool {
    (attempt?.changedLighting == true && device.unsavedReports.contains(.config))
      || device.unsavedChangedLighting
  }

  /// What the alerts about the failed write on record for `device` say of
  /// it, for the "Save not confirmed" row to say the same: the claims of
  /// the failure's own read, or, once the device was read again, after a
  /// return or by hand, of that read, as `alertText` words a reconnection
  /// from them. `.unknown`
  /// without a failure or a record of what was sent, and for a device that
  /// was read again and cannot be compared.
  public func saveStanding(of device: DeviceModel) -> FailureCopy.SaveStanding {
    _ = standingRevision
    guard let failure = device.failure, let attempt = attempts[device.id] else { return .unknown }
    // Read again: after a return, which the flows are told of, or by hand
    // (Read Again), which shows only in the read itself.
    let wasReadAgain =
      rereadSinceFailure.contains(device.id) || device.snapshot != attempt.readAtFailure
    guard wasReadAgain else {
      return FailureCopy.standing(
        after: failure, plan: attempt.plan, unsaved: device.unsavedReports,
        restoresAutomaticBackup: attempt.restoresAutomaticBackup)
    }
    guard unavailable(device) == nil,
      let reread = Self.inBytes(
        FlowRouter.reread(
          sent: attempt.sent, device: device.draft.device, failure: failure, plan: attempt.plan),
        of: attempt, on: device)
    else { return .unknown }
    return .reread(
      FailureCopy.rereadGroups(
        reread, after: failure, unsaved: device.unsavedReports,
        equalsBackupNow: equalsBackupOfFailure(device)),
      isRestore: attempt.plan.isRestore)
  }

  /// The alert of `route` as text, from what the models hold now: the
  /// failure on record and the write that failed.
  ///
  /// For a reconnection nothing is taken from the route but its device, and
  /// nothing from the failure's read, which is older than the reconnection:
  /// whether the device holds what was sent, and whether it equals the
  /// backup of the failed write, are asked of the device as it was last
  /// read. With no record of what was sent, after a relaunch, neither is
  /// claimed.
  public func alertText(for route: AlertRoute, locale: Locale) -> AlertText {
    let device = device(of: route)
    let asked = route
    var route = Self.withoutSerial(route).route
    var attempt = device.flatMap { attempts[$0.id] }
    // An alert about a try that sent nothing is about that try.
    switch route {
    case .backupFailed, .nothingSent: attempt = tries.last { $0.alert == asked }?.attempt
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .crossUnit, .deleteBackup,
      .quit, .openOnHardware, .notOpenedOnHardware:
      break
    }
    var plan = attempt?.plan
    var equalsBackupNow: Bool?
    var reread: FailureCopy.Reread?
    var restoreStillToWrite: Set<WriteStage>?
    var deletesBackupOfRestore: FailureCopy.RestoreBackupLoss?
    var failure = device?.failure
    var leadsToTheDraftsReview = false
    switch route {
    case .crossUnit(let confirmation):
      plan = device.flatMap { self.plan(for: .restore(confirmation), on: $0) }
      // Asked before the review of the draft: its answer leads to a write
      // of the draft, edits and all, on the conditions `resolve` has.
      leadsToTheDraftsReview =
        device.map {
          askedBeforeTheDraftsReview[$0.id] != nil && $0.restoreGivenUp == confirmation.backup
            && $0.draft.isDirty
        } ?? false
    case .reconnected(let serial, _):
      // Of a restore an earlier run left unfinished: its own words, from
      // the fact alone. Nothing is on record of what was sent.
      let asked = device.flatMap { restoreAskedAbout[$0.id] }
      if let device,
        // The alert that was queued about it stays about it, and says
        // what is left of it now: a finish that failed meanwhile may have
        // got part of it in.
        let restore = device.unfinishedRestore.flatMap({
          $0.isFromEarlierRun || asked != nil ? $0 : nil
        })
      {
        let text = UnfinishedRestoreCopy.alert(
          for: restore, facts: DeviceFacts(device, in: model), locale: locale,
          timeZone: environment.timeZone)
        return model.isReadOnly ? Self.withoutWrites(text) : text
      }
      let read = device.flatMap { unavailable($0) == nil ? $0 : nil }
      equalsBackupNow = read.flatMap(equalsBackupOfFailure)
      reread = FlowRouter.reread(
        sent: attempt?.sent, device: read?.draft.device, failure: read?.failure, plan: plan)
      if let read { reread = Self.inBytes(reread, of: attempt, on: read) }
      restoreStillToWrite = read.flatMap { Self.restoreStillToWrite(attempt, on: $0) }
      route = .reconnected(
        serial: serial,
        holdsNewSettings: FlowRouter.holdsNewSettings(
          sent: attempt?.sent, device: read?.draft.device,
          unsaved: read?.unsavedReports ?? []))
    case .deleteBackup(let backup, _):
      // The failed write whose Restore Backup… would use this backup.
      failure = model.devices.compactMap(\.failure).first { $0.backup.id == backup.id }
      // A restore on record that names this backup, as each listed
      // device's model has it: held in memory, to finish the restore with
      // until the app quits, or not held. A run that sends nothing
      // finishes none. A model that has nothing left to send of it says
      // nothing, though the record may still stand.
      let held = model.devices.compactMap { $0.holdsBackupOfRestoreOnRecord(backup) }
      if !held.isEmpty {
        deletesBackupOfRestore =
          held.contains(true) && !model.isReadOnly ? .untilTheAppQuits : .forGood
      } else if !model.devices.contains(where: { $0.id == backup.serial }),
        model.ownRestoreOnRecordNames(backup)
      {
        // The record alone is asked only of a unit that is not listed in
        // this run: a listed one has answered above.
        deletesBackupOfRestore = .forGood
      }
    case .verifyFailed, .disconnected, .writeFailed, .backupFailed, .nothingSent, .quit,
      .openOnHardware, .notOpenedOnHardware:
      break
    }
    let text = FailureCopy.alert(
      for: route, failure: failure, plan: plan,
      facts: device.map {
        var facts = DeviceFacts($0, in: model)
        facts.unconfirmedWriteChangedLighting = Self.leftLightingUnsaved(attempt, on: $0)
        return facts
      } ?? Self.noDevice,
      restoresAutomaticBackup: attempt?.restoresAutomaticBackup ?? false,
      deviceEqualsBackupNow: equalsBackupNow, reread: reread,
      restoreStillToWrite: restoreStillToWrite, leadsToTheDraftsReview: leadsToTheDraftsReview,
      deletesBackupOfRestore: deletesBackupOfRestore,
      sent: attempt?.sent, locale: locale, timeZone: environment.timeZone)
    // Started read-only, an alert offers nothing that would be refused.
    let worded = saying(which: route, in: text, locale)
    return model.isReadOnly ? Self.withoutWrites(worded) : worded
  }

  /// The question about deleting a backup names it by its date. With
  /// another backup of that second stored, of another unit, it first says
  /// which one it asks about.
  private func saying(which route: AlertRoute, in text: AlertText, _ locale: Locale) -> AlertText {
    let stored = model.backups.backups
    guard case .deleteBackup(let backup, _) = route,
      BackupActions.isOneOfSeveral(backup, among: stored)
    else { return text }
    var text = text
    let which = BackupActions.title(
      of: backup, among: stored, locale: locale, timeZone: environment.timeZone)
    text.paragraphs.insert(which + ".", at: 0)
    return text
  }

  /// `text` as a launch that sends nothing shows it: without the buttons
  /// that lead to a write or a restore, which would only be refused, and
  /// saying why they are not there. An alert that has none is as it was.
  /// The default button stays the default; when it is one that went, the
  /// first that is left is, which every alert has and which does nothing.
  nonisolated static func withoutWrites(_ text: AlertText) -> AlertText {
    func sends(_ button: AlertText.Button) -> Bool {
      switch button.action {
      case .restoreAutomaticBackup, .writeAgain, .reviewChanges, .continueToReview: true
      case .dismiss, .showBackupFolder, .deleteBackup, .quit, .openOnHardware: false
      }
    }
    guard text.buttons.contains(where: sends) else { return text }
    var kept = text
    kept.buttons = text.buttons.filter { !sends($0) }
    let standing =
      text.buttons.indices.contains(text.defaultButton) ? text.buttons[text.defaultButton] : nil
    kept.defaultButton = standing.flatMap { kept.buttons.firstIndex(of: $0) } ?? 0
    kept.paragraphs.append(ReadOnlyCopy.banner)
    return kept
  }

  /// After a restore that failed, while what is to be written is still the
  /// backup that was being restored: the reports in which `device`, as it
  /// was last read, is not yet that backup. `nil` for a write, for Restore
  /// Backup…, and once the draft was edited after the failure: then it is
  /// a draft, and is spoken of as one.
  private static func restoreStillToWrite(
    _ attempt: Attempt?, on device: DeviceModel
  ) -> Set<WriteStage>? {
    // The model says whether writing still finishes that restore, and
    // with which backup. Compared in bytes: a backup can differ from the
    // device only where no field shows it, and is sent whole all the same.
    guard let attempt, attempt.plan.isRestore, !attempt.restoresAutomaticBackup,
      let backup = device.restoreToFinish?.backup, let held = device.snapshot
    else { return nil }
    var reports: Set<WriteStage> = []
    if held.config != backup.config { reports.insert(.config) }
    if held.names != backup.names { reports.insert(.names) }
    return reports
  }

  /// `reread` of a restore that failed, with the settings compared as the
  /// restore sent them: in bytes. The fields can read equal while the
  /// device holds other bytes than the backup, and then it does not hold
  /// what the restore sent. Unchanged for a write, for Restore Backup…, and
  /// where the settings were not sent.
  private static func inBytes(
    _ reread: FailureCopy.Reread?, of attempt: Attempt?, on device: DeviceModel
  ) -> FailureCopy.Reread? {
    guard var reread, reread.settings != nil, let attempt, attempt.plan.isRestore,
      !attempt.restoresAutomaticBackup,
      let backup = device.restoreToFinish?.backup ?? device.restoreGivenUp,
      let held = device.snapshot
    else { return reread }
    reread.settings = held.config == backup.config
    return reread
  }

  /// What confirming `kind` on `device` sends; `nil` while the device was
  /// never read, and for Restore Backup… without a failed write.
  public func plan(for kind: ReviewKind, on device: DeviceModel) -> WritePlan? {
    guard let held = device.draft.device, let target = target(of: kind, on: device) else {
      return nil
    }
    return FlowRouter.plan(
      for: kind, draft: target, device: held, unsaved: device.unsavedReports,
      finishing: device.restoreToFinish?.passes)
  }

  // MARK: - Internal

  /// Shows the review of `kind` and keeps what it shows. Every review is
  /// opened here, and none for a device that cannot be sent it now: one
  /// that is away, being read or written or unreadable, or for which
  /// nothing would be sent. Then no sheet opens, the status row says why,
  /// and the result is `false`.
  ///
  /// Internal and not private, so that a test can put up a review that no
  /// request opens: of a draft with a block, of a second device. Views ask
  /// through `requestWrite`, `requestRestore` and `resolve`.
  @discardableResult func openReview(_ kind: ReviewKind, on device: DeviceModel) -> Bool {
    if let reason = readOnly(device) ?? unavailable(device) ?? nothingToSend(kind, to: device) {
      window.notice = .refused(reason)
      return false
    }
    written = nil
    reviewRefusal = nil
    reviewed = Reviewed(kind, of: device)
    window.sheet = .review(serial: device.id, kind)
    return true
  }

  /// The serial of the device whose review is open and remembered; for a
  /// test.
  var reviewedSerial: String? { reviewed?.serial }

  // MARK: - Private: the open review

  private func forgetReview() {
    reviewed = nil
    reviewRefusal = nil
    window.expandedReviewRows = []
  }

  /// Forgets the review when its sheet is closed by anything but this
  /// controller, as the window does for a device that is no longer
  /// listed: a route put back later is then a review of nothing, and
  /// confirming it writes nothing.
  private func followSheet() {
    // One registration announces one change, before it is in place: the
    // route is read, and followed anew, on the main actor after it.
    withObservationTracking {
      _ = window.sheet
    } onChange: { [weak self] in
      Task { @MainActor in self?.sheetChanged() }
    }
  }

  private func sheetChanged() {
    switch window.sheet {
    // The notice stands in front of its review, which is still the one
    // that was confirmed.
    case .review, .firstWriteNotice: break
    default: if reviewed != nil { forgetReview() }
    }
    followSheet()
  }

  // MARK: - Private: asking

  /// Before a review is opened on `device`: reads it again when its last
  /// read is older than something the app sent it, which is so after a
  /// write that failed and whose read afterwards failed too or was not
  /// made. A review of that old read would list the app's own set as
  /// something to write, and its confirmation would be refused as a device
  /// that changed. The read waits out what the device is owed, like any
  /// request of the session.
  ///
  /// `false` when the device is still not read: no review opens, and the
  /// status row says that it could not be read, or that it is busy when
  /// another read or a write was in the way. A device that cannot be asked
  /// now (away, unreadable, read-only) is not read here: the review that
  /// is not opened for it says why.
  private func readFirst(_ device: DeviceModel) async -> Bool {
    guard device.lastReadIsOutdated, readOnly(device) == nil, unavailable(device) == nil else {
      return true
    }
    let reading = PageNotice.info(ReadFirstCopy.reading)
    window.notice = reading
    await device.reload()
    guard device.lastReadIsOutdated else {
      // Said of the read only: whatever replaced the line meanwhile stays.
      if window.notice == reading { window.notice = nil }
      return true
    }
    window.notice = .refused(unavailable(device) ?? "The device is busy.")
    return false
  }

  /// `open`, at once for a device whose last read is current, and after
  /// `readFirst` for one whose last read is outdated, unless that read
  /// failed.
  private func afterReading(_ device: DeviceModel, _ open: @escaping @MainActor () -> Void) {
    guard device.lastReadIsOutdated else {
      open()
      return
    }
    Task { if await readFirst(device) { open() } }
  }

  /// Writes the registered field's text to the draft. `false` when the
  /// field still holds text the draft lacks, or its commit put a refusal in
  /// the status row that was not there: what a review would list is then
  /// not what the person sees in the field.
  private func commitPendingEdit() -> Bool {
    let noticeBefore = window.notice
    window.commitPendingEdit()
    // Whatever the field put in the row is its own line.
    if window.notice != noticeBefore { lineOfTheField = window.notice }
    if window.hasTypedText { return false }
    if case .refused = window.notice, window.notice != noticeBefore { return false }
    return true
  }

  /// The review of the draft, as `.draft` or `.resave`.
  private func openWriteReview(_ kind: ReviewKind, on device: DeviceModel) {
    guard window.sheet == nil, commitPendingEdit() else { return }
    // A draft was set against readings. While they have stopped arriving,
    // or none has come yet, its review does not open: the header and the
    // menu offer none then, and a button of an alert that leads here is
    // told why in the page's row.
    if let held = heldByReadings(kind, on: device) {
      window.notice = .refused(held)
      return
    }
    // Finishing a restore of another unit's backup sends that unit's
    // settings. The question about that is skipped only where the record
    // says it was answered. Every restore the app starts has it so: the
    // record is written when a review is confirmed, and the review of
    // another unit's backup opens only after the question. That is a
    // property of these flows and not of the record, which anything else
    // may have written: without the word, it is asked, and its answer
    // leads to the restore's own review.
    if readOnly(device) == nil, let restore = device.unfinishedRestore,
      restore.backupSerial != device.id, !restore.crossUnitConfirmed,
      let backup = device.restoreToFinish?.backup,
      let confirmation = device.confirmation(forRestoring: backup)
    {
      // This question leads to the restore's review.
      askedBeforeTheDraftsReview[device.id] = nil
      window.enqueue(.crossUnit(confirmation))
      return
    }
    // The same restore, given up by an edit: the draft is the other
    // unit's settings with that edit, and writing it sends them. The
    // question is kept for that write and asked until it is answered; its
    // answer leads to this review. A draft that was reverted holds what
    // the device reports, and nothing is asked.
    if readOnly(device) == nil, let restore = device.unfinishedRestore,
      case .givenUp = restore.standing, device.draft.isDirty,
      restore.backupSerial != device.id, !restore.crossUnitConfirmed,
      let backup = device.restoreGivenUp,
      answeredAboutAnotherUnit[device.id] != backup.id,
      let confirmation = device.confirmation(forRestoring: backup)
    {
      askedBeforeTheDraftsReview[device.id] = kind
      window.enqueue(.crossUnit(confirmation))
      return
    }
    // A restore that is being finished is checked by no rule, like the
    // restore it was: its review opens whatever the backup holds.
    if device.restoreToFinish == nil,
      let block = device.draft.issues.first(where: { $0.severity == .block }),
      let content = device.draft.content
    {
      window.show(
        IssueCopy.page(of: block), on: device.id, focusing: IssueCopy.target(block, in: content))
      return
    }
    openReview(kind, on: device)
  }

  /// Why the review of `kind` waits for readings; `nil` when it does not.
  /// Only a write of the draft waits, by the rule the views have
  /// (`DeviceFacts.readingsHoldTheDraftsWrite`): storing again what a
  /// failed write left, finishing a restore and going back to a backup put
  /// settings where they belong whatever the readings say.
  func heldByReadings(_ kind: ReviewKind, on device: DeviceModel) -> String? {
    guard kind == .draft else { return nil }
    var facts = DeviceFacts(device, in: model)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = environment.timeZone
    facts.today = calendar.startOfDay(for: environment.now())
    // What was typed and not entered has been entered by now.
    guard facts.readingsHoldTheDraftsWrite(draftIsDirty: device.draft.isDirty, hasPendingEdit: false)
    else { return nil }
    return facts.readingsRefusal(locale: environment.locale, timeZone: environment.timeZone)
  }

  /// Whether a review opened.
  @discardableResult private func openRestoreReview(
    of backup: Backup, onto device: DeviceModel, asksAboutAnotherUnit: Bool
  ) -> Bool {
    // Before anything is asked about the backup: no answer leads on.
    if let reason = readOnly(device) {
      window.notice = .refused(reason)
      return false
    }
    guard let confirmation = device.confirmation(forRestoring: backup) else {
      window.notice = .refused(
        "Connect the QUADRO and wait for it to be read before restoring a backup.")
      return false
    }
    // What was read is the device's running settings. While a save is not
    // confirmed it says nothing of what the device has stored, and a
    // restore sends a save: then there is something to restore.
    if device.unsavedReports.isEmpty, let snapshot = device.snapshot,
      snapshot.config == backup.config, snapshot.names == backup.names
    {
      window.notice = .info(Self.nothingToRestore)
      return false
    }
    if asksAboutAnotherUnit, confirmation.isCrossUnit {
      // Asked for this restore: its answer leads to the restore's review,
      // whatever was asked before a write of the draft and cancelled.
      askedBeforeTheDraftsReview[device.id] = nil
      window.enqueue(.crossUnit(confirmation))
      return false
    }
    return openReview(.restore(confirmation), on: device)
  }

  /// The review of `kind` again, with what the device and the draft hold
  /// now, and a line (`notice`) saying that they changed. The question of a restore is
  /// built anew. When it cannot be asked now the sheet closes, and the
  /// status row says why.
  private func showAgain(
    _ kind: ReviewKind, on device: DeviceModel, because notice: String = settingsChangedNotice
  ) {
    window.sheet = nil
    let reopened =
      if case .restore(let stale) = kind {
        openRestoreReview(of: stale.backup, onto: device, asksAboutAnotherUnit: false)
      } else {
        openReview(kind, on: device)
      }
    if reopened { window.notice = .info(notice) }
  }

  /// Said of a read, which is all the app has: not that the device holds
  /// the backup.
  static let nothingToRestore =
    "The device has the same settings as this backup. Nothing to restore."
  /// The draft or the model's read changed while the review was open.
  nonisolated static let settingsChangedNotice =
    "The settings changed while the review was open. Nothing was written; check them again."
  /// The device was read again at the write and no longer held what the
  /// review showed. Said of the read, not of who changed it.
  nonisolated static let deviceChangedNotice =
    "The device’s settings were read again and differ from the ones this review showed."
    + " Nothing was written; check the changes again."

  // MARK: - Private: what stands in the way

  /// Why nothing is written in a session started with the read-only flag.
  nonisolated static let readOnlyRefusal = ReadOnlyCopy.nothingIsSent

  /// Why nothing can be sent to `device` whatever its state: the app was
  /// started read-only. It is still read, so this is no part of
  /// `unavailable`.
  private func readOnly(_ device: DeviceModel) -> String? {
    device.isReadOnly ? Self.readOnlyRefusal : nil
  }

  /// Why `device` can be sent nothing now; `nil` for one that is attached,
  /// read and not being written.
  private func unavailable(_ device: DeviceModel) -> String? {
    switch device.state {
    case .inSync, .draftPending, .verifyFailed, .writeIncomplete: nil
    case .offline: DeviceStateCopy.notConnected
    case .connecting: "The device is being read."
    case .unreadable: Self.couldNotBeRead
    case .writing: DeviceStateCopy.beingWritten
    }
  }

  private static let couldNotBeRead = "The device could not be read."

  private static func isUnreadable(_ state: DeviceState) -> Bool {
    if case .unreadable = state { true } else { false }
  }

  /// Whether `state` is one of a device that is attached, read and at
  /// rest: the states `unavailable` has no reason against.
  private static func isRead(_ state: DeviceState) -> Bool {
    switch state {
    case .inSync, .draftPending, .verifyFailed, .writeIncomplete: true
    case .offline, .connecting, .unreadable, .writing: false
    }
  }

  /// Why confirming `kind` would send nothing; `nil` when it has a pass.
  private func nothingToSend(_ kind: ReviewKind, to device: DeviceModel) -> String? {
    guard let plan = plan(for: kind, on: device) else {
      return kind == .automaticRestore
        ? "The backup taken before the write is no longer available." : "There is nothing to write."
    }
    return plan.passes.isEmpty ? "There is nothing to write." : nil
  }

  /// Why the draft cannot be written; `nil` for a restore, which writes a
  /// backup as it is, whatever blocks the draft has.
  private func block(against kind: ReviewKind, on device: DeviceModel) -> String? {
    switch kind {
    case .restore, .automaticRestore:
      return nil
    case .draft, .resave:
      if device.restoreToFinish == nil,
        let block = device.draft.issues.first(where: { $0.severity == .block }),
        let content = device.draft.content
      {
        return "Cannot write: "
          + IssueCopy.head(block, in: content, locale: environment.locale, namesFan: true)
      }
      // A read that is still running: the state does not show it.
      return device.canWrite ? nil : "The device is busy."
    }
  }

  // MARK: - Private: confirming

  /// What `device` is to hold once `kind` is confirmed.
  private func target(of kind: ReviewKind, on device: DeviceModel) -> DraftContent? {
    switch kind {
    case .draft, .resave: device.draft.content
    case .restore(let confirmation): Self.content(of: confirmation.backup)
    // Of the failed write of this run or, after a relaunch, the backup
    // the record names.
    case .automaticRestore: device.automaticBackup.map(Self.content(of:))
    }
  }

  private func conclude(
    _ outcome: WriteOutcome, of kind: ReviewKind, _ attempt: Attempt, on device: DeviceModel,
    listedBefore: Set<String>, issuesBefore: IssueSnapshot
  ) {
    switch outcome {
    case .written:
      attempts[device.id] = nil
      tries.removeAll { $0.serial == device.id }
      standingRevision += 1
      written = Written(
        serial: device.id, plan: attempt.plan,
        backups: model.backups.backups(for: device.id).filter { !listedBefore.contains($0.id) },
        changedLighting: attempt.changedLighting)
      // The outcome and what the write brought, as one announcement: a
      // second one would cut the first off.
      announce(
        AnnouncementPlanner.forOutcome(
          nil,
          newIssues: AnnouncementPlanner.forIssues(
            from: issuesBefore, to: IssueSnapshot(device),
            device: AnnouncementPlanner.deviceName(of: device, in: model),
            locale: environment.locale)))
    case .refused(.staleConfirmation):
      showAgain(kind, on: device)
    case .refused(.deviceChanged):
      // The model has read the device again: the review is built anew on
      // what it holds now.
      showAgain(kind, on: device, because: Self.deviceChangedNotice)
    case .refused, .failed, .cancelled:
      window.sheet = nil
      // Only a call the model recorded a failure for is the write that
      // failed: one that sent nothing leaves an earlier failure on record,
      // and that failure is still about the earlier write.
      if outcome == .failed, device.nothingSent == nil, device.failure != nil {
        // The failure is of this write, and so is the read after it.
        var recorded = attempt
        recorded.readAtFailure = device.snapshot
        attempts[device.id] = recorded
        rereadSinceFailure.remove(device.id)
        standingRevision += 1
      }
      let classified = FailureCopy.classify(
        outcome: outcome, failure: device.failure, nothingSent: device.nothingSent,
        serial: device.id, draft: device.draft.content, locale: environment.locale)
      guard let classified else { return }
      // An alert about a write that sent nothing names no device, and one
      // equal to the last in line is not queued. With several devices the
      // serial goes into its payload, so that each device has its alert and
      // its alert finds its device.
      let route =
        model.devices.count > 1 ? Self.withSerial(device.id, classified) : classified
      // One that is in line already, anywhere in it, is not queued again:
      // it stays the alert of the try that raised it.
      if note(attempt, of: device, thatRaised: route) { window.enqueue(route) }
      announce(AnnouncementPlanner.forOutcome(alertText(for: route, locale: environment.locale)))
    }
  }

  /// Keeps `attempt` with `route` when that is an alert about a try that
  /// sent nothing, and says whether `route` is to be queued. An equal
  /// alert that is still in line, wherever in it, is about an earlier try
  /// and stays so: the new try adds nothing to the line. Every other
  /// alert is queued as the window queues it.
  private func note(
    _ attempt: Attempt, of device: DeviceModel, thatRaised route: AlertRoute
  ) -> Bool {
    switch route {
    case .backupFailed, .nothingSent: break
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .crossUnit, .deleteBackup,
      .quit, .openOnHardware, .notOpenedOnHardware:
      return true
    }
    guard window.alert != route, !window.waitingAlerts.contains(route) else { return false }
    tries.removeAll { $0.alert == route }
    tries.append(Try(alert: route, serial: device.id, attempt: attempt))
    return true
  }

  private func announce(_ text: String?) {
    if let text { environment.announce(text) }
  }

  // MARK: - Private: alerts

  private static func withSerial(_ serial: String, _ route: AlertRoute) -> AlertRoute {
    switch route {
    case .backupFailed(let reason): .backupFailed("\(serial)\(serialSeparator)\(reason)")
    case .nothingSent(let reason): .nothingSent("\(serial)\(serialSeparator)\(reason)")
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .crossUnit, .deleteBackup,
      .quit, .openOnHardware, .notOpenedOnHardware:
      route
    }
  }

  /// `route` as the copy takes it, and the serial its payload carried.
  private static func withoutSerial(_ route: AlertRoute) -> (route: AlertRoute, serial: String?) {
    func split(_ payload: String) -> (serial: String, reason: String)? {
      guard let separator = payload.firstIndex(of: serialSeparator) else { return nil }
      return (
        String(payload[..<separator]), String(payload[payload.index(after: separator)...])
      )
    }
    switch route {
    case .backupFailed(let payload):
      guard let parts = split(payload) else { return (route, nil) }
      return (.backupFailed(parts.reason), parts.serial)
    case .nothingSent(let payload):
      guard let parts = split(payload) else { return (route, nil) }
      return (.nothingSent(parts.reason), parts.serial)
    case .verifyFailed, .disconnected, .writeFailed, .reconnected, .crossUnit, .deleteBackup,
      .quit, .openOnHardware, .notOpenedOnHardware:
      return (route, nil)
    }
  }

  /// The device an alert is about; `nil` for an alert about none.
  private func device(of route: AlertRoute) -> DeviceModel? {
    switch route {
    case .verifyFailed(let serial), .disconnected(let serial), .writeFailed(let serial),
      .reconnected(let serial, _):
      return model.device(serial: serial)
    case .crossUnit(let confirmation):
      return model.device(serial: confirmation.targetSerial)
    case .backupFailed, .nothingSent:
      if let serial = Self.withoutSerial(route).serial { return model.device(serial: serial) }
      // Without a serial there was one device when it was queued: the one
      // whose try raised it.
      return (tries.last { $0.alert == route }?.serial).flatMap(model.device(serial:))
    case .deleteBackup, .quit, .openOnHardware, .notOpenedOnHardware:
      return nil
    }
  }

  /// Takes the alerts about a reconnection of the device `serial` out of
  /// the line, the one on screen included. The others keep their order.
  /// Whether there is one is asked of the line itself: with none, the line
  /// is left as it is.
  private func dropReconnectionAlerts(of serial: String) {
    func isOfTheDevice(_ alert: AlertRoute) -> Bool {
      if case .reconnected(serial, _) = alert { true } else { false }
    }
    let line = [window.alert].compactMap { $0 } + window.waitingAlerts
    guard line.contains(where: isOfTheDevice) else { return }
    var kept: [AlertRoute] = []
    while let alert = window.alert {
      window.dismissAlert()
      if isOfTheDevice(alert) { continue }
      kept.append(alert)
    }
    for alert in kept { window.enqueue(alert) }
  }

  /// Whether `device`, as it was last read, holds the backup of the failed
  /// write in both reports; `nil` without a failure.
  private func equalsBackupOfFailure(_ device: DeviceModel) -> Bool? {
    guard let backup = device.failure?.backup, let snapshot = device.snapshot else { return nil }
    return snapshot.config == backup.config && snapshot.names == backup.names
  }

  /// Moves the backup's folder to the Trash; a backup without a file is
  /// removed from the store, when the alert said so. A failure is a
  /// refusal in the status row, with the system's reason.
  private func delete(_ backup: Backup, permanently: Bool) async {
    do {
      if let url = model.backups.fileURL(for: backup) {
        try environment.trash(url)
      } else if permanently {
        try await model.backups.delete(backup)
      } else {
        // The alert promised the Trash, from which a backup can be put back.
        window.notice = .refused("The backup was not deleted: it cannot be moved to the Trash.")
        return
      }
    } catch {
      window.notice = .refused(Self.notDeleted(because: error))
    }
    await model.backups.refresh()
  }

  /// A reason of the app's own is a fragment and stands after a colon; the
  /// system's is a sentence.
  private static func notDeleted(because error: any Error) -> String {
    var reason = error.localizedDescription
    if case .invalid(let description)? = error as? BackupImportError { reason = description }
    if !reason.hasSuffix(".") { reason += "." }
    let isSentence = reason.first?.isUppercase == true
    return "The backup was not deleted" + (isSentence ? ". " : ": ") + reason
  }

  private static func content(of backup: Backup) -> DraftContent {
    DraftContent(reading: backup.config, names: backup.names)
  }

  /// For an alert about no device: its text takes nothing from these.
  private static let noDevice = DeviceFacts(
    serial: "", state: .offline, isAttached: false, liveIsStale: true, settingsReadAt: nil,
    lastReportAt: nil, changeCount: 0, label: nil, firmwareUnverified: false,
    deviceChangedWhileAway: false, hasFailure: false, hasAutomaticBackup: false,
    unsavedReports: [])
}

/// Tells each new step of a write on one device, in order, until it is
/// stopped. Steps that pass between two turns of the main actor are told as
/// one: `old` is the step told before, not always the one before `new`.
@MainActor final class WriteProgressFollower {
  private let device: DeviceModel
  private let tell: @MainActor (_ old: WriteProgress?, _ new: WriteProgress) -> Void
  private var last: WriteProgress?
  private var isFollowing = true

  init(
    _ device: DeviceModel,
    tell: @escaping @MainActor (_ old: WriteProgress?, _ new: WriteProgress) -> Void
  ) {
    self.device = device
    self.tell = tell
    follow()
  }

  func stop() {
    isFollowing = false
  }

  private func follow() {
    // One registration announces one change, and before it is in place:
    // the state is read, and followed anew, on the main actor after it.
    withObservationTracking {
      _ = device.state
    } onChange: { [weak self] in
      Task { @MainActor in self?.stateChanged() }
    }
  }

  private func stateChanged() {
    guard isFollowing else { return }
    if case .writing(let progress) = device.state, progress != last {
      tell(last, progress)
      last = progress
    }
    follow()
  }
}
