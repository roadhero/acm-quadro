import SwiftUI

/// The SF Symbols the app draws.
enum Symbols {
  static let undo = "arrow.uturn.backward"
  static let redo = "arrow.uturn.forward"
  static let popUp = "chevron.up.chevron.down"
  static let clear = "checkmark"
  static let warning = "exclamationmark.triangle.fill"
  static let blocked = "xmark.octagon.fill"
  static let fan = "fan"
  static let sensor = "thermometer.medium"
  static let lighting = "light.strip.2"
  static let device = "cpu"
  static let unproven = "circle.dashed"
  static let ring = "circle"
  static let dot = "circle.fill"
  static let moveUp = "arrow.up"
  static let moveDown = "arrow.down"
  static let play = "play.fill"
  static let pause = "pause.fill"
  static let add = "plus"
  static let remove = "minus"

  /// A tone has a shape of its own as well as a colour, so the two never
  /// have to be told apart by colour alone.
  static func symbol(for tone: Tone) -> String {
    switch tone {
    case .clear: clear
    case .neutral: ring
    case .warning: warning
    case .blocked: blocked
    }
  }
}

extension Image {
  /// One of `Symbols`. Views outside `Components/` and `Theme/` draw a
  /// symbol through this, never by a system name of their own.
  init(symbol: String) {
    self.init(systemName: symbol)
  }
}

/// The symbol of a tone in the tone's colour. Decorative: the text beside
/// it says what it stands for.
struct ToneSymbol: View {
  let tone: Tone
  @Environment(\.accessibilitySettings) private var settings

  var body: some View {
    Image(symbol: Symbols.symbol(for: tone))
      .foregroundStyle(Theme.color(for: tone, settings))
      .accessibilityHidden(true)
  }
}
