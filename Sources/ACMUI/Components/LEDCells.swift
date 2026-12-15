import LightingPreview
import SwiftUI

extension Color {
  /// A colour of the strip, as the preview has worked it out.
  init(_ colour: RGB8) {
    self.init(
      .sRGB, red: Double(colour.red) / 255, green: Double(colour.green) / 255,
      blue: Double(colour.blue) / 255)
  }
}

/// Diagonal stripes at 45°, for what is covered and for what cannot be
/// drawn: never colour alone says either.
struct Hatch: Shape {
  /// From one stripe to the next.
  var spacing: CGFloat = 5

  func path(in rect: CGRect) -> Path {
    var path = Path()
    var start = rect.minX - rect.height
    while start < rect.maxX {
      path.move(to: CGPoint(x: start, y: rect.maxY))
      path.addLine(to: CGPoint(x: start + rect.height, y: rect.minY))
      start += max(spacing, 1)
    }
    return path
  }
}

/// Whether an LED's colour stands out from the card it is drawn on. An LED
/// that is lit in a colour near the card's would not be seen to be there.
enum LEDContrast {
  /// The least contrast of a shape against what it stands on.
  static let least = 3.0

  /// The relative luminance of an sRGB colour, each channel 0...255.
  static func luminance(red: Int, green: Int, blue: Int) -> Double {
    func linear(_ channel: Int) -> Double {
      let value = Double(channel) / 255
      return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  static func luminance(_ value: ThemeColour.Value) -> Double {
    luminance(
      red: Int(value.hex >> 16 & 0xFF), green: Int(value.hex >> 8 & 0xFF),
      blue: Int(value.hex & 0xFF))
  }

  /// The contrast of two luminances, 1 to 21.
  static func ratio(_ one: Double, _ other: Double) -> Double {
    (max(one, other) + 0.05) / (min(one, other) + 0.05)
  }

  /// Whether a cell lit in `colour` needs an outline to be seen on the
  /// card, in the dark appearance or the light one.
  static func needsOutline(_ colour: RGB8, dark: Bool) -> Bool {
    let card = luminance(Palette.card.value(dark: dark, contrast: false))
    let lit = luminance(
      red: Int(colour.red), green: Int(colour.green), blue: Int(colour.blue))
    return ratio(lit, card) < least
  }
}

/// One LED of the preview. Lit, it is its colour, with an outline in the
/// label colour where the colour alone would not show on the card; unlit,
/// a dashed outline, so that a white LED and no LED are not drawn alike
/// in any appearance; one the preview cannot draw, an outline with a hatch.
struct LEDCell: View {
  let cell: StripCells.Cell
  @Environment(\.accessibilitySettings) private var settings
  @Environment(\.colorScheme) private var colorScheme

  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 2) }

  var body: some View {
    ZStack {
      switch cell {
      case .lit(let colour): shape.fill(Color(colour))
      case .unlit: EmptyView()
      case .unknown:
        Hatch().stroke(.secondary, lineWidth: settings.increaseContrast ? 2 : 1).clipShape(shape)
      }
      switch Self.outline(
        of: cell, dark: colorScheme == .dark, increaseContrast: settings.increaseContrast)
      {
      case .none: EmptyView()
      case .solid:
        // A lit cell's is the label colour, not the grey of the others.
        if case .lit = cell {
          shape.strokeBorder(.primary, lineWidth: 1)
        } else {
          shape.strokeBorder(outline, lineWidth: 1)
        }
      case .dashed:
        // An LED that is not lit is told from a lit one by its outline's
        // drawing, whatever the colours are.
        shape.strokeBorder(outline, style: StrokeStyle(lineWidth: 1, dash: Self.unlitDash))
      }
    }
    .accessibilityHidden(true)
  }

  private var outline: Color { Theme.ledOutline(settings) }

  /// The dashes of an unlit cell's outline, in points.
  nonisolated static let unlitDash: [CGFloat] = [2, 2]

  /// How a cell's outline is drawn.
  enum Outline: Equatable { case none, solid, dashed }

