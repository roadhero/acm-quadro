import AppKit
import SwiftUI

/// One colour of the theme: an sRGB value for light and for dark, and what
/// Increase Contrast makes of it.
///
/// Light or dark follows the appearance the colour is drawn in. Increase
/// Contrast is asked for by the caller, from `DisplayAccommodations`: the
/// system no longer hands out its high-contrast appearances by name, so a
/// colour cannot tell from the appearance alone.
struct ThemeColour: Equatable, Sendable {
  /// sRGB as `0xRRGGBB`, and the opacity in percent.
  struct Value: Equatable, Sendable {
    var hex: UInt32
    var percent: Int

    init(_ hex: UInt32, percent: Int = 100) {
      self.hex = hex
      self.percent = percent
    }

    private var channels: [Int] { [16, 8, 0].map { Int(hex >> $0 & 0xFF) } }

    /// This value drawn over `base`, as one opaque value.
    func blended(over base: Value) -> Value {
      let mixed = zip(channels, base.channels).map { top, bottom in
        UInt32((top * percent + bottom * (100 - percent) + 50) / 100)
      }
      return Value(mixed[0] << 16 | mixed[1] << 8 | mixed[2])
    }

    var nsColor: NSColor {
      let channels = channels.map { CGFloat($0) / 255 }
      return NSColor(
        srgbRed: channels[0], green: channels[1], blue: channels[2],
        alpha: CGFloat(percent) / 100)
    }
  }

  var light: Value
  var dark: Value
  /// `nil`: as without Increase Contrast.
  var lightContrast: Value?
  var darkContrast: Value?
  /// Under Increase Contrast the colour is the system's label colour.
  var isLabelInContrast = false

  func value(dark isDark: Bool, contrast: Bool) -> Value {
    switch (isDark, contrast) {
    case (false, false): light
    case (true, false): dark
    case (false, true): lightContrast ?? light
    case (true, true): darkContrast ?? dark
    }
  }

  /// This colour drawn over `base`, with no transparency left.
  func opaque(over base: ThemeColour) -> ThemeColour {
    func blend(dark: Bool, contrast: Bool) -> Value {
      value(dark: dark, contrast: contrast)
        .blended(over: base.value(dark: dark, contrast: contrast))
    }
    return ThemeColour(
      light: blend(dark: false, contrast: false), dark: blend(dark: true, contrast: false),
      lightContrast: blend(dark: false, contrast: true),
      darkContrast: blend(dark: true, contrast: true), isLabelInContrast: isLabelInContrast)
  }

  /// A colour that follows the appearance it is drawn in.
  func nsColor(contrast: Bool) -> NSColor {
    if contrast && isLabelInContrast { return .labelColor }
    return NSColor(name: nil) { [self] appearance in
      let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      return value(dark: isDark, contrast: contrast).nsColor
    }
  }

  func color(_ settings: DisplayAccommodations = DisplayAccommodations()) -> Color {
    Color(nsColor: nsColor(contrast: settings.increaseContrast))
  }
}

/// The values of the colours the system does not supply. `Theme` hands them
/// to the views.
enum Palette {
  static let card = ThemeColour(light: .init(0xFFFFFF), dark: .init(0x29292B))
  /// The curve and the fan-power axis: fixed, never the accent.
  static let curve = ThemeColour(light: .init(0x00747A), dark: .init(0x4FCDCD))
  /// Text in the curve's colour, darker where Increase Contrast needs it.
  static let axisText = ThemeColour(
    light: curve.light, dark: curve.dark, lightContrast: .init(0x005A60))
  static let curveFill = ThemeColour(
    light: .init(0x00747A, percent: 10), dark: .init(0x4FCDCD, percent: 13))
  /// The outline of an LED of the strip preview that is not lit, of a
  /// colour well and of a review's swatch: 3:1 against the card in light
  /// and in dark, the label colour with Increase Contrast.
  static let ledOutline = ThemeColour(
    light: .init(0x808085), dark: .init(0x8E8E94), isLabelInContrast: true)
  /// The dashed "On device" line.
  static let deviceLine = ThemeColour(
    light: .init(0x808085), dark: .init(0x8E8E94), isLabelInContrast: true)
  static let warning = ThemeColour(light: .init(0x713F00), dark: .init(0xF5C25F))
  static let warningFill = ThemeColour(
    light: .init(0xFEE6AA, percent: 70), dark: .init(0x845A0F, percent: 25))
  static let blocked = ThemeColour(
    light: .init(0xB00C15), dark: .init(0xFF8880), lightContrast: .init(0x8A0A12),
    darkContrast: .init(0xFFB0AA))
  static let blockedFill = ThemeColour(
    light: .init(0xDE3C37, percent: 10), dark: .init(0xDE3C37, percent: 18))
  /// Darker in light under Increase Contrast, for 7:1 on the card.
  static let clear = ThemeColour(
    light: .init(0x00682A), dark: .init(0x6FD087), lightContrast: .init(0x006428))

