import LightingPreview
import QuadroKit
import SwiftUI

/// The drawn parts of the Lighting page in every state, side by side: the
/// LEDs of the preview, the brackets under them, the zones' bars with
/// their hatch and handles, the colour wells and the review's swatches.
/// On the right the same parts as Increase Contrast draws them. The
/// window's appearance, which the scenario sets, decides light or dark.
struct LightingGallery: View {
  /// The gallery's pages that show these parts: light and dark.
  nonisolated static let pages = 5...6

  private static let column: CGFloat = 548
  private static let cell = CGSize(width: 22, height: Metrics.ledRow)

  var body: some View {
    HStack(alignment: .top, spacing: Metrics.pageBottomPadding) {
      parts.frame(width: Self.column, alignment: .leading)
      parts
        .environment(\.accessibilitySettings, DisplayAccommodations(increaseContrast: true))
        .frame(width: Self.column, alignment: .leading)
    }
    .font(Typography.body)
    .monospacedDigit()
    .padding(Metrics.pagePadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private var parts: some View {
    VStack(alignment: .leading, spacing: 16) {
      row("LEDs: lit in four colours · unlit · cannot be drawn") { cells }
      row(
        "Brackets: a zone · the selected zone · too short for its number · cannot be drawn"
          + " · past the strip"
      ) { brackets }
      row("Bars: shows · covered · selected · selected and covered · handles") { bars }
      row("Colour wells: with its hex · without · a hue outside the turn") { wells }
      row("Review: a colour · a colour that cannot be shown") { swatches }
    }
  }

  private func row(_ caption: String, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(caption)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Card {
        content()
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var cells: some View {
    let lit: [RGB8] = [
      RGB8(red: 255, green: 0, blue: 0), RGB8(red: 0, green: 180, blue: 0),
      RGB8(red: 255, green: 255, blue: 255), RGB8(red: 0, green: 26, blue: 34),
    ]
    let all: [StripCells.Cell] = lit.map { .lit($0) } + [.unlit, .unlit, .unknown, .unknown]
    return HStack(spacing: 2) {
      ForEach(Array(all.enumerated()), id: \.offset) { _, cell in
        LEDCell(cell: cell).frame(width: Self.cell.width, height: Self.cell.height)
      }
    }
  }

  private var brackets: some View {
    func run(_ zone: Int, _ leds: ClosedRange<Int>, unknown: Bool = false, past: Bool = false)
      -> ShownRun
    {
      ShownRun(zone: zone, leds: leds, cannotDraw: unknown, reachesPastTheStrip: past)
    }
    let runs: [(run: ShownRun, selected: Bool, numbered: Bool, width: CGFloat)] = [
      (run(0, 1...15), false, true, 110), (run(1, 16...40), true, true, 110),
      (run(3, 41...41), false, false, 10), (run(2, 46...60, unknown: true), false, true, 110),
      (run(4, 61...90, past: true), false, true, 110),
    ]
    return HStack(spacing: 12) {
      ForEach(Array(runs.enumerated()), id: \.offset) { _, item in
        ShownBracket(run: item.run, isSelected: item.selected, carriesItsNumber: item.numbered)
          .frame(width: item.width)
      }
    }
  }

  private var bars: some View {
    HStack(spacing: 16) {
      ZoneBar(style: .shows).frame(width: 90)
      ZoneBar(style: .covered).frame(width: 90)
      ZoneBar(style: .shows, isSelected: true).frame(width: 90)
      ZoneBar(style: .covered, isSelected: true).frame(width: 90)
      HStack(spacing: 0) {
        RangeHandle()
        RangeHandle()
      }
    }
  }

  private var wells: some View {
    HStack(spacing: 16) {
      ColourWell(
        label: "Colour 1", colour: ColourValue(HSV(hue: 839, saturation: 255, value: 255))
      ) {}
      ColourWell(
        label: "Colour 2", colour: ColourValue(HSV(hue: 0, saturation: 0, value: 255)),
        showsHex: false
      ) {}
      ColourWell(
        label: "Colour 3", colour: ColourValue(HSV(hue: 2000, saturation: 255, value: 255))
      ) {}
    }
  }

  private var swatches: some View {
    HStack(spacing: 8) {
      ReviewSwatch(swatch: .colour(RGB8(red: 0, green: 180, blue: 255)))
      Text(verbatim: "#00B4FF")
      ReviewSwatch(swatch: .colour(RGB8(red: 255, green: 255, blue: 255)))
      Text(verbatim: "#FFFFFF")
      ReviewSwatch(swatch: .unknown)
      Text(verbatim: "hue 2000")
    }
  }
}