  /// The outline of `cell`: none for a lit cell that shows by its colour,
  /// solid for a lit one that needs it and for one that cannot be drawn,
  /// dashed for one that is not lit, in every appearance.
  nonisolated static func outline(of cell: StripCells.Cell, dark: Bool, increaseContrast: Bool)
    -> Outline
  {
    switch cell {
    case .lit(let colour):
      litHasOutline(colour, dark: dark, increaseContrast: increaseContrast) ? .solid : .none
    case .unlit: .dashed
    case .unknown: .solid
    }
  }

  /// Whether a cell lit in `colour` is outlined: where its colour is too
  /// near the card's, and always with Increase Contrast.
  nonisolated static func litHasOutline(_ colour: RGB8, dark: Bool, increaseContrast: Bool)
    -> Bool
  {
    increaseContrast || LEDContrast.needsOutline(colour, dark: dark)
  }
}

/// A zone's run of LEDs in its lane.
struct ZoneBar: View {
  enum Style: Equatable {
    /// The zone shows here.
    case shows
    /// An upper zone covers it here.
    case covered
  }

  let style: Style
  var isSelected = false
  @Environment(\.accessibilitySettings) private var settings

  private var colour: Color {
    (isSelected ? Color.accentColor : .primary).opacity(settings.increaseContrast ? 1 : 0.55)
  }

  var body: some View {
    ZStack {
      switch style {
      case .shows:
        Rectangle().fill(colour)
      case .covered:
        Hatch().stroke(colour, lineWidth: settings.increaseContrast ? 2 : 1).clipped()
        Rectangle().strokeBorder(colour, lineWidth: 1)
      }
      // Without colour to tell it by, the selected bar has an outline.
      if isSelected, settings.differentiate {
        Rectangle().strokeBorder(.primary, lineWidth: 2)
      }
    }
    .frame(height: Metrics.shownBand)
    .accessibilityHidden(true)
  }
}

/// The handle at either end of the selected zone's bar. It is drawn
/// small and takes clicks over the app's least target.
struct RangeHandle: View {
  nonisolated static let size = CGSize(width: 6, height: 20)
  @Environment(\.accessibilitySettings) private var settings

  var body: some View {
    RoundedRectangle(cornerRadius: 2)
      .fill(Color.accentColor)
      .overlay {
        if settings.increaseContrast {
          RoundedRectangle(cornerRadius: 2).strokeBorder(.primary, lineWidth: 1)
        }
      }
      .frame(width: Self.size.width, height: Self.size.height)
      .frame(width: Metrics.hitArea, height: Metrics.hitArea)
      .contentShape(Rectangle())
      .accessibilityHidden(true)
  }
}

/// The bracket under a run of LEDs that shows one zone, with the zone's
/// number: which zone shows where, without colour. A bracket too short
/// for its number stands alone (`ShownBand.carriesItsNumber`).
struct ShownBracket: View {
  let run: ShownRun
  var isSelected = false
  var carriesItsNumber = true

  /// The zone's number from 1; "?" after it where an LED of the run cannot
  /// be drawn.
  nonisolated static func label(_ run: ShownRun) -> String {
    "\(run.zone + 1)\(run.cannotDraw ? "?" : "")"
  }

  var body: some View {
    GeometryReader { space in
      let colour: Color = isSelected ? .accentColor : .secondary
      ZStack {
        Path { path in
          path.move(to: CGPoint(x: 0.5, y: 0))
          path.addLine(to: CGPoint(x: 0.5, y: space.size.height / 2))
          path.addLine(to: CGPoint(x: space.size.width - 0.5, y: space.size.height / 2))
          // A zone that goes on past the strip has its bracket open at the end.
          if !run.reachesPastTheStrip {
            path.addLine(to: CGPoint(x: space.size.width - 0.5, y: 0))
          }
        }
        .stroke(colour, lineWidth: isSelected ? 2 : 1)
        if carriesItsNumber {
          Text(Self.label(run))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(colour)
            .padding(.horizontal, 2)
            .background(Theme.card)
        }
      }
    }
    .frame(height: Metrics.shownBand)
    .accessibilityHidden(true)
  }
}
