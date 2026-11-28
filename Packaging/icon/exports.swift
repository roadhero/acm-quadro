// Checks the pictures the system's own tool exports from the layered icon.
//
//   swift Packaging/icon/exports.swift <directory>
//
// Scripts/icon.sh --layers has ictool export the document in four
// appearances at 256 and at 32 pixels, as <Rendition>-<pixels>.png, and runs
// this on them. A document the tools accept can still come out wrong: they
// drop a key they do not know without a word, and with it a colour or a
// layer. What is checked is therefore what the pictures show:
//
// - each is there, square and of the size asked for;
// - each shows the glyph on a ground: the ring is not the ground's colour;
// - at 256 pixels the ring's outer edge is where the geometry has it, and
//   the ring is open beside the needle;
// - default and dark have the colours of the icon's drawing:
//   the ground's two colours near its top and bottom, the ring's and the
//   needle's.
//
// Clear and tinted get no colours of ours: the system draws them, and the
// tint is the user's. They are checked for size and glyph only.
//
// Positions are shares of the picture, x to the right and y down, and are
// those of geometry.swift with the ground as the whole picture.

import CoreGraphics
import Foundation
import ImageIO

struct Colour: Equatable {
  var red: Int
  var green: Int
  var blue: Int

  init(_ hex: UInt32) {
    red = Int((hex >> 16) & 0xFF)
    green = Int((hex >> 8) & 0xFF)
    blue = Int(hex & 0xFF)
  }

  init(red: Int, green: Int, blue: Int) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  /// The largest difference in one channel.
  func distance(to other: Colour) -> Int {
    max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
  }

  var text: String { String(format: "#%02X%02X%02X", red, green, blue) }
}

/// What default and dark have to show. The dark glyph is the icon's
/// oklch(0.8 0.11 195) and oklch(0.9 0.07 195) in sRGB.
let expected: [String: (top: Colour, bottom: Colour, ring: Colour, needle: Colour)] = [
  "Default": (Colour(0x21ADAD), Colour(0x005A64), Colour(0xFFFFFF), Colour(0xFFFFFF)),
  "Dark": (Colour(0x262C2E), Colour(0x0E1112), Colour(0x57D4D4), Colour(0xA7EDEC)),
]
let renditions = ["Default", "Dark", "ClearLight", "TintedDark"]
let sizes = [256, 32]
/// How far a channel may be from the colour asked for: the system lights
/// the ground and the glyph a little.
let tolerance = 8
/// How far apart two colours are at least when one is glyph and one ground.
let contrast = 40

// Where to look. The ring's middle line is 0.2525 from the centre and its
// outer edge 0.31.
let ringPoint = CGPoint(x: 0.2475, y: 0.5)
let hubPoint = CGPoint(x: 0.5, y: 0.5)
let groundPoint = CGPoint(x: 0.1, y: 0.5)
let topPoint = CGPoint(x: 0.5, y: 0.1)
let bottomPoint = CGPoint(x: 0.5, y: 0.9)
let insideOuterEdge = CGPoint(x: 0.205, y: 0.5)
let outsideOuterEdge = CGPoint(x: 0.175, y: 0.5)
/// On the ring's middle line, in the opening beside the needle: 0.075 from
/// the needle's axis, between its edge (0.0575) and the opening's (0.0925).
let openingPoint = CGPoint(x: 0.7236, y: 0.6174)

enum ExportsError: Error, CustomStringConvertible {
  case usage
  case wrong(String)

  var description: String {
    switch self {
    case .usage: "usage: swift exports.swift <directory>"
    case .wrong(let what): "exports.swift: \(what)"
    }
  }
}

struct Export {
  var side: Int
  var bytes: [UInt8]

  init(_ file: URL, pixels: Int) throws {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw ExportsError.wrong("\(file.lastPathComponent) is missing or not a picture") }
    guard image.width == pixels, image.height == pixels else {
      throw ExportsError.wrong(
        "\(file.lastPathComponent) is \(image.width)×\(image.height), not \(pixels)×\(pixels)")
    }
    let context = CGContext(
      data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setBlendMode(.copy)
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    side = pixels
    bytes = Array(
      UnsafeBufferPointer(
        start: context.data!.assumingMemoryBound(to: UInt8.self), count: pixels * pixels * 4))
  }

  func colour(at point: CGPoint) -> Colour {
    let column = min(side - 1, Int(point.x * CGFloat(side)))
    let row = min(side - 1, Int(point.y * CGFloat(side)))
    let offset = (row * side + column) * 4
    return Colour(
      red: Int(bytes[offset]), green: Int(bytes[offset + 1]), blue: Int(bytes[offset + 2]))
  }
}

do {
  guard CommandLine.arguments.count == 2 else { throw ExportsError.usage }
  let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

  for rendition in renditions {
    for pixels in sizes {
      let name = "\(rendition)-\(pixels).png"
      let export = try Export(directory.appendingPathComponent(name), pixels: pixels)
      let ring = export.colour(at: ringPoint)
      let ground = export.colour(at: groundPoint)
      guard ring.distance(to: ground) >= contrast else {
        throw ExportsError.wrong(
          "\(name) shows no ring: \(ring.text) where the ring is, \(ground.text) beside it")
      }
      guard export.colour(at: hubPoint).distance(to: ground) >= contrast else {
        throw ExportsError.wrong("\(name) shows no needle: its centre is the ground's colour")
      }

      if pixels == 256 {
        // The glyph on the whole canvas, not inset; the ring open.
        let inside = export.colour(at: insideOuterEdge)
        let outside = export.colour(at: outsideOuterEdge)
        // Glyph against ground, not against the ring's own colour: Xcode
        // 26.6 lights the glyph's edge, and the rim is brighter than the ring.
        guard inside.distance(to: ground) >= contrast, outside.distance(to: ground) < contrast
        else {
          throw ExportsError.wrong(
            "\(name): the ring's outer edge is not 0.31 of the picture from its centre:"
              + " the ring is \(ring.text), just inside its edge \(inside.text), just outside"
              + " \(outside.text)")
        }
        guard export.colour(at: openingPoint).distance(to: ground) < contrast else {
          throw ExportsError.wrong("\(name): the ring is closed beside the needle")
        }
      }

      guard let colours = expected[rendition] else { continue }
      let asked: [(String, CGPoint, Colour)] = [
        ("the ground near its top", topPoint, colours.top),
        ("the ground near its bottom", bottomPoint, colours.bottom),
        ("the ring", ringPoint, colours.ring),
        ("the needle's hub", hubPoint, colours.needle),
      ]
      for (what, point, colour) in asked {
        let shown = export.colour(at: point)
        guard shown.distance(to: colour) <= tolerance else {
          throw ExportsError.wrong(
            "\(name): \(what) is \(shown.text), not within \(tolerance) of \(colour.text)")
        }
      }
    }
  }
  print(
    "exports.swift: \(renditions.count * sizes.count) exports show the glyph; default and dark have the icon's colours"
  )
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(1)
}
