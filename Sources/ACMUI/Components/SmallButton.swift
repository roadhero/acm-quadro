import SwiftUI

/// A compact button with a label, or with a symbol that the label names.
public struct SmallButton: View {
  private let symbol: String?
  private let label: String
  private let help: String?
  private let action: () -> Void

  /// `help` is the help tag of a button drawn as a symbol, where it says
  /// more than the label; without it the label is the tag.
  public init(
    symbol: String? = nil, label: String, help: String? = nil, action: @escaping () -> Void
  ) {
    self.symbol = symbol
    self.label = label
    self.help = help
    self.action = action
  }

  public var body: some View {
    if let symbol {
      Button(action: action) { Image(symbol: symbol) }
        .buttonStyle(SmallButtonStyle(horizontalPadding: 0, hitSquareInLayout: true))
        .help(help ?? label)
        .accessibilityLabel(label)
    } else {
      Button(label, action: action)
        .buttonStyle(SmallButtonStyle(horizontalPadding: 8, hitSquareInLayout: false))
    }
  }
}

private struct SmallButtonStyle: ButtonStyle {
  let horizontalPadding: CGFloat
  let hitSquareInLayout: Bool

  func makeBody(configuration: Configuration) -> some View {
    SmallButtonFace(
      configuration: configuration, horizontalPadding: horizontalPadding,
      hitSquareInLayout: hitSquareInLayout)
  }
}

/// Drawn 18 pt high; clicks are taken in the 24 pt square around it. A
/// symbol stands in that square. A labelled button is laid out at its drawn
/// height, with the square reaching past it, so a 24 pt row with padding
/// stays 24 pt.
private struct SmallButtonFace: View {
  let configuration: ButtonStyleConfiguration
  let horizontalPadding: CGFloat
  let hitSquareInLayout: Bool
  @Environment(\.isEnabled) private var isEnabled

  private static let drawnHeight: CGFloat = 18

  var body: some View {
    configuration.label
      .font(Typography.caption)
      .lineLimit(1)
      .padding(.horizontal, horizontalPadding)
      .frame(minWidth: Self.drawnHeight, minHeight: Self.drawnHeight)
      .background {
        if configuration.isPressed {
          RoundedRectangle(cornerRadius: Metrics.surfaceRadius).fill(.quaternary)
        }
      }
      .tintedSurface(.neutral)
      .opacity(isEnabled ? 1 : 0.4)
      .frame(minWidth: Metrics.hitArea, minHeight: Metrics.hitArea)
      .contentShape(Rectangle())
      .padding(.vertical, hitSquareInLayout ? 0 : (Self.drawnHeight - Metrics.hitArea) / 2)
  }
}
