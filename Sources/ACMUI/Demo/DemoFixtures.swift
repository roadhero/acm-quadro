import Foundation
import QuadroAppCore
import QuadroKit

/// What a simulated unit measures, apart from what follows from its settings.
public struct DemoReadings: Equatable, Sendable {
  /// What each sensor (0...3) measures, ×0.01 °C, before the offset the
  /// device adds; `nil` is a sensor that is not connected.
  public var temperatures: [Int?]
  /// The channels (0...3) with no fan connected.
  public var emptyChannels: Set<Int>

  public init(temperatures: [Int?], emptyChannels: Set<Int>) {
    self.temperatures = temperatures
    self.emptyChannels = emptyChannels
  }
}

/// The devices and contents the scenarios start from: a fictional QUADRO.
///
/// Every value is in raw device units.
public enum DemoFixtures {
  /// The unit of the frames.
  public static let workstation = DemoUnit(
    serial: "01234-56789", firmware: 1034, label: "Workstation loop")
  /// The second unit of the two-device frame. It holds the same settings
  /// under other fan names.
  public static let testBench = DemoUnit(
    serial: "01235-20418", firmware: 1034, label: "Test bench")
  /// The unit of the frames on a firmware the protocol facts were not
  /// confirmed on. Use it instead of `workstation`, not beside it.
  public static let unverifiedFirmware = DemoUnit(
    serial: workstation.serial, firmware: 1041, label: workstation.label)

  /// A unit with the lighting a QUADRO is delivered with: six zones over
  /// all 90 LEDs, and a colour of zone 5 that cannot be drawn.
  public static let factoryLit = DemoUnit(
    serial: "01236-00090", firmware: 1034, label: "Factory lighting")
  /// A unit whose zone 3 has an effect this app does not know (code 6).
  public static let unknownEffect = DemoUnit(
    serial: "01236-00006", firmware: 1034, label: "Unknown effect")
  /// A unit whose zone 3 has an effect that a computer feeds: Sound bars.
  public static let computerFed = DemoUnit(
    serial: "01236-00021", firmware: 1034, label: "Needs a computer")
  /// A unit whose zone 2 has a speed of 150, outside 1 to 100.
  public static let outsideRange = DemoUnit(
    serial: "01236-00150", firmware: 1034, label: "Outside its range")

  /// A unit whose zone 2 follows a source this app has no name for, with
  /// its first curve switched on.
  public static let unknownSource = DemoUnit(
    serial: "01236-00121", firmware: 1034, label: "Unknown source")
  /// The source of `unknownSource`'s zone 2, as stored.
  public static let unknownSourceRaw: UInt16 = 21

  /// A unit whose strip is switched off.
  public static let stripOff = DemoUnit(
    serial: "01236-00100", firmware: 1034, label: "Shelf")
  /// A unit with no zone in use.
  public static let noZones = DemoUnit(
    serial: "01236-00200", firmware: 1034, label: "Spare")

  /// The effect code of `unknownEffect`'s zone 3.
  public static let unknownEffectCode = 6
  /// How many LEDs the strip of a unit of the frames has; the unit with
  /// the factory lighting has all 90.
  public static let ledsOnTheStrip = DemoLighting.ledsOnTheStrip

  /// 2026-11-23 14:02:12 UTC: when a rig starts, and so when its units are
  /// read. One second after the newest backup of `backups()`, the 14:02:11
  /// of the frames: a backup is named by its second, and a write at that
  /// second would find the name taken.
  public static let clock = Date(timeIntervalSince1970: 1_795_442_532)
  /// 2026-11-23 14:32:07 UTC: when a scenario is arranged, and so the stamp
  /// of the backup its first write takes, as in the frames.
  public static let writeClock = Date(timeIntervalSince1970: 1_795_444_327)
  /// How far a rig's clock moves with every backup that is stored, so that
  /// no two backups are of the same second, which is what names them.
  public static let backupDuration: TimeInterval = 1
  /// How far a rig's clock moves at the end of each save delay. With
  /// `backupDuration` a pass takes six seconds: the frames stamp the two
  /// backups of one write 14:32:07 and 14:32:13.
  public static let saveDelayDuration: TimeInterval = 5

  /// 32.7 °C, 34.8 °C and 23.4 °C, sensor 4 not connected, and no fan on
  /// channel 4.
  public static let readings = DemoReadings(
    temperatures: [3270, 3480, 2340, nil], emptyChannels: [3])

