// Checks that an .icns file holds the pictures that were drawn, pixel by
// pixel, as the system reads them and as iconutil reads them.
//
//   swift Packaging/icon/compare.swift <drawn iconset> <icns file> <iconset read back>
//
// Scripts/icon.sh runs this on what render.swift drew, on the file it
// packed, and on what `iconutil -c iconset` made of that file. Equal widths
// are not enough: a picture stored under a type iconutil reads otherwise
// comes back at the right size, as noise.
//
// 1. ImageIO, which Finder and the Dock read an icon with, has to give every
//    one of the ten pictures with the drawn value in every channel of every
//    pixel.
// 2. iconutil has to give the same for the eight pictures stored as PNG. The
//    two stored as ARGB (16 and 32 pixels at 1x) it gives with the drawn
//    alpha everywhere and the drawn colour wherever a pixel is opaque or
//    empty. On a partly transparent pixel it writes the stored colour out as
//    if it were already multiplied by alpha; it does the same to a file it
//    packed itself, so that is iconutil's reading and not a fault of the
//    file, and those pixels are judged by ImageIO alone.
//
// Everything is decoded by ImageIO into one form, colours multiplied by
// alpha, so two files that store the same picture differently are equal.

import CoreGraphics
import Foundation
import ImageIO

enum CompareError: Error, CustomStringConvertible {
  case usage
  case unreadable(String)
  case differs(String)

  var description: String {
    switch self {
    case .usage: "usage: swift compare.swift <drawn iconset> <icns file> <iconset read back>"
    case .unreadable(let file): "compare.swift: \(file) is not a picture that can be read"
    case .differs(let what): "compare.swift: \(what)"
    }
  }
}

/// The members of an iconset: name, side in pixels, whether it is the
/// double-density one of its size, and whether the .icns stores it as ARGB.
let members: [(name: String, pixels: Int, isDouble: Bool, isARGB: Bool)] = [
  ("icon_16x16.png", 16, false, true),
  ("icon_16x16@2x.png", 32, true, false),
  ("icon_32x32.png", 32, false, true),
  ("icon_32x32@2x.png", 64, true, false),
  ("icon_128x128.png", 128, false, false),
  ("icon_128x128@2x.png", 256, true, false),
  ("icon_256x256.png", 256, false, false),
  ("icon_256x256@2x.png", 512, true, false),
  ("icon_512x512.png", 512, false, false),
  ("icon_512x512@2x.png", 1024, true, false),
]

struct Picture {
  var side: Int
  /// Red, green, blue and alpha of each pixel, rows from the top.
  var bytes: [UInt8]
}

func picture(_ image: CGImage, from file: String) throws -> Picture {
  guard image.width == image.height,
    let context = CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
    let data = context.data
  else { throw CompareError.unreadable(file) }
  context.setBlendMode(.copy)
  context.interpolationQuality = .none
  context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  let bytes = UnsafeBufferPointer(
    start: data.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4)
  return Picture(side: image.width, bytes: Array(bytes))
}

func picture(at file: URL) throws -> Picture {
  guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
  else { throw CompareError.unreadable(file.path) }
  return try picture(image, from: file.path)
}

/// The pictures ImageIO finds in an .icns file, by side and density.
func pictures(inIcon file: URL) throws -> [String: Picture] {
  guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else {
    throw CompareError.unreadable(file.path)
  }
  var found = [String: Picture]()
  for index in 0..<CGImageSourceGetCount(source) {
    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
      throw CompareError.unreadable("\(file.path), picture \(index)")
    }
    let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
    let density = properties?[kCGImagePropertyDPIWidth] as? Double ?? 72
    let key = "\(image.width) \(density > 100 ? "double" : "single")"
    guard found[key] == nil else {
      throw CompareError.differs("\(file.path) holds two pictures of \(key) density")
    }
    found[key] = try picture(image, from: file.path)
  }
  return found
}

/// Fails unless `read` is `drawn`. With `opaqueOnly`, colours are compared
/// only where the drawn pixel is opaque or empty; alpha everywhere.
func require(
  _ read: Picture, is drawn: Picture, _ what: String, opaqueOnly: Bool = false
) throws {
  guard read.side == drawn.side else {
    throw CompareError.differs("\(what) is \(read.side) pixels wide, drawn \(drawn.side)")
  }
  var differing = 0
  var largest = 0
  for offset in stride(from: 0, to: drawn.bytes.count, by: 4) {
    let alpha = drawn.bytes[offset + 3]
    let channels = opaqueOnly && alpha != 0 && alpha != 255 ? 3..<4 : 0..<4
    for channel in channels where read.bytes[offset + channel] != drawn.bytes[offset + channel] {
      differing += 1
      largest = max(
        largest, abs(Int(read.bytes[offset + channel]) - Int(drawn.bytes[offset + channel])))
    }
  }
  guard differing == 0 else {
    throw CompareError.differs(
      "\(what) has \(differing) of \(drawn.bytes.count) channel values other than drawn,"
        + " by up to \(largest)")
  }
}

do {
  guard CommandLine.arguments.count == 4 else { throw CompareError.usage }
  let drawn = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  let icon = URL(fileURLWithPath: CommandLine.arguments[2])
  let readBack = URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true)

  let inIcon = try pictures(inIcon: icon)
  guard inIcon.count == members.count else {
    throw CompareError.differs(
      "\(icon.lastPathComponent) holds \(inIcon.count) pictures, not \(members.count)")
  }
  for member in members {
    let wanted = try picture(at: drawn.appendingPathComponent(member.name))
    guard wanted.side == member.pixels else {
      throw CompareError.differs("\(member.name) was drawn \(wanted.side) pixels wide")
    }
    guard let stored = inIcon["\(member.pixels) \(member.isDouble ? "double" : "single")"] else {
      throw CompareError.differs("\(icon.lastPathComponent) holds no \(member.name)")
    }
    try require(stored, is: wanted, "\(member.name) in \(icon.lastPathComponent)")
    try require(
      try picture(at: readBack.appendingPathComponent(member.name)), is: wanted,
      "\(member.name) as iconutil reads it back", opaqueOnly: member.isARGB)
  }
  print("compare.swift: \(members.count) pictures are stored and read back as drawn")
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(1)
}
