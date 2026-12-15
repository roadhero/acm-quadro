import Foundation
import Observation
import QuadroKit

/// Why a device is not dropped from the list. One reason is given, the
/// first that holds in the order of the cases: the rule is here and nowhere
/// else, for `AppModel.forget` and for whoever offers it.
public enum ForgetRefusal: Equatable, Sendable {
  /// It is attached: only a device that has gone is dropped.
  case attached
  /// A write or a restore that began before it went is still running.
  case writing
  /// A restore of a backup onto it was begun and is not known to have
  /// ended (`DeviceModel.hasRestoreOnRecord`). The record outlives the
  /// model, but only the model shows it, and what it has found out of the
  /// backup is kept by the model alone.
  case restoreOnRecord
  /// A report was set without a save known to have stored it. The record
  /// of that outlives the model, and the model is what shows it.
  case saveUnconfirmed
  /// A write that failed is on record. The failure and the backup it
  /// points to are kept by the model alone: dropping it would lose the way
  /// back to that backup.
  case failureOnRecord
  /// The draft has edits that were not written, in `count` fields.
  case unwrittenChanges(count: Int)

  /// The first reason that holds; `nil` when none does. `unwrittenChanges`
  /// is the number of changed fields of a draft with edits, and `nil` for
  /// a draft without.
  public static func reason(
    isAttached: Bool, isWriting: Bool, hasRestoreOnRecord: Bool, hasUnsavedReports: Bool,
    hasFailure: Bool, unwrittenChanges: Int?
  ) -> ForgetRefusal? {
    if isAttached { return .attached }
    if isWriting { return .writing }
    if hasRestoreOnRecord { return .restoreOnRecord }
    if hasUnsavedReports { return .saveUnconfirmed }
    if hasFailure { return .failureOnRecord }
    if let unwrittenChanges { return .unwrittenChanges(count: unwrittenChanges) }
    return nil
  }
}

/// The devices the app knows and the stores they share. Made once, at the
/// composition root, with the provider and the environment of the run.
@MainActor @Observable public final class AppModel {
  /// In the order they were first seen. A device that goes away stays
  /// listed, offline, with its draft.
  public private(set) var devices: [DeviceModel] = []
  /// The serials the provider's latest list has more than once, sorted.
  /// Of the devices under such a serial only the first listed is shown and
  /// used; the app has no model for the others and sends them nothing.
  /// Empty again once a list has every serial once.
  public private(set) var serialsListedMoreThanOnce: [String] = []
  public let labels: DeviceLabels
  /// How many LEDs the strip of each device is said to have.
  public let stripLengths: StripLengths
  public let presets: FanPresetLibrary
  public let lightPresets: LightPresetLibrary
  public let backups: BackupLibrary
  public let proven: ProvenRegistry

  private let provider: any QuadroDeviceProvider
  private let environment: AppEnvironment
  /// Whether a restore of `backup` onto the unit it was taken from is on
  /// record as begun and not ended, whether or not that unit was connected
  /// in this run. A restore of it onto another unit is known only to that
  /// unit's model (`DeviceModel.holdsBackupOfRestoreOnRecord`).
  public func ownRestoreOnRecordNames(_ backup: Backup) -> Bool {
    environment.pendingSaves.unfinishedRestore(for: backup.serial)?.names(backup) ?? false
  }

  /// The app was started read-only: no device of this run is written.
  public var isReadOnly: Bool { environment.isReadOnly }

  public init(provider: any QuadroDeviceProvider, environment: AppEnvironment) {
    self.provider = provider
    self.environment = environment
    self.labels = DeviceLabels(file: environment.directories.labelsFile)
    self.stripLengths = StripLengths(file: environment.directories.stripLengthsFile)
    self.presets = FanPresetLibrary(
      directory: environment.directories.presets, now: environment.now)
    self.lightPresets = LightPresetLibrary(
      directory: environment.directories.lightPresets, now: environment.now)
    self.backups = BackupLibrary(environment: environment)
    self.proven = .current
  }

  /// A draft with edits, a report that was set and never confirmed saved,
  /// or a restore that was begun and not finished, on any device: what
  /// quitting now would leave undone.
  public var hasUnwrittenChanges: Bool {
    devices.contains {
      $0.draft.isDirty || !$0.unsavedReports.isEmpty || $0.unfinishedRestore != nil
    }
  }

  /// Follows the provider's device list until the task is cancelled.
  /// Started once, by the app.
  public func run() async {
    await withDiscardingTaskGroup { reads in
      for await listed in await provider.attachedDevices() {
        show(listed, reads: &reads)
      }
    }
  }

  public func device(serial: String) -> DeviceModel? {
    devices.first { $0.id == serial }
  }

  /// Why `device` would not be dropped from the list now; `nil` when
  /// `forget` would drop it.
  public func forgetRefusal(for device: DeviceModel) -> ForgetRefusal? {
    ForgetRefusal.reason(
      isAttached: device.isAttached, isWriting: device.isWriting,
      hasRestoreOnRecord: device.hasRestoreOnRecord,
      hasUnsavedReports: !device.unsavedReports.isEmpty, hasFailure: device.failure != nil,
      unwrittenChanges: device.draft.isDirty ? device.draft.changes.count : nil)
  }

  /// Drops a device from the list, unless `forgetRefusal(for:)` has a
  /// reason against it, which is then returned and nothing is changed.
  /// Only the model goes: the device's label, backups and presets and the
  /// record of unconfirmed saves stay as they are, and the device is listed
  /// again, as a new model, when the provider next lists it.
  @discardableResult public func forget(_ device: DeviceModel) -> ForgetRefusal? {
    if let refusal = forgetRefusal(for: device) { return refusal }
    devices.removeAll { $0 === device }
    return nil
  }

  // MARK: - Private

  /// Brings the models in line with one list from the provider. A model is
  /// attached or detached before this returns, so the next list finds it
  /// so; only the first read of each device runs on, beside the others.
  private func show(_ listed: [AttachedDevice], reads: inout DiscardingTaskGroup) {
    var serials: Set<String> = []
    var repeated: Set<String> = []
    for attached in listed {
      guard serials.insert(attached.id).inserted else {
        // A second device under a serial already listed is left alone.
        repeated.insert(attached.id)
        continue
      }
      let model: DeviceModel
      if let known = device(serial: attached.id) {
        if known.isAttached {
          guard known.attachment != attached.attachment else { continue }
          // Gone and back between two lists: the transport the model has
          // is of the device that went.
          known.detach()
        }
        model = known
      } else {
        model = DeviceModel(serial: attached.id, environment: environment, backups: backups)
        devices.append(model)
      }
      let connection = model.connect(attached.transport, attachment: attached.attachment)
      reads.addTask { await model.completeAttach(connection) }
    }
    for model in devices where model.isAttached && !serials.contains(model.id) {
      model.detach()
    }
    note(repeated: repeated.sorted())
  }

  /// Keeps `serialsListedMoreThanOnce` and says each serial on standard
  /// error when it first shows up there.
  private func note(repeated: [String]) {
    guard repeated != serialsListedMoreThanOnce else { return }
    for serial in repeated where !serialsListedMoreThanOnce.contains(serial) {
      FileHandle.standardError.write(Data((Self.repeatedSerialNotice(serial) + "\n").utf8))
    }
    serialsListedMoreThanOnce = repeated
  }

  /// What standard error is told of a serial listed more than once.
  static func repeatedSerialNotice(_ serial: String) -> String {
    "ACM: more than one connected device gives the serial \(serial). "
      + "Only the first listed is shown and used; nothing is sent to the others."
  }
}