  /// The config and names of `workstation`.
  public static func content() throws -> (config: ConfigBlob, names: NameTable) {
    try content(of: workstation)
  }

  /// The config and names a unit starts with: those of the frames, with the
  /// fan names of the test bench for the unit with its serial.
  public static func content(of unit: DemoUnit) throws -> (config: ConfigBlob, names: NameTable) {
    switch unit.serial {
    case testBench.serial: try testBenchContent.get()
    case factoryLit.serial: try factoryLitContent.get()
    case unknownEffect.serial: try unknownEffectContent.get()
    case computerFed.serial: try computerFedContent.get()
    case outsideRange.serial: try outsideRangeContent.get()
    case unknownSource.serial: try unknownSourceContent.get()
    case stripOff.serial: try stripOffContent.get()
    case noZones.serial: try noZonesContent.get()
    default: try workstationContent.get()
    }
  }

  /// The fixture's four backups, newest first.
  public static func backups() throws -> [Backup] {
    try builtBackups.get()
  }

  /// The three fan presets: Fan 1's settings with a curve over 20 to 60 °C
  /// that is flatter or steeper.
  public static func presets() -> [(name: String, channel: FanChannel)] {
    let intake = Content().config.fans[0]
    return [("Silent", 20.0), ("Balanced", 50.0), ("Performance", 85.0)].map { name, shape in
      var channel = intake
      channel.controller.curve = curve(
        from: 20, to: 60, outputs: 20, 100, exponent: pow(2.5, (50 - shape) / 50))
      return (name: name, channel: channel)
    }
  }

  /// The draft most frames show: Fan 1 renamed "Front intake", two of its
  /// curve points raised by 6 % and its maximum power at 90 %. Three changes
  /// as the person counts them, so a write takes a settings pass and a names
  /// pass. `draft` is that of a unit holding the fixture.
  @MainActor public static func applyFrameEdits(to draft: Draft) throws(EditRejection) {
    let outputs = Content().config.fans[0].controller.curve.outputs
    try draft.set(.text("Front intake"), for: .fan(0, .name))
    for point in [5, 6] {
      try draft.set(.number(outputs[point] + 600), for: .fan(0, .curveOutput(point: point)))
    }
    try draft.set(.number(9000), for: .fan(0, .maxPower))
  }

  // MARK: - Private

  // Built once for the process. The fixtures never change, and encoding
  // one checksums a whole report for every name it sets and every
  // validation. A rig is made on the main actor, where the models of every
  // other rig wait their turn: encoding them anew for each rig was most of
  // what staging cost.
  private static let workstationContent = Result { try Content().reports() }
  private static let testBenchContent = Result {
    var content = Content()
    content.fanNames = ["Bottom", "Top", "Rear", ""]
    return try content.reports()
  }
  private static let factoryLitContent = Result {
    var content = Content()
    content.hasFactoryLighting = true
    return try content.reports()
  }
  private static let unknownEffectContent = Result {
    try Content().reports { $0.records[2].effectCode = unknownEffectCode }
  }
  private static let computerFedContent = Result {
    try Content().reports { $0.records[2].effectCode = EffectKind.computerFed(.soundBars).code }
  }
  private static let outsideRangeContent = Result {
    try Content().reports { $0.records[1].parameters[0] = 150 }
  }
  private static let unknownSourceContent = Result {
    try Content().reports {
      $0.records[1].source = LightSource(raw: unknownSourceRaw)
      $0.records[1].flags |= 0x4000
    }
  }
  private static let stripOffContent = Result {
    try Content().reports { $0.strip.isOff = true }
  }
  private static let noZonesContent = Result {
    try Content().reports { lighting in
      for zone in lighting.records.indices {
        lighting.records[zone] = lighting.records[zone].notUsed()
      }
    }
  }
  private static let builtBackups = Result {
    try [
      backup(at: clock - 1, origin: .automatic) { content in
        content.config.fans[0].setup.fallbackPower = 3000
        content.config.fans[0].controller.curve.outputs[12] -= 400
      },
      backup(at: Date(timeIntervalSince1970: 1_795_254_115), origin: .automatic) { content in
        content.config.fans[1].setup.minPower = 2000
        content.fanNames[0] = "Front"
      },
      backup(
        at: Date(timeIntervalSince1970: 1_794_507_644), origin: .importedBackup,
        serial: testBench.serial, firmware: 1031
      ) { content in
        content.config.fans[0].controller.mode = .powerPreset
        content.config.fans[0].controller.presetPower = 7000
        content.fanNames[0] = "Bottom"
        content.fanNames[1] = "Top"
        content.sensorNames[0] = "Loop"
      },
      backup(
        at: Date(timeIntervalSince1970: 1_788_380_103), origin: .windowsExport, firmware: 1031
      ) { content in
        content.config.fans[0].controller.curve = curve(
          from: 20, to: 60, outputs: 0, 100, exponent: 1.2)
        content.config.fans[0].setup.holdMinPower = false
      },
    ]
  }

