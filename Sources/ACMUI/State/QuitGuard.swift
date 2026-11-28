import AppKit
import QuadroAppCore
import QuadroKit

/// Whether the app may quit: at once, after asking, or not for now.
///
/// Closing the only window quits the app, so the window asks the same
/// question before it closes.
public enum QuitGuard {
  public enum Decision: Equatable, Sendable {
    case allow
    /// A write runs, and still has time to end.
    case refuseWhileWriting
    /// A sheet is open over the window. A question asked now would stay
    /// unseen until the sheet closes and then come up unasked for, so
    /// nothing is asked and nothing is kept for later.
    case refuseUnderSheet
    /// A field holds text it refused to enter: the refusal is on screen,
    /// and the text would be lost unseen.
    case refuseUnenteredText
    case ask(QuitPrompt)
  }

  /// What quitting does now.
  ///
  /// `devices` are all the devices the app lists. `isWriting` is
  /// `FlowController.isWriting`: a device that was disconnected under a
  /// write reads `.offline` while the write is still running, so the
  /// states alone do not say it. `hasSheet` is whether a sheet or the file
  /// panel is open over the window. `editRefused` is whether the field being
  /// edited would not enter its text. `confirmed` is whether the person
  /// has agreed to quit with work undone (`WindowState.quitConfirmed`).
  /// `overdueWrite` is `FlowController.overdueWrite`: the reports on record
  /// as unsaved once the running write is past the time it may take, and
  /// `nil` until then.
  ///
  /// A write that still has time is never quit under, confirmed or not;
  /// nor is a sheet, or text a field refused. A write that is overdue is
  /// asked about and can be quit under: it may never end, and the sheet
  /// over the window is its own. Unwritten changes are asked about before
  /// a save that was not confirmed: the count is that of all devices.
  public static func decide(
    devices: [(DeviceFacts, DraftFacts)], isWriting: Bool, hasSheet: Bool, editRefused: Bool,
    confirmed: Bool, overdueWrite: Set<WriteStage>? = nil
  ) -> Decision {
    let writes =
      isWriting
      || devices.contains { facts, _ in
        if case .writing = facts.state { true } else { false }
      }
    if writes {
      guard let unsaved = overdueWrite else { return .refuseWhileWriting }
      return confirmed ? .allow : .ask(.writeOverdue(unsaved: unsaved))
    }
    if hasSheet { return .refuseUnderSheet }
    if editRefused { return .refuseUnenteredText }
    if confirmed { return .allow }
    if devices.contains(where: { _, draft in draft.isDirty }) {
      return .ask(.changes(devices.reduce(0) { $0 + $1.0.changeCount }))
    }
    if devices.contains(where: { facts, _ in !facts.unsavedReports.isEmpty }) {
      return .ask(.unsavedReportsOnly)
    }
    return .allow
  }

  /// What the application is told when it asks whether it may terminate:
  /// now, and only for `.allow`. Never later: nothing here waits.
  public static func terminateReply(for decision: Decision) -> NSApplication.TerminateReply {
    switch decision {
    case .allow: .terminateNow
    case .refuseWhileWriting, .refuseUnderSheet, .refuseUnenteredText, .ask: .terminateCancel
    }
  }

  /// The reply for the app whose window shows `root`; an app without one
  /// has nothing to lose.
  ///
  /// `beep` is the sound of a request that is refused with nothing to show
  /// for it: the system's, unless a test listens.
  @MainActor public static func terminateReply(
    _ root: AppRoot?, beep: @MainActor () -> Void = systemBeep
  ) -> NSApplication.TerminateReply {
    guard let root else { return .terminateNow }
    return terminateReply(for: settle(root, beep: beep))
  }

  /// Asked when the window is about to close: `true` lets it go ahead.
  @MainActor public static func mayQuit(
    _ root: AppRoot, beep: @MainActor () -> Void = systemBeep
  ) -> Bool {
    settle(root, beep: beep) == .allow
  }

  /// The system's alert sound.
  @MainActor public static func systemBeep() {
    NSSound.beep()
  }

  /// Decides for the models of `root`, and says the reason for anything
  /// but `.allow`: the status row's refusal while a write runs, the
  /// field's own refusal of its text, or the alert that asks. Under a
  /// sheet there is nowhere to say it: the request is answered with
  /// `beep`, and no alert is put in line.
  ///
  /// What is typed and not yet entered is entered first, so it counts.
  /// The person's agreement is used up here: it lets one quit through.
  @MainActor static func settle(_ root: AppRoot, beep: @MainActor () -> Void) -> Decision {
    let window = root.window
    let noticeBefore = window.notice
    window.commitPendingEdit()
    // As before a review: the field kept its text, or said why not. A
    // field whose text is no part of the draft, the label, says so itself.
    var editRefused = window.hasTypedText || window.keepsRefusedText
    if case .refused = window.notice, window.notice != noticeBefore { editRefused = true }
    let confirmed = window.quitConfirmed
    window.quitConfirmed = false
    let decision = decide(
      devices: root.model.devices.map { (DeviceFacts($0, in: root.model), DraftFacts($0.draft)) },
      isWriting: root.flows.isWriting,
      hasSheet: window.sheet != nil || window.isChoosingFile, editRefused: editRefused,
      confirmed: confirmed, overdueWrite: root.flows.overdueWrite)
    switch decision {
    case .allow, .refuseUnenteredText:
      break
    case .refuseWhileWriting:
      window.notice = .refused(CommandCopy.quitWhileWriting)
    case .refuseUnderSheet:
      beep()
    case .ask(.writeOverdue(let unsaved)):
      // Asked in the write sheet, at once: an alert of the window would
      // wait under that sheet, and behind any alert already in line.
      if case .writing = window.sheet {
        window.quitUnderWrite = unsaved
      } else {
        window.enqueue(.quit(.writeOverdue(unsaved: unsaved)))
      }
    case .ask(let prompt):
      window.enqueue(.quit(prompt))
    }
    return decision
  }
}
