import Foundation
import QuadroKit

/// Where the app keeps its files. Everything lies below `root`.
public struct AppDirectories: Sendable, Equatable {
  public var root: URL

  /// The directory of a `FileBackupStore`: `<serial>/<stamp>/` below it.
  public var backups: URL { root.appendingPathComponent("Backups", isDirectory: true) }
  public var presets: URL { root.appendingPathComponent("Presets", isDirectory: true) }
  /// The lighting presets, apart from the fan presets: each library takes
  /// every `.json` in its directory for one of its own.
  public var lightPresets: URL { root.appendingPathComponent("LightPresets", isDirectory: true) }
  public var labelsFile: URL { root.appendingPathComponent("labels.json", isDirectory: false) }
  public var stripLengthsFile: URL {
    root.appendingPathComponent("strip-lengths.json", isDirectory: false)
  }
  public var pendingFile: URL { root.appendingPathComponent("pending.json", isDirectory: false) }
  /// Where the exchanges with real devices are kept: a folder for each
  /// launch, and in it one for each device.
  public var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }

  /// The folder of the launch that began at `date`: `Logs/20261123T140212Z`.
  public func logs(ofLaunchAt date: Date) -> URL {
    let stamp = ISO8601DateFormatter.string(
      from: date, timeZone: .gmt,
      formatOptions: [.withYear, .withMonth, .withDay, .withTime, .withTimeZone])
    return logs.appendingPathComponent(stamp, isDirectory: true)
  }

  public init(root: URL) {
    self.root = root
  }

  /// `~/Library/Application Support/ACM`: the directory the device lock is
  /// taken in (`DeviceLock.standardDirectory`), which is the only place
  /// that names the user's real home directory. A test builds a root of
  /// its own.
  public static var standard: AppDirectories {
    AppDirectories(root: DeviceLock.standardDirectory)
  }

  /// `~/Library/Application Support/ACM Demo`: what the demo device saves
  /// stays apart from the labels, presets and backups of real devices.
  public static var demo: AppDirectories {
    AppDirectories(
      root: standard.root.deletingLastPathComponent()
        .appendingPathComponent("ACM Demo", isDirectory: true))
  }
}

/// Times of a write given on the command line for one launch, in place of
/// the ones an environment starts with; `nil` leaves a time as it is. For
/// the bench session, which measures the least that holds.
public struct WriteTimingOverrides: Equatable, Sendable {
  public var settleTime: Duration?
  public var readRetryPause: Duration?

  public init(settleTime: Duration? = nil, readRetryPause: Duration? = nil) {
    self.settleTime = settleTime
    self.readRetryPause = readRetryPause
  }
}

/// Everything the models reach outside themselves for, apart from the
/// devices: files, backups, waiting and the time.
public struct AppEnvironment: Sendable {
  public var directories: AppDirectories
  public var backups: any BackupStore
  /// The stored backups that do not load, and other entries that are not one.
  public var damagedBackups: @Sendable () throws -> [URL]
  /// Where a backup lies on disk, for "reveal file"; `nil` when the store
  /// has no files.
  public var backupURL: @Sendable (Backup) -> URL?
  public var sleep: @Sendable (Duration) async throws -> Void
  public var now: @Sendable () -> Date
  /// The wait between a set and the save.
  public var saveDelay: Duration
  /// The wait between a set or a save and its read-back. On one device a
  /// read 2 ms after a set was refused and reads 54 ms after one were
  /// answered; the least that holds is not established.
  public var settleTime: Duration
  /// The wait before the one second try of a read-back the device refused.
  public var readRetryPause: Duration
  /// How long a session waits for one call on the transport before it
  /// gives the call up as timed out; `nil` waits for ever. It is timed by
  /// `sleep`, so an environment whose `sleep` returns at once must leave it
  /// `nil`. On a device a set that hung came back after 5 s by itself.
  public var transportDeadline: Duration?
  /// How long after a status report the readings count as stale when no
  /// other has come; `nil` never lets them go stale by age. For a real
  /// device, which sends a report about every second. A simulated one
  /// sends one when something changes, and has none.
  public var readingsStaleAfter: Duration?
  /// The reports each device was sent without a confirmed save.
  public var pendingSaves: any PendingSaves
  /// The app was started to read devices and send them nothing: the models
  /// refuse every write and restore before anything is done for it.
  public var isReadOnly = false

  public init(
    directories: AppDirectories,
    backups: any BackupStore,
    damagedBackups: @escaping @Sendable () throws -> [URL],
    backupURL: @escaping @Sendable (Backup) -> URL?,
    sleep: @escaping @Sendable (Duration) async throws -> Void,
    now: @escaping @Sendable () -> Date,
    saveDelay: Duration,
    settleTime: Duration = AppEnvironment.defaultSettleTime,
    readRetryPause: Duration = AppEnvironment.defaultReadRetryPause,
    transportDeadline: Duration? = nil,
    pendingSaves: any PendingSaves = MemoryPendingSaves()
  ) {
    self.directories = directories
    self.backups = backups
    self.damagedBackups = damagedBackups
    self.backupURL = backupURL
    self.sleep = sleep
    self.now = now
    self.saveDelay = saveDelay
    self.settleTime = settleTime
    self.readRetryPause = readRetryPause
    self.transportDeadline = transportDeadline
    self.pendingSaves = pendingSaves
  }