  /// Under Reduce Transparency a fill is drawn opaque, as it looks over a
  /// card.
  static func curveFill(_ settings: DisplayAccommodations) -> ThemeColour {
    settings.reduceTransparency ? curveFill.opaque(over: card) : curveFill
  }

  /// The theme's fill behind a warning or a block; the other tones have
  /// none of the theme's own.
  static func fill(for tone: Tone, _ settings: DisplayAccommodations) -> ThemeColour? {
    let fill: ThemeColour
    switch tone {
    case .warning: fill = warningFill
    case .blocked: fill = blockedFill
    case .clear, .neutral: return nil
    }
    return settings.reduceTransparency ? fill.opaque(over: card) : fill
  }
}

/// The colours the system does not supply. Text is `.primary`, `.secondary`
/// and `.tertiary`, controls and selection take the system accent. The
/// colours that Increase Contrast changes take the settings.
enum Theme {
  static let card = Palette.card.color()
  static let curve = Palette.curve.color()
  static let warning = Palette.warning.color()

  static func clear(_ settings: DisplayAccommodations) -> Color {
    Palette.clear.color(settings)
  }

  static func blocked(_ settings: DisplayAccommodations) -> Color {
    Palette.blocked.color(settings)
  }

  static func ledOutline(_ settings: DisplayAccommodations) -> Color {
    Palette.ledOutline.color(settings)
  }

  static func axisText(_ settings: DisplayAccommodations) -> Color {
    Palette.axisText.color(settings)
  }

  static func deviceLine(_ settings: DisplayAccommodations) -> Color {
    Palette.deviceLine.color(settings)
  }

  static func curveFill(_ settings: DisplayAccommodations) -> Color {
    Palette.curveFill(settings).color(settings)
  }

  /// The colour of a tone's symbol and of a caption in that tone.
  static func color(for tone: Tone, _ settings: DisplayAccommodations) -> Color {
    switch tone {
    case .clear: clear(settings)
    case .neutral: .secondary
    case .warning: warning
    case .blocked: blocked(settings)
    }
  }

  /// What a surface in `tone` is filled with: the system's control fill for
  /// a neutral one, nothing for a clear one.
  static func fill(for tone: Tone, _ settings: DisplayAccommodations) -> Color? {
    switch tone {
    case .clear: nil
    case .neutral: Color(nsColor: .quaternarySystemFill)
    case .warning, .blocked: Palette.fill(for: tone, settings)?.color(settings)
    }
  }

  /// Under Increase Contrast every tinted surface gains an outline in the
  /// label colour; its fill stays.
  static func outlineWidth(for tone: Tone, _ settings: DisplayAccommodations) -> CGFloat {
    settings.increaseContrast && tone != .clear ? 1 : 0
  }
}

extension View {
  /// The fill of `tone` behind the view, with rounded corners, and the
  /// outline Increase Contrast asks for.
  public func tintedSurface(_ tone: Tone) -> some View {
    modifier(TintedSurface(tone: tone))
  }
}

private struct TintedSurface: ViewModifier {
  let tone: Tone
  @Environment(\.accessibilitySettings) private var settings

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.surfaceRadius)
    let outline = Theme.outlineWidth(for: tone, settings)
    content
      .background {
        if let fill = Theme.fill(for: tone, settings) {
          shape.fill(fill)
        }
      }
      .overlay {
        if outline > 0 {
          shape.strokeBorder(.primary, lineWidth: outline)
        }
      }
  }
}
