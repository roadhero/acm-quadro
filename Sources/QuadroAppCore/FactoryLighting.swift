import Foundation
import QuadroKit

/// The lighting a QUADRO is delivered with, as a preset the app brings:
/// six zones of 15 LEDs and two that are not used, under the device's own
/// names for them.
public enum FactoryLighting {
  public static let name = "Factory lighting"

  /// The same in every run, so that a list can tell the preset apart.
  public static let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x0F, 0xAC))

  private static let resource = "factory-lighting.bin"

  public static let zoneNames = (1...LightPreset.zoneCount).map { "LED Controller \($0)" }

  /// The preset, read from the bundled bytes.
  public static func preset() throws(DemoError) -> LightPreset {
    let bytes = try DemoDevice.bytes(of: resource)
    guard bytes.count == Lighting.byteCount else { throw .missingResource(resource) }
    return LightPreset(
      id: id, name: name, savedAt: Date(timeIntervalSince1970: 0), bytes: bytes,
      zoneNames: zoneNames)
  }

  /// What a library lists first: the preset, or nothing where its bytes
  /// are not to be had.
  public static let presets: [LightPreset] = {
    do {
      return [try preset()]
    } catch {
      return []
    }
  }()
}
