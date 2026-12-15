import Foundation
import QuadroKit

/// The lighting of the demo device: four zones on a strip of 60 LEDs, laid
/// over the lighting of the bundled settings. It is made up, and no device
/// was read for it.
public enum DemoLighting {
  /// How many LEDs the demo's strip has.
  public static let ledsOnTheStrip = 60

  /// The names of the eight zones; a zone that is not used has none.
  public static let zoneNames = ["Reservoir", "Fans", "Accent", "Back", "", "", "", ""]

  /// 70 % as the strip stores it.
  static let brightness = 178

  static let blue = HSV(hue: 1023, saturation: 255, value: 255)
  static let green = HSV(hue: 509, saturation: 255, value: 255)
  static let red = HSV(hue: 0, saturation: 255, value: 255)
  static let cyan = HSV(hue: 839, saturation: 255, value: 255)
  static let warmWhite = HSV(hue: 128, saturation: 64, value: 255)

  /// `stored` with the demo's zones in place of its first six:
  ///
  /// 1. "Reservoir": a colour switch on sensor 1, LEDs 1 to 15: blue below
  ///    30 °C, green from 30 °C, red from 38 °C.
  /// 2. "Fans": breathing in cyan at speed 60, LEDs 16 to 40.
  /// 3. "Accent": one colour, a warm white, LEDs 46 to 60.
  /// 4. "Back": a rotating rainbow, LEDs 31 to 60. Zones 2 and 3 are over
  ///    it but for LEDs 41 to 45.
  ///
  /// Zones 5 and 6 are not used. Zones 7 and 8 stay as `stored` has them,
  /// and so does every byte of a record that no field shows. The strip is
  /// on at 70 %. A lighting that has not eight records, and an effect of
  /// the four that has no settings to start from, throw
  /// `DemoError.invalidLighting`: the demo never shows another lighting in
  /// place of its own without saying so.
  public static func lighting(over stored: Lighting) throws(DemoError) -> Lighting {
    guard stored.records.count == Lighting.recordCount else {
      throw .invalidLighting("\(stored.records.count) zones, not \(Lighting.recordCount)")
    }
    func spec(_ kind: EffectKind) throws(DemoError) -> EffectSpec {
      guard let spec = EffectCatalogue.spec(kind) else {
        throw .invalidLighting("no settings for effect \(kind.code)")
      }
      return spec
    }
    let colourSwitch = try spec(.colourSwitch)
    let breathing = try spec(.breathing)
    let singleColour = try spec(.singleColour)
    let rainbow = try spec(.rotatingRainbow)
    var lighting = stored
    lighting.strip.isOff = false
    lighting.strip.brightness = brightness

    func zone(_ index: Int, _ spec: EffectSpec, leds: ClosedRange<Int>) -> LEDRecord {
      var record = spec.initialRecord(keeping: stored.records[index])
      record.firstLED = leds.lowerBound - 1
      record.ledCount = leds.count
      return record
    }

    var reservoir = zone(0, colourSwitch, leds: 1...15)
    reservoir.source = .sensor(0)
    // Three steps: the count is stored less one. Then where the second
    // and the third begin, in whole degrees.
    reservoir.parameters[0] = 2
    reservoir.parameters[2] = 30
    reservoir.parameters[3] = 38
    reservoir.colours[0] = blue
    reservoir.colours[1] = green
    reservoir.colours[2] = red

    var fans = zone(1, breathing, leds: 16...40)
    fans.parameters[0] = 60
    fans.colours[0] = cyan

    var accent = zone(2, singleColour, leds: 46...60)
    accent.colours[0] = warmWhite

    lighting.records[0] = reservoir
    lighting.records[1] = fans
    lighting.records[2] = accent
    lighting.records[3] = zone(3, rainbow, leds: 31...60)
    for index in 4...5 {
      lighting.records[index] = stored.records[index].notUsed()
    }
    return lighting
  }
}
