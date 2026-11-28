// The shapes and colours of the ACM app icon, the Q dial, which both of its
// forms are drawn from: the standard icon (render.swift, Packaging/ACM.icns)
// and the layers of the layered one (layers.swift). It is compiled together
// with one of them; it draws nothing by itself.
//
// The geometry is in units of the ground's side, with the origin at its top
// left corner and y pointing down.

import CoreGraphics
import Foundation

// MARK: Geometry

/// The ground's side as a share of the canvas.
let groundShare: CGFloat = 824.0 / 1024.0
let groundCornerRadius: CGFloat = 0.225
let centre = CGPoint(x: 0.5, y: 0.5)
let ringOuterRadius: CGFloat = 0.31
let ringThickness: CGFloat = 0.115
let needleLength: CGFloat = 0.37
let needleThickness: CGFloat = 0.115
/// The ring is cut away this far around the needle, so the tail of the Q reads.
let needleClearance: CGFloat = 0.035
let hubRadius: CGFloat = 0.085

// MARK: Colour

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// Red, green and blue of 0xRRGGBB, each from 0 to 1.
func channels(_ hex: UInt32) -> [CGFloat] {
  [16, 8, 0].map { CGFloat((hex >> $0) & 0xFF) / 255 }
}

func colour(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
  CGColor(colorSpace: sRGB, components: channels(hex) + [alpha])!
}

let groundTop: UInt32 = 0x21ADAD
let groundBottom: UInt32 = 0x005A64
let glyph = colour(0xFFFFFF)

/// The direction of the ground's gradient: 160 degrees, which is down,
/// leaning to the right.
let groundGradientAngle = 160 * CGFloat.pi / 180

/// The gradient's line across the ground, over the length CSS gives a line
/// at that angle across a square. `from` is where the first colour stands
/// and `to` where the second does, in ground units; both lie outside the
/// ground.
let groundGradientLine: (from: CGPoint, to: CGPoint) = {
  let direction = CGVector(dx: sin(groundGradientAngle), dy: -cos(groundGradientAngle))
  let half = (abs(direction.dx) + abs(direction.dy)) / 2
  return (
    CGPoint(x: centre.x - direction.dx * half, y: centre.y - direction.dy * half),
    CGPoint(x: centre.x + direction.dx * half, y: centre.y + direction.dy * half)
  )
}()

// MARK: Shapes

/// The dial ring in the glyph's colour, open where the needle crosses it.
/// Call inside a transparency layer when anything is drawn below: the
/// opening is cut out of what the context holds.
func strokeOpenRing(in context: CGContext, thickness: CGFloat) {
  let radius = ringOuterRadius - thickness / 2
  context.setStrokeColor(glyph)
  context.setLineWidth(thickness)
  context.strokeEllipse(
    in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
  context.setBlendMode(.destinationOut)
  strokeNeedle(in: context, width: needleThickness + needleClearance * 2)
}

/// The needle, which is the tail of the Q, and its hub, in the glyph's colour.
func fillNeedleAndHub(in context: CGContext) {
  context.setStrokeColor(glyph)
  strokeNeedle(in: context, width: needleThickness)
  context.setFillColor(glyph)
  context.fillEllipse(
    in: CGRect(
      x: centre.x - hubRadius, y: centre.y - hubRadius, width: hubRadius * 2,
      height: hubRadius * 2))
}

/// A round-ended bar from the centre towards the lower right, at 45 degrees.
func strokeNeedle(in context: CGContext, width: CGFloat) {
  let cap = needleThickness / 2
  let along = CGFloat(0.5).squareRoot()
  context.setLineWidth(width)
  context.setLineCap(.round)
  context.move(to: CGPoint(x: centre.x + cap * along, y: centre.y + cap * along))
  context.addLine(
    to: CGPoint(
      x: centre.x + (needleLength - cap) * along, y: centre.y + (needleLength - cap) * along))
  context.strokePath()
}
