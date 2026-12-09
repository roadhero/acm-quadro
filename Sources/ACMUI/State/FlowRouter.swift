import QuadroAppCore
import QuadroKit

/// Which passes a write takes, and which alert follows a reconnection.
public enum FlowRouter {
  /// What confirming `kind` sends.
  ///
  /// `draft` is what the device is to hold and `device` what it holds;
  /// `unsaved` are the reports that were set without a confirmed save. A
  /// draft sends a report when it differs from the device's, or is one of
  /// `unsaved`: the settings first, then the names. A restore always sends
  /// both, whatever the device holds.
  ///
  /// `finishing` are the passes of a restore that failed and that writing
  /// the draft finishes (`DeviceModel.restoreToFinish`): then those are
  /// sent, as a restore, and not what the draft's fields would send.
  public static func plan(
    for kind: ReviewKind, draft: DraftContent, device: DraftContent, unsaved: Set<WriteStage>,
    finishing: [WriteStage]? = nil
  ) -> WritePlan {
    switch kind {
    case .draft, .resave:
      if let finishing { return WritePlan(passes: finishing, isRestore: true) }
      var passes: [WriteStage] = []
      if draft.config != device.config || unsaved.contains(.config) { passes.append(.config) }
      if draft.names != device.names || unsaved.contains(.names) { passes.append(.names) }
      return WritePlan(passes: passes, isRestore: false)
    case .restore, .automaticRestore:
      return WritePlan(passes: [.config, .names], isRestore: true)
    }
  }

  /// The alert to show when a device has gone from `old` to `new`: the one
  /// about a write that was interrupted, once the device is back and read,
  /// while a failed write or a save that was not confirmed is on record.
  /// `nil` for every other change of state.
  ///
  /// `sent` is what the interrupted write was sending and `device` what the
  /// device was just read to hold: see `holdsNewSettings`. The fact in the
  /// route is of this read. Whoever words the alert later asks again.
  public static func afterAttach(
    serial: String, old: DeviceState, new: DeviceState, sent: DraftContent?,
    device: DraftContent?, unsaved: Set<WriteStage>, hasFailure: Bool,
    isFirstReadSinceAttach: Bool = false
  ) -> AlertRoute? {
    switch old {
    case .offline, .connecting: break
    // The first read after the attach failed, and this one is the first
    // that was answered: it says what the device holds, as the attach's
    // own read would have.
    case .unreadable where isFirstReadSinceAttach: break
    case .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete, .unreadable:
      return nil
    }
    switch new {
    case .inSync, .draftPending, .verifyFailed, .writeIncomplete: break
    case .connecting, .writing, .unreadable, .offline: return nil
    }
    guard !unsaved.isEmpty || hasFailure else { return nil }

    return .reconnected(
      serial: serial,
      holdsNewSettings: holdsNewSettings(sent: sent, device: device, unsaved: unsaved))
  }

  /// Whether the device holds what it was sent without a confirmed save:
  /// every report of `unsaved` reads on `device` as `sent` has it. A report
  /// that was never sent, the names after a settings pass that was
  /// interrupted, says nothing either way. `false` with nothing unsaved,
  /// when there are no new settings that could be lost, and without a
  /// record of what was sent or a read to compare it with.
  public static func holdsNewSettings(
    sent: DraftContent?, device: DraftContent?, unsaved: Set<WriteStage>
  ) -> Bool {
    guard let sent, let device, !unsaved.isEmpty else { return false }
    return unsaved.allSatisfy { report in
      switch report {
      case .config: sent.config == device.config
      case .names: sent.names == device.names
      }
    }
  }

  /// What a device that is back holds of what a failed write had sent it:
  /// for each report that was sent, whether `device`, as it was just read,
  /// has it as `sent` has it. A report whose pass ended before its set (at
  /// the read or the backup), or never began, was not sent and is `nil`.
  /// `nil` altogether without a record of what was sent, a read, a failure
  /// or the plan, and for a plan that never held the report that failed.
  public static func reread(
    sent: DraftContent?, device: DraftContent?, failure: WriteFailure?, plan: WritePlan?
  ) -> FailureCopy.Reread? {
    guard let sent, let device, let failure, let plan else { return nil }
    // A plan without the report that failed is not the plan of that failure.
    guard plan.passes.contains(failure.report) else { return nil }
    func wasSent(_ stage: WriteStage) -> Bool {
      guard plan.passes.contains(stage) else { return false }
      if failure.report == stage {
        switch failure.lastStep {
        case .reading, .backingUp: return false
        case .writing, .verifyingWrite, .waiting, .saving, .verifyingSave: return true
        }
      }
      // The settings go first: they were sent when it is the names that failed.
      return stage == .config
    }
    return FailureCopy.Reread(
      settings: wasSent(.config) ? sent.config == device.config : nil,
      names: wasSent(.names) ? sent.names == device.names : nil)
  }
}