  /// The wait between a set and the save that was proven on a device.
  public static let defaultSaveDelay = Duration.seconds(4)
  /// With margin: nothing shorter is used until it is shown to hold.
  public static let defaultSettleTime = Duration.seconds(1)
  /// With margin, like the settle time.
  public static let defaultReadRetryPause = Duration.seconds(1)
  /// A few of the device's periods of about a second: one report that is
  /// late or lost does not make the readings stale.
  public static let defaultReadingsStaleAfter = Duration.seconds(5)
  /// Twice the 5 s after which the system gave up a set that hung on a
  /// device, so that the system's own timeout is what is seen where it works.
  public static let defaultTransportDeadline = Duration.seconds(10)

  /// How long the waits of a write take when nothing is refused: for each
  /// pass the settle before the first read-back, the wait before the save
  /// and the settle before the second. The transfers and the reads of the
  /// status come on top.
  public func writeDuration(passes: Int) -> Duration {
    Self.writeDuration(passes: passes, saveDelay: saveDelay, settleTime: settleTime)
  }

  /// `writeDuration(passes:)` for times that are not in an environment.
  public static func writeDuration(
    passes: Int, saveDelay: Duration, settleTime: Duration
  ) -> Duration {
    (settleTime * 2 + saveDelay) * passes
  }

  /// Backups as files below `directories.backups`, real waiting, the system
  /// clock, the 4 s between set and save that was proven on a device, the
  /// default settle time, retry pause and transport deadline, and
  /// unconfirmed saves on record in `directories.pendingFile`.
  public static func live(
    directories: AppDirectories, readOnly: Bool = false,
    timing: WriteTimingOverrides = WriteTimingOverrides()
  ) -> AppEnvironment {
    let backupsDirectory = directories.backups
    let store = FileBackupStore(directory: backupsDirectory)
    var environment = AppEnvironment(
      directories: directories,
      backups: store,
      damagedBackups: { try store.damagedEntries() },
      backupURL: { backup in
        // The serial becomes a directory name, and a backup can be built
        // with any string for it.
        guard SerialNumber.isPrinted(backup.serial) else { return nil }
        return
          backupsDirectory
          .appendingPathComponent(backup.serial, isDirectory: true)
          .appendingPathComponent(backup.stamp, isDirectory: true)
      },
      sleep: { try await Task.sleep(for: $0) },
      now: Date.init,
      saveDelay: defaultSaveDelay,
      settleTime: timing.settleTime ?? defaultSettleTime,
      readRetryPause: timing.readRetryPause ?? defaultReadRetryPause,
      transportDeadline: defaultTransportDeadline,
      pendingSaves: FilePendingSaves(file: directories.pendingFile))
    environment.isReadOnly = readOnly
    return environment
  }

  /// A session on `transport` that backs up, waits and reads the time
  /// through this environment. `resuming` names the reports an earlier
  /// session set without a confirmed save. With a `serial`, the session
  /// puts every report on record in `pendingSaves` under it before the set,
  /// with the backup it took before, and sends no report it could not put
  /// on record. `backupBefore` can name another backup as the state before
  /// the write: asked at each set, and when it gives one, that one goes on
  /// record instead of the session's own. `changesLighting` is asked at
  /// each set as well: whether the write that set belongs to changes the
  /// lighting, which goes on record with the reports.
  public func makeSession(
    transport: any QuadroTransport, resuming: Set<WriteStage>,
    recordingUnsavedFor serial: String? = nil,
    backupBefore: (@Sendable () -> Backup?)? = nil,
    changesLighting: (@Sendable () -> Bool)? = nil
  ) -> QuadroSession {
    var record: (@Sendable (Set<WriteStage>, Backup) throws -> Void)?
    if let serial {
      record = { [pendingSaves] reports, backup in
        try pendingSaves.record(
          reports, before: BackupReference(backupBefore?() ?? backup),
          changesLighting: changesLighting?() ?? false, for: serial)
      }
    }
    return QuadroSession(
      transport: transport, backups: backups, saveDelay: saveDelay, settleTime: settleTime,
      readRetryPause: readRetryPause, callDeadline: transportDeadline, sleep: sleep, now: now,
      resuming: resuming, recordingUnsaved: record)
  }
}

/// The serial number as printed on a device: `NNNNN-NNNNN`.
enum SerialNumber {
  private static let halfLength = 5

  /// Whether `serial` is exactly five digits, a hyphen and five digits.
  static func isPrinted(_ serial: String) -> Bool {
    let characters = Array(serial.utf8)
    return characters.count == 2 * halfLength + 1
      && characters.indices.allSatisfy { index in
        index == halfLength
          ? characters[index] == UInt8(ascii: "-")
          : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(characters[index])
      }
  }
}
