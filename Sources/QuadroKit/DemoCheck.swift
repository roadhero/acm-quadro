import Foundation
import Synchronization

/// One write and one restore on a simulated device, through the session
/// the app writes with: what `--check-demo` runs, so that the build a
/// person launches has been through a write. It opens no window, touches
/// no file and waits for nothing: backups are kept in memory and the waits
/// of the session are counted, not slept.
///
/// It takes a `SimulatedQuadro` and nothing else, so it cannot be pointed
/// at a device.
public enum DemoCheck {
  /// The step that failed, and why.
  public struct Failure: Error, Equatable, Sendable {
    public var step: String
    public var reason: String
  }

  /// The steps in order. Each is reported to `log` as it passes.
  public static let steps = [
    "read", "edit", "write", "written", "stored", "restore", "restored",
  ]

  /// Runs the check on `device` and returns the first step that failed, or
  /// `nil`. A caller that wants a step to fail arms a fault on the device
  /// first, or from `log`, which the check waits for after each step.
  public static func run(
    on device: SimulatedQuadro, saveDelay: Duration = .seconds(4),
    log: @Sendable (String) async -> Void
  ) async -> Failure? {
    let slept = Mutex<[Duration]>([])
    let lastStep = Mutex<WriteProgress?>(nil)
    let session = QuadroSession(
      transport: device, backups: MemoryBackupStore(), saveDelay: saveDelay,
      sleep: { duration in slept.withLock { $0.append(duration) } })
    let progress: WriteProgressHandler = { step in lastStep.withLock { $0 = step } }
    /// The step a session call stopped at, for a failure inside it.
    func stopped(_ step: String, _ error: any Error) -> Failure {
      let at = lastStep.withLock { $0 }.map { " (\($0.report), \($0.step))" } ?? ""
      return Failure(step: step + at, reason: "\(error)")
    }

    // read
    let original: DeviceSnapshot
    do {
      original = try await session.read()
    } catch {
      return stopped("read", error)
    }
    await log("read: serial \(original.status.serial), firmware \(original.status.firmware)")

    // edit: fan 1's minimum power, one percent away from what it is.
    var config = original.config.decode()
    let minimum = config.fans[0].setup.minPower
    config.fans[0].setup.minPower = minimum >= 100 ? minimum - 100 : minimum + 100
    config.syncFollowers()
    var expected = original.config
    do {
      try expected.apply(config)
    } catch {
      return Failure(step: "edit", reason: "\(error)")
    }
    await log("edit: fan 1 minimum power \(minimum) to \(config.fans[0].setup.minPower)")

    // write: backup, set, read back, wait, save, read back.
    let written: DeviceSnapshot
    do {
      written = try await session.write(config, progress: progress)
    } catch {
      return stopped("write", error)
    }
    let waited = slept.withLock { $0 }
    guard waited.contains(.seconds(4)) else {
      return Failure(step: "write", reason: "the session did not wait before the save")
    }
    await log("write: backed up, set, read back, waited, saved, read back")

    // written: the device holds what was sent, and has it stored.
    do {
      guard written.config == expected, try await heldConfig(of: device) == expected.bytes else {
        return Failure(step: "written", reason: "the device does not hold what was sent")
      }
      await log("written: the device holds the edit")
      await device.powerCycle()
      guard try await heldConfig(of: device) == expected.bytes else {
        return Failure(step: "stored", reason: "the edit did not outlast a power cycle")
      }
      await log("stored: the edit outlasts a power cycle")
    } catch {
      return Failure(step: "written", reason: "\(error)")
    }

    // restore: the backup the write took, both reports.
    guard let backup = await session.lastBackup else {
      return Failure(step: "restore", reason: "the write left no backup")
    }
    lastStep.withLock { $0 = nil }
    do {
      _ = try await session.restore(backup, progress: progress)
    } catch {
      return stopped("restore", error)
    }
    await log("restore: backup \(backup.stamp) set, saved and read back")

    do {
      await device.powerCycle()
      let names = try await device.getFeatureReport(id: Report.names, length: NameTable.size)
      guard try await heldConfig(of: device) == original.config.bytes, names == original.names.bytes
      else {
        return Failure(step: "restored", reason: "the device does not hold the backup")
      }
    } catch {
      return Failure(step: "restored", reason: "\(error)")
    }
    await log("restored: the device holds what it held at the start")
    return nil
  }

  /// The check with one fault armed: the device takes the set and changes
  /// nothing. Passes (`nil`) only when the read-back before the save finds
  /// that, so a build that passes has shown its verification to work, not
  /// only its happy path.
  public static func runCatchingAnIgnoredSet(
    on device: SimulatedQuadro, log: @Sendable (String) async -> Void
  ) async -> Failure? {
    await device.inject(.ignoreWrites)
    let failure = await run(on: device, log: log)
    guard failure?.step == "write (config, verifyingWrite)" else {
      return Failure(
        step: "caught",
        reason: failure.map { "an ignored set ended at \($0.step): \($0.reason)" }
          ?? "a set the device ignored was not found")
    }
    await log("caught: a set the device ignored was found by the read-back")
    return nil
  }

  private static func heldConfig(of device: SimulatedQuadro) async throws -> [UInt8] {
    try await device.getFeatureReport(id: Report.config, length: ConfigBlob.size)
  }
}
