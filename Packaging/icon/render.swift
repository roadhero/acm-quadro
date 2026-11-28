// Draws the ACM app icon, the Q dial: the ten PNGs of an iconset, and the
// same ten packed into an .icns file.
//
//   swiftc -parse-as-library Packaging/icon/geometry.swift Packaging/icon/render.swift -o render
//   render <iconset directory> <icns file>
//
// Scripts/icon.sh runs this to make Packaging/ACM.icns. The shapes and
// colours are in geometry.swift, which the layered icon is drawn from too. Nothing here depends
// on the date, the locale or chance: the same source gives the same bytes, so
// the committed icon can be regenerated and compared.
//
// The geometry is in units of the ground's side, with the origin at its top
// left corner and y pointing down. The ground sits on the macOS icon grid:
// 824 of 1024 points, centred. The fourth layer of the icon's drawing, the
// specular edge, is deliberately not drawn.
//
// The PNGs and the .icns are encoded here and not by ImageIO and iconutil:
// iconutil encodes every picture again, and its encoder makes of this icon a
// file of 500 kB where 300 kB is the limit for the committed one.
//
// The members have the types iconutil writes itself, so it reads every one
// back as it was drawn: the two smallest as run-length coded ARGB ("ic04",
// "ic05"), the others as PNG. Under the older types "icp4" and "icp5" a PNG
// is decoded by ImageIO but comes out of iconutil as noise.

import CoreGraphics
import Foundation
import zlib

// MARK: Layers

/// Layer 1: the rounded ground with its gradient, and the shadow it stands on.
func drawGround(in context: CGContext, pixels: Int) {
  let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
  let shape = CGPath(
    roundedRect: unit, cornerWidth: groundCornerRadius, cornerHeight: groundCornerRadius,
    transform: nil)

  context.saveGState()
  setShadow(in: context, down: 0.03, blur: 0.09, alpha: 0.28)
  context.addPath(shape)
  context.setFillColor(colour(groundBottom))
  context.fillPath()
  context.restoreGState()

  context.saveGState()
  context.addPath(shape)
  context.clip()
  // An image has its first row at the top; this context has y pointing down.
  context.translateBy(x: 0, y: 1)
  context.scaleBy(x: 1, y: -1)
  context.interpolationQuality = .none
  context.draw(groundGradient(pixels: pixels), in: unit)
  context.restoreGState()
}

/// The icon's gradient, one value per pixel of the ground: at 160 degrees
/// (down, leaning to the right) over the length CSS gives such a line across
/// a square.
///
/// It is computed here and not drawn with CGGradient, which dithers: the noise
/// is invisible, but it makes the PNGs three times as large.
func groundGradient(pixels: Int) -> CGImage {
  let direction = CGVector(dx: sin(groundGradientAngle), dy: -cos(groundGradientAngle))
  let length = abs(direction.dx) + abs(direction.dy)
  let from = channels(groundTop)
  let to = channels(groundBottom)

  var bytes = [UInt8]()
  bytes.reserveCapacity(pixels * pixels * 4)
  for row in 0..<pixels {
    for column in 0..<pixels {
      let x = (CGFloat(column) + 0.5) / CGFloat(pixels) - centre.x
      let y = (CGFloat(row) + 0.5) / CGFloat(pixels) - centre.y
      let progress = min(max((x * direction.dx + y * direction.dy) / length + 0.5, 0), 1)
      for channel in 0..<3 {
        let value = from[channel] + (to[channel] - from[channel]) * progress
        bytes.append(UInt8((value * 255).rounded()))
      }
      bytes.append(255)
    }
  }
  return CGImage(
    width: pixels, height: pixels, bitsPerComponent: 8, bitsPerPixel: 32,
    bytesPerRow: pixels * 4, space: sRGB,
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
    provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil,
    shouldInterpolate: false, intent: .defaultIntent)!
}

/// Layer 2: the dial ring, open where the needle crosses it.
func drawRing(in context: CGContext, thickness: CGFloat) {
  context.saveGState()
  setShadow(in: context, down: 0.012, blur: 0.03, alpha: 0.25)
  context.beginTransparencyLayer(auxiliaryInfo: nil)
  strokeOpenRing(in: context, thickness: thickness)
  context.endTransparencyLayer()
  context.restoreGState()
}

/// Layer 3: the needle, which is the tail of the Q, and its hub.
func drawNeedle(in context: CGContext) {
  fillNeedleAndHub(in: context)
}

/// A shadow below what is drawn next. Core Graphics takes shadow lengths in
/// pixels whatever the transform, with y pointing up, so they are converted
/// from ground units here.
func setShadow(in context: CGContext, down: CGFloat, blur: CGFloat, alpha: CGFloat) {
  let pixelsPerUnit = context.ctm.a
  context.setShadow(
    offset: CGSize(width: 0, height: -down * pixelsPerUnit), blur: blur * pixelsPerUnit,
    color: colour(0x000000, alpha: alpha))
}

