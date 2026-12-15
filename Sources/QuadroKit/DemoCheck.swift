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

  // MARK: - The lighting, the names and a refused write

  /// The steps of `runLightingAndNames` in order.
  public static let lightingAndNamesSteps = [
    "read", "light", "lit", "stored", "unlit", "name", "named", "unnamed", "refused",
  ]

  /// What `run` leaves out, on `device`, through the same session: a write
  /// that changes the lighting (the strip's brightness and one colour of
  /// zone 1), which has to store those bytes and no other and to be taken
  /// back by a restore; a write of the names with one name changed; and a
  /// write decided against settings the device does not hold, which has to
  /// be refused with nothing sent. Returns the first step that failed, or
  /// `nil`; the device is then as it was.
  public static func runLightingAndNames(
    on device: SimulatedQuadro, log: @Sendable (String) async -> Void
  ) async -> Failure? {
    let lastStep = Mutex<WriteProgress?>(nil)
    let session = QuadroSession(
      transport: device, backups: MemoryBackupStore(), sleep: { _ in })
    let progress: WriteProgressHandler = { step in lastStep.withLock { $0 = step } }
    func stopped(_ step: String, _ error: any Error) -> Failure {
      let at = lastStep.withLock { $0 }.map { " (\($0.report), \($0.step))" } ?? ""
      return Failure(step: step + at, reason: "\(error)")
    }
    func hex(_ offsets: [Int]) -> String {
      offsets.map { "0x" + String($0, radix: 16) }.joined(separator: " ")
    }

    let original: DeviceSnapshot
    do {
      original = try await session.read()
    } catch {
      return stopped("read", error)
    }
    await log("read: serial \(original.status.serial), firmware \(original.status.firmware)")

    // light: the strip's brightness and the hue of zone 1's first colour.
    var config = original.config.decode()
    guard var lighting = config.lighting, let first = lighting.records.first,
      let colour = first.colours.first
    else {
      return Failure(step: "light", reason: "the settings have no lighting")
    }
    let brightness = lighting.strip.brightness
    let newBrightness = brightness == 128 ? 64 : 128
    let hue = colour.hue
    let newHue = (0..<HSV.hueTurn - 300).contains(hue) ? hue + 300 : 100
    lighting.strip.brightness = newBrightness
    lighting.records[0].colours[0].hue = newHue
    config.lighting = lighting
    // Where those two lie in the report: the strip's brightness, and the
    // two bytes of the hue at the head of the first record's colours.
    let hueOffset = LightLayout.record(0) + LightLayout.Record.colours + LightLayout.Colour.hue
    let meant: Set<Int> = [LightLayout.stripBrightness, hueOffset, hueOffset + 1]
    let lit: DeviceSnapshot
    do {
      lit = try await session.write(config, progress: progress)
    } catch {
      return stopped("light", error)
    }
    await log(
      "light: strip brightness \(brightness) to \(newBrightness), zone 1 colour 1 hue \(hue) "
        + "to \(newHue), written")

    do {
      let held = try ConfigBlob(validating: try await heldConfig(of: device))
      let stray = strayBytes(from: original.config, to: held, meant: meant)
      guard stray.isEmpty else {
        return Failure(step: "lit", reason: "other bytes changed with the lighting: \(hex(stray))")
      }
      let stored = held.decodeLighting()
      guard held == lit.config, stored.strip.brightness == newBrightness,
        stored.records[0].colours[0].hue == newHue
      else {
        return Failure(step: "lit", reason: "the device does not hold the lighting that was sent")
      }
      let changed = held.bytes.indices.filter {
        $0 < ConfigBlob.size - 2 && held.bytes[$0] != original.config.bytes[$0]
      }
      await log("lit: the device holds it; the bytes that changed are \(hex(changed))")
      await device.powerCycle()
      do {
        guard try await heldConfig(of: device) == held.bytes else {
          return Failure(step: "stored", reason: "the lighting did not outlast a power cycle")
        }
      } catch {
        return Failure(step: "stored", reason: "\(error)")
      }
      await log("stored: the lighting outlasts a power cycle")
    } catch {
      return Failure(step: "lit", reason: "\(error)")
    }

    guard let backup = await session.lastBackup else {
      return Failure(step: "unlit", reason: "the write left no backup")
    }
    lastStep.withLock { $0 = nil }
    do {
      _ = try await session.restore(backup, progress: progress)
      await device.powerCycle()
      guard try await heldConfig(of: device) == original.config.bytes else {
        return Failure(step: "unlit", reason: "the restore did not bring the lighting back")
      }
    } catch {
      return stopped("unlit", error)
    }
    await log("unlit: the restore brought the lighting back")

    // name: the name table with fan 1's name changed.
    var names = original.names
    let slot = NameTable.fanSlot(0)
    let name = names.name(slot: slot)
    let newName = name == "Check" ? "Checked" : "Check"
    do {
      try names.setName(newName, slot: slot)
    } catch {
      return Failure(step: "name", reason: "\(error)")
    }
    lastStep.withLock { $0 = nil }
    do {
      _ = try await session.writeNames(names, progress: progress)
    } catch {
      return stopped("name", error)
    }
    await log("name: fan 1's name \"\(name)\" to \"\(newName)\", written")
    do {
      await device.powerCycle()
      guard try await heldNames(of: device) == names.bytes,
        try await heldConfig(of: device) == original.config.bytes
      else {
        return Failure(step: "named", reason: "the device does not hold the names that were sent")
      }
    } catch {
      return Failure(step: "named", reason: "\(error)")
    }
    await log("named: the device holds the name, stored, and the settings as before")
    lastStep.withLock { $0 = nil }
    do {
      _ = try await session.writeNames(original.names, progress: progress)
      guard try await heldNames(of: device) == original.names.bytes else {
        return Failure(step: "unnamed", reason: "the device does not hold its names again")
      }
    } catch {
      return stopped("unnamed", error)
    }
    await log("unnamed: the names are as at the start")

    // refused: a write decided against a device that held the edit, which
    // this one does not.
    var elsewhere = original.config
    do {
      try elsewhere.apply(config)
    } catch {
      return Failure(step: "refused", reason: "\(error)")
    }
    do {
      _ = try await session.write(
        original.config.decode(),
        expecting: ReviewedState(config: elsewhere, names: original.names))
      return Failure(
        step: "refused", reason: "a write decided against other settings was not refused")
    } catch SessionError.deviceChanged {
      // As it has to be.
    } catch {
      return Failure(step: "refused", reason: "refused for another reason: \(error)")
    }
    do {
      guard try await heldConfig(of: device) == original.config.bytes else {
        return Failure(step: "refused", reason: "the refused write changed the device")
      }
    } catch {
      return Failure(step: "refused", reason: "\(error)")
    }
    await log("refused: a write decided against other settings sent nothing")
    return nil
  }

  /// The offsets at which `after` differs from `before`, the checksum and
  /// the bytes in `meant` left out.
  static func strayBytes(from before: ConfigBlob, to after: ConfigBlob, meant: Set<Int>) -> [Int] {
    after.bytes.indices.filter {
      $0 < ConfigBlob.size - 2 && after.bytes[$0] != before.bytes[$0] && !meant.contains($0)
    }
  }

  private static func heldNames(of device: SimulatedQuadro) async throws -> [UInt8] {
    try await device.getFeatureReport(id: Report.names, length: NameTable.size)
  }

  private static func heldConfig(of device: SimulatedQuadro) async throws -> [UInt8] {
    try await device.getFeatureReport(id: Report.config, length: ConfigBlob.size)
  }
}
