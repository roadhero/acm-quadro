import Foundation
import QuadroKit

public enum DemoError: Error, Equatable {
  /// A bundled file is not in the bundle; the payload is its name.
  case missingResource(String)
  /// A bundled file is not a valid report; the payload is its name.
  case invalidReport(String, ReportError)
  /// Not two numbers of at most 65535, five digits each, joined by a hyphen.
  case invalidSerial(String)
  /// Outside 0...65535, the firmware field of the status report.
  case invalidFirmware(Int)
  /// The demo's lighting or one of its zone names does not fit the
  /// bundled files; the payload says what.
  case invalidLighting(String)
}

/// A simulated QUADRO for running the app without hardware.
public enum DemoDevice {
  public static let serial = "00000-00001"

  private static let configResource = "demo-config.bin"
  private static let namesResource = "demo-names.bin"

  /// The bundled config and names, validated.
  public static func baseline() throws(DemoError) -> (config: ConfigBlob, names: NameTable) {
    let configBytes = try bytes(of: configResource)
    let namesBytes = try bytes(of: namesResource)
    let config: ConfigBlob
    let names: NameTable
    do {
      config = try ConfigBlob(validating: configBytes)
    } catch {
      throw .invalidReport(configResource, error)
    }
    do {
      names = try NameTable(validating: namesBytes)
    } catch {
      throw .invalidReport(namesResource, error)
    }
    return (config, names)
  }

  /// What the demo device has: the bundled config and names with the
  /// demo's lighting and its zone names laid over them. The bundled files
  /// themselves are `baseline()`.
  public static func content() throws(DemoError) -> (config: ConfigBlob, names: NameTable) {
    var (config, names) = try baseline()
    var decoded = config.decode()
    guard let stored = decoded.lighting else {
      throw .invalidLighting("the bundled settings have no lighting")
    }
    decoded.lighting = try DemoLighting.lighting(over: stored)
    do {
      try config.apply(decoded)
    } catch {
      throw .invalidLighting(String(describing: error))
    }
    for (zone, name) in DemoLighting.zoneNames.enumerated() {
      do {
        try names.setName(name, slot: NameTable.zoneSlot(zone))
      } catch {
        throw .invalidLighting("zone name \(zone + 1): \(error)")
      }
    }
    return (config, names)
  }

  /// A simulator holding the bundled config and names, or with
  /// `withDemoLighting` those of `content()`. Everything
  /// `SimulatedQuadro.init` would trap on is checked here first and thrown
  /// instead.
  public static func make(
    serial: String = DemoDevice.serial,
    firmware: Int = DeviceSnapshot.verifiedFirmware,
    withDemoLighting: Bool = false
  ) throws(DemoError) -> SimulatedQuadro {
    let baseline = try withDemoLighting ? content() : baseline()
    // The status report holds each half of the serial, and the firmware, in 16 bits.
    guard SerialNumber.isPrinted(serial),
      serial.split(separator: "-").allSatisfy({ UInt16($0) != nil })
    else {
      throw .invalidSerial(serial)
    }
    guard UInt16(exactly: firmware) != nil else {
      throw .invalidFirmware(firmware)
    }
    return SimulatedQuadro(
      config: baseline.config.bytes, names: baseline.names.bytes, serial: serial,
      firmware: firmware)
  }

  /// A provider with one demo device attached: the one the app shows,
  /// with the demo's lighting.
  public static func provider() throws(DemoError) -> SimulatedDeviceProvider {
    SimulatedDeviceProvider([
      AttachedDevice(id: serial, transport: try make(withDemoLighting: true))
    ])
  }

  /// The directory SwiftPM builds for this target's resources.
  static let resourceBundleName = "QuadroKit_QuadroAppCore.bundle"

  /// The bytes of a bundled file. An app bundle carries the resource bundle
  /// in its own resources, and it is looked for there first: the generated
  /// `Bundle.module` stops the process when it cannot find the bundle, which
  /// is the case as soon as the app is away from its build directory. So
  /// inside an app that accessor is never asked, and a file the app does not
  /// carry is reported as missing.
  static func bytes(
    of resource: String, mainResources: URL? = Bundle.main.resourceURL
  ) throws(DemoError) -> [UInt8] {
    let beside = mainResources.flatMap {
      Bundle(url: $0.appendingPathComponent(resourceBundleName, isDirectory: true))
    }
    if let data = beside.flatMap({ data(of: resource, in: $0) }) {
      return [UInt8](data)
    }
    if let mainResources, isInsideApp(mainResources) {
      throw .missingResource(resource)
    }
    guard let data = data(of: resource, in: .module) else {
      throw .missingResource(resource)
    }
    return [UInt8](data)
  }

  /// Whether `resources` is the `Contents/Resources` of an app bundle.
  static func isInsideApp(_ resources: URL) -> Bool {
    let contents = resources.deletingLastPathComponent()
    return resources.lastPathComponent == "Resources" && contents.lastPathComponent == "Contents"
      && contents.deletingLastPathComponent().pathExtension == "app"
  }

  private static func data(of resource: String, in bundle: Bundle) -> Data? {
    bundle.url(forResource: resource, withExtension: nil, subdirectory: "Resources")
      .flatMap { try? Data(contentsOf: $0) }
  }
}