  /// The fixture before it is encoded.
  private struct Content {
    var config = DemoFixtures.config
    var fanNames = ["Intake", "Exhaust", "Radiator", ""]
    var sensorNames = ["Water in", "Water out", "Ambient", ""]
    /// The lighting and the zone names of the bundled settings in place
    /// of the demo's four zones.
    var hasFactoryLighting = false

    /// The two reports, patched onto the demo baseline. Followers are given
    /// their leader's mirrored settings (`QuadroConfig.syncFollowers`).
    func reports(
      relight: ((inout Lighting) -> Void)? = nil
    ) throws -> (config: ConfigBlob, names: NameTable) {
      var (blob, names) = try hasFactoryLighting ? DemoDevice.baseline() : DemoDevice.content()
      var synced = config
      synced.syncFollowers()
      if let relight, var lighting = blob.decode().lighting {
        relight(&lighting)
        synced.lighting = lighting
      }
      try blob.apply(synced)
      for (fan, name) in fanNames.enumerated() {
        try names.setName(name, slot: NameTable.fanSlot(fan))
      }
      for (sensor, name) in sensorNames.enumerated() {
        try names.setName(name, slot: NameTable.sensorSlot(sensor))
      }
      return (blob, names)
    }
  }

  /// The fixture's four fans and sensor offsets (Sensor 2: 0.35 °C).
  private static let config = QuadroConfig(
    sensorOffsets: [0, 35, 0, 0],
    fans: [
      channel(),
      channel(
        sensor: 1, curve: curve(from: 25, to: 55, outputs: 25, 100, exponent: 1),
        minPower: 2500, fallbackPower: 5000),
      // A follower holds its leader's minimum, so the encoded fixture has
      // Fan 2's 25 %.
      channel(mode: .follow(fan: 1), minPower: 3000, fallbackPower: 5000),
      channel(mode: .powerPreset, minPower: 0, fallbackPower: 4000, chartMaxRPM: 2000),
    ])

  /// A fan of the fixture, with what differs passed in.
  private static func channel(
    mode: FanMode = .curve, sensor: Int = 0,
    curve: Curve = curve(from: 20, to: 60.5, outputs: 20, 100, exponent: 1.4),
    minPower: Int = 2000, fallbackPower: Int = 3500, chartMaxRPM: Int = 2500
  ) -> FanChannel {
    var controller = Controller(
      mode: mode, presetPower: 4000, source: .sensor(sensor), targetTemperature: 3500, p: 0,
      i: 0, d: 0, resetTime: 0, hysteresis: 0, startupTemperature: 2000, curve: curve)
    controller.apply(.normal)
    return FanChannel(
      setup: FanSetup(
        holdMinPower: true, startBoost: true, minPower: minPower, maxPower: 10000,
        fallbackPower: fallbackPower, chartMaxRPM: chartMaxRPM),
      controller: controller)
  }

  /// 16 points with evenly spaced temperatures in tenths of a degree and
  /// whole-percent outputs that rise from `low` to `high` along `u ^
  /// exponent`.
  private static func curve(
    from coldest: Double, to warmest: Double, outputs low: Double, _ high: Double,
    exponent: Double
  ) -> Curve {
    let steps = (0..<16).map { Double($0) / 15 }
    return Curve(
      temperatures: steps.map { Int(((coldest + (warmest - coldest) * $0) * 10).rounded()) * 10 },
      outputs: steps.map { Int((low + (high - low) * pow($0, exponent)).rounded()) * 100 })
  }

  private static func backup(
    at date: Date, origin: BackupOrigin, serial: String = workstation.serial,
    firmware: Int = workstation.firmware, differing change: (inout Content) -> Void
  ) throws -> Backup {
    var content = Content()
    change(&content)
    let reports = try content.reports()
    return Backup(
      serial: serial, date: date, firmware: firmware, config: reports.config,
      names: reports.names, origin: origin)
  }
}