// MARK: The 16-pixel picture

/// The Q at 16 pixels, set on the pixel grid: scaled down, the ring's edges
/// and the needle fall between pixels, the hub fills the ring's counter and
/// the tail is one grey pixel.
///
/// `pixel` is one pixel in ground units; the ground is 13 pixels wide, so
/// its centre is the centre of a pixel. The ring is two pixels thick with
/// its edges on pixel boundaries where it crosses the axes, around a counter
/// of five. There is no hub. The needle is a diagonal of whole pixels from
/// beside the centre to one pixel past the ring: a band of this width at 45
/// degrees covers the pixels on the diagonal fully and their neighbours by
/// half. No shadow under either: at this size it is a blur and nothing else.
func drawSmallGlyph(in context: CGContext, pixel: CGFloat) {
  let outer = 4.5 * pixel
  let thickness = 2 * pixel
  let radius = outer - thickness / 2
  let band = CGFloat(2).squareRoot() * pixel
  // From the centre of the ground to the corners of the diagonal's pixels.
  func strokeTail(width: CGFloat) {
    context.setLineWidth(width)
    context.setLineCap(.butt)
    context.move(to: CGPoint(x: centre.x + 0.5 * pixel, y: centre.y + 0.5 * pixel))
    context.addLine(to: CGPoint(x: centre.x + 4.5 * pixel, y: centre.y + 4.5 * pixel))
    context.strokePath()
  }

  context.saveGState()
  context.beginTransparencyLayer(auxiliaryInfo: nil)
  context.setStrokeColor(glyph)
  context.setLineWidth(thickness)
  context.strokeEllipse(
    in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
  context.endTransparencyLayer()
  context.restoreGState()

  context.setStrokeColor(glyph)
  strokeTail(width: band)
}

// MARK: Rendering

/// The picture at one size: red, green, blue and alpha of each pixel, the
/// colours multiplied by alpha, rows from the top.
func renderIcon(pixels: Int) -> [UInt8] {
  let context = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
    space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

  context.saveGState()
  // The ground's edges land on whole pixels, so they stay sharp at 16 and 32.
  let side = (CGFloat(pixels) * groundShare).rounded()
  let inset = ((CGFloat(pixels) - side) / 2).rounded(.down)
  // From here on: ground units, origin at the ground's top left, y down.
  context.translateBy(x: inset, y: CGFloat(pixels) - inset)
  context.scaleBy(x: side, y: -side)

  drawGround(in: context, pixels: Int(side))
  if pixels == 16 {
    drawSmallGlyph(in: context, pixel: 1 / side)
  } else {
    drawRing(in: context, thickness: ringThickness)
    drawNeedle(in: context)
  }
  context.restoreGState()

  let drawn = UnsafeBufferPointer(
    start: context.data!.assumingMemoryBound(to: UInt8.self), count: pixels * pixels * 4)
  return Array(drawn)
}

// MARK: Encoding

/// The pixels with their colours as they are stored: not multiplied by
/// alpha, and 0 where nothing is drawn.
func straight(premultipliedRGBA pixels: [UInt8]) -> [UInt8] {
  var stored = pixels
  for offset in stride(from: 0, to: pixels.count, by: 4) {
    let alpha = Int(pixels[offset + 3])
    for channel in 0..<3 {
      let value = Int(pixels[offset + channel])
      stored[offset + channel] = alpha == 0 ? 0 : UInt8(min(255, (value * 255 + alpha / 2) / alpha))
    }
  }
  return stored
}

/// A PNG of 8-bit RGBA in sRGB, rows unfiltered, compressed as far as zlib goes.
func png(premultipliedRGBA pixels: [UInt8], side: Int) throws -> Data {
  // Each row stands behind a byte that names its filter: 0, none.
  let stored = straight(premultipliedRGBA: pixels)
  var rows = [UInt8]()
  rows.reserveCapacity(stored.count + side)
  for offset in stride(from: 0, to: stored.count, by: side * 4) {
    rows.append(0)
    rows.append(contentsOf: stored[offset..<offset + side * 4])
  }

  var compressed = [UInt8](repeating: 0, count: Int(compressBound(uLong(rows.count))))
  var length = uLongf(compressed.count)
  guard compress2(&compressed, &length, rows, uLong(rows.count), Z_BEST_COMPRESSION) == Z_OK else {
    throw RenderError.cannotCompress
  }

  var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
  // Width, height, 8 bits, colour type 6 (RGBA), then three zeros: deflate,
  // standard filtering, no interlace.
  data.append(chunk("IHDR", bigEndian(side) + bigEndian(side) + [8, 6, 0, 0, 0]))
  // Rendering intent 0, perceptual.
  data.append(chunk("sRGB", [0]))
  data.append(chunk("IDAT", Array(compressed[..<Int(length)])))
  data.append(chunk("IEND", []))
  return data
}

/// The form the two smallest members have in an .icns file: "ARGB", then
/// the alpha, red, green and blue of all pixels, one plane after the other,
/// each run-length coded by itself: a run does not reach into the next
/// plane, or iconutil reads the planes after it wrongly.
func argb(premultipliedRGBA pixels: [UInt8]) -> Data {
  let stored = straight(premultipliedRGBA: pixels)
  var data = Data("ARGB".utf8)
  for channel in [3, 0, 1, 2] {
    let plane = stride(from: channel, to: stored.count, by: 4).map { stored[$0] }
    data.append(contentsOf: runLengthCoded(plane))
  }
  return data
}

/// The run-length code of an .icns file. A byte below 128 says that so many
/// bytes and one more follow as they are; a byte from 128 says that the
/// next byte stands so many times less 125, which is 3 to 130 times.
func runLengthCoded(_ bytes: [UInt8]) -> [UInt8] {
  var coded = [UInt8]()
  var index = 0
  while index < bytes.count {
    var run = 1
    while index + run < bytes.count, run < 130, bytes[index + run] == bytes[index] { run += 1 }
    if run >= 3 {
      coded.append(UInt8(run + 125))
      coded.append(bytes[index])
      index += run
      continue
    }
    // As they are, up to where the next run of three begins.
    var end = index + 1
    while end < bytes.count, end - index < 128 {
      if end + 2 < bytes.count, bytes[end] == bytes[end + 1], bytes[end] == bytes[end + 2] { break }
      end += 1
    }
    coded.append(UInt8(end - index - 1))
    coded.append(contentsOf: bytes[index..<end])
    index = end
  }
  return coded
}

func chunk(_ type: String, _ body: [UInt8]) -> Data {
  let checked = Array(type.utf8) + body
  let sum = crc32(0, checked, uInt(checked.count))
  return Data(bigEndian(body.count) + checked + bigEndian(Int(sum)))
}

func bigEndian(_ value: Int) -> [UInt8] {
  withUnsafeBytes(of: UInt32(value).bigEndian) { Array($0) }
}

/// An .icns file: the magic and the file's length, then each picture behind
/// its type and its own length, both lengths counting their 8 header bytes.
func icns(_ pictures: [(type: String, data: Data)]) -> Data {
  var entries = Data()
  for picture in pictures {
    entries.append(Data(picture.type.utf8))
    entries.append(Data(bigEndian(picture.data.count + 8)))
    entries.append(picture.data)
  }
  return Data("icns".utf8) + Data(bigEndian(entries.count + 8)) + entries
}

enum RenderError: Error, CustomStringConvertible {
  case usage
  case cannotCompress

  var description: String {
    switch self {
    case .usage: "usage: render <iconset directory> <icns file>"
    case .cannotCompress: "render.swift: zlib failed"
    }
  }
}

/// The ten members of an iconset, with the type each has in an .icns file:
/// the types iconutil gives them. "ic04" and "ic05" are ARGB, the others PNG.
let members: [(name: String, pixels: Int, type: String)] = [
  ("icon_16x16.png", 16, "ic04"),
  ("icon_16x16@2x.png", 32, "ic11"),
  ("icon_32x32.png", 32, "ic05"),
  ("icon_32x32@2x.png", 64, "ic12"),
  ("icon_128x128.png", 128, "ic07"),
  ("icon_128x128@2x.png", 256, "ic13"),
  ("icon_256x256.png", 256, "ic08"),
  ("icon_256x256@2x.png", 512, "ic14"),
  ("icon_512x512.png", 512, "ic09"),
  ("icon_512x512@2x.png", 1024, "ic10"),
]

@main enum Render {
  static func main() {
    do {
      guard CommandLine.arguments.count == 3 else { throw RenderError.usage }
      let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
      var pictures = [(type: String, data: Data)]()
      for member in members {
        let drawn = renderIcon(pixels: member.pixels)
        let picture = try png(premultipliedRGBA: drawn, side: member.pixels)
        try picture.write(to: directory.appendingPathComponent(member.name))
        let isARGB = ["ic04", "ic05"].contains(member.type)
        pictures.append(
          (type: member.type, data: isARGB ? argb(premultipliedRGBA: drawn) : picture))
      }
      try icns(pictures).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    } catch {
      FileHandle.standardError.write(Data("\(error)\n".utf8))
      exit(1)
    }
  }
}
