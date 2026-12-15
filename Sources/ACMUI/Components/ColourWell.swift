import SwiftUI

/// A colour's button: the colour itself, 44 by 24, and beside it its hex,
/// so that a colour is never told by colour alone. A colour the preview
/// cannot draw is hatched and has no hex. Pressing it asks for the
/// colour's popover.
struct ColourWell: View {
  /// What the colour is called: "Colour 2", "Background".
  let label: String
  let colour: ColourValue
  /// Whether the hex stands beside the well. A row that has no room for
  /// it leaves it out; the hex is then still the well's help tag and its
  /// spoken value, so the colour is never told by colour alone.
  var showsHex = true
  let open: () -> Void
  @Environment(\.accessibilitySettings) private var settings

  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 4) }

  var body: some View {
    HStack(spacing: 6) {
      Button(action: open) {
        ZStack {
          if let rgb = colour.rgb {
            shape.fill(Color(rgb))
          } else {
            Hatch().stroke(.secondary, lineWidth: settings.increaseContrast ? 2 : 1)
              .clipShape(shape)
          }
          shape.strokeBorder(
            Theme.ledOutline(settings),
            lineWidth: settings.increaseContrast ? 2 : 1)
        }
        .frame(width: Metrics.colourWell.width, height: Metrics.colourWell.height)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(colour.hex ?? colour.numbers)
      .accessibilityLabel(colour.spoken(label))
      .accessibilityValue(colour.hex ?? "")
      if showsHex, let hex = colour.hex {
        Text(hex)
          .font(.callout.monospaced())
          .foregroundStyle(.secondary)
          // Whole on one line: a row without room for it leaves it out.
          .fixedSize()
          .accessibilityHidden(true)
      }
    }
  }
}
