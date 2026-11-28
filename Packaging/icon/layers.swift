// Puts together the layered form of the ACM app icon: an Icon Composer
// document, ACM.icon, which actool compiles into the bundle's Assets.car and
// the system then shows in its default, dark, clear and tinted appearances.
//
//   swiftc -parse-as-library Packaging/icon/geometry.swift Packaging/icon/layers.swift -o layers
//   layers <icon.json> <document directory>
//
// Scripts/icon.sh runs this. Of the document only icon.json is committed
// (Packaging/icon/icon.json); the two pictures it names are drawn here from
// the shapes of geometry.swift, the same the standard icon is drawn from:
//
//   Assets/ring.png    the dial ring, open where the needle crosses it
//   Assets/needle.png  the needle and its hub
//
// Both are opaque white on nothing, 1024 pixels, and fill the canvas: the
// ground's unit square is the whole picture, not the 824 of 1024 the
// standard icon insets it to, because the system draws the ground itself
// from icon.json's fill and lays the pictures on all of it. There is no
// shadow in them; depth is the system's to add. The colours are icon.json's:
// white where it names none, the dark appearance's by its specializations.
//
// icon.json is written by hand, so before anything is drawn it is held
// against geometry.swift: the default ground has to be the standard icon's
// gradient, the same two colours along the same line.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LayersError: Error, CustomStringConvertible {
  case usage
  case document(String)
  case cannotWrite(String)

  var description: String {
    switch self {
    case .usage: "usage: layers <icon.json> <document directory>"
    case .document(let what): "layers: icon.json: \(what)"
    case .cannotWrite(let file): "layers: cannot write \(file)"
    }
  }
}

let layerPixels = 1024

/// A picture of the canvas with `draw` on it, in ground units with y down.
func layer(_ draw: (CGContext) -> Void) -> CGImage {
  let context = CGContext(
    data: nil, width: layerPixels, height: layerPixels, bitsPerComponent: 8,
    bytesPerRow: layerPixels * 4, space: sRGB,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.translateBy(x: 0, y: CGFloat(layerPixels))
  context.scaleBy(x: CGFloat(layerPixels), y: -CGFloat(layerPixels))
  draw(context)
  return context.makeImage()!
}

func write(_ image: CGImage, to file: URL) throws {
  guard
    let destination = CGImageDestinationCreateWithURL(
      file as CFURL, UTType.png.identifier as CFString, 1, nil)
  else { throw LayersError.cannotWrite(file.path) }
  CGImageDestinationAddImage(destination, image, nil)
  guard CGImageDestinationFinalize(destination) else { throw LayersError.cannotWrite(file.path) }
}

/// "srgb:0.12941,0.67843,0.67843,1.00000" for 0x21ADAD: a colour as
/// icon.json writes it.
func documentColour(_ hex: UInt32) -> String {
  let parts = channels(hex).map { String(format: "%.5f", Double($0)) }
  return "srgb:\(parts.joined(separator: ",")),1.00000"
}

/// Fails unless the document's default ground is the standard icon's.
func requireStandardGround(in document: Data) throws {
  // The fill is given once for each appearance; the one that names no
  // appearance is the default. A plain "fill" beside the list would make
  // the tools drop the list, and with it the dark ground.
  guard let root = try JSONSerialization.jsonObject(with: document) as? [String: Any],
    root["fill"] == nil,
    let fills = root["fill-specializations"] as? [[String: Any]],
    let fill = fills.first(where: { $0["appearance"] == nil })?["value"] as? [String: Any]
  else {
    throw LayersError.document(
      "has no default among its fill-specializations, or a plain fill beside them")
  }
  let expected = [documentColour(groundTop), documentColour(groundBottom)]
  guard fill["linear-gradient"] as? [String] == expected else {
    throw LayersError.document(
      "the fill's gradient is not \(expected.joined(separator: " to ")), the ground of"
        + " geometry.swift")
  }
  let orientation = fill["orientation"] as? [String: [String: Double]]
  let points = [("start", groundGradientLine.from), ("stop", groundGradientLine.to)]
  for (name, point) in points {
    guard let x = orientation?[name]?["x"], let y = orientation?[name]?["y"],
      abs(x - Double(point.x)) < 0.00001, abs(y - Double(point.y)) < 0.00001
    else {
      throw LayersError.document(
        String(
          format: "the fill's orientation has no %@ at %.5f, %.5f, where the gradient of"
            + " geometry.swift has it", name, Double(point.x), Double(point.y)))
    }
  }
}

@main enum Layers {
  static func main() {
    do {
      guard CommandLine.arguments.count == 3 else { throw LayersError.usage }
      let source = URL(fileURLWithPath: CommandLine.arguments[1])
      let document = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
      let json = try Data(contentsOf: source)
      try requireStandardGround(in: json)

      let assets = document.appendingPathComponent("Assets", isDirectory: true)
      try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
      try json.write(to: document.appendingPathComponent("icon.json"))
      try write(
        layer { strokeOpenRing(in: $0, thickness: ringThickness) },
        to: assets.appendingPathComponent("ring.png"))
      try write(
        layer { fillNeedleAndHub(in: $0) }, to: assets.appendingPathComponent("needle.png"))
    } catch {
      FileHandle.standardError.write(Data("\(error)\n".utf8))
      exit(1)
    }
  }
}
