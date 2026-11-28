import SwiftUI

/// What was not entered into a name field, to be hung under that field.
struct FieldCallout: Equatable {
  var sentence: String
  /// The field's bounds.
  var anchor: Anchor<CGRect>
}

/// The callouts of the name fields below a view.
struct FieldCalloutKey: PreferenceKey {
  static var defaultValue: [FieldCallout] { [] }

  static func reduce(value: inout [FieldCallout], nextValue: () -> [FieldCallout]) {
    value.append(contentsOf: nextValue())
  }
}

extension EnvironmentValues {
  /// Whether a view above draws the callouts of the name fields
  /// (`View.fieldCalloutHost()`). Without one a field draws its own, in place.
  @Entry var hasFieldCalloutHost = false
}

extension View {
  /// Draws, over this view, what was not entered into the name fields
  /// inside it (`PopoverRoute.nameError`), under the field it is about.
  ///
  /// A callout reaches over what stands below its field. Drawn by the field
  /// itself it lies under every view that comes after the field's own
  /// container, so its page would have to raise that container. Drawn here
  /// it lies over all of this view, and no page needs a z-index for it.
  ///
  /// Install it once on the view that holds a window's pages, and on a
  /// sheet that has a name field: a sheet is a view tree of its own. Not on
  /// a view inside another host, or both draw the callout. The callout takes
  /// no clicks and is clipped where this view is.
  public func fieldCalloutHost() -> some View {
    modifier(FieldCalloutHost())
  }
}

private struct FieldCalloutHost: ViewModifier {
  func body(content: Content) -> some View {
    content
      .environment(\.hasFieldCalloutHost, true)
      .overlayPreferenceValue(FieldCalloutKey.self) { callouts in
        GeometryReader { proxy in
          ForEach(Array(callouts.enumerated()), id: \.offset) { _, callout in
            let field = proxy[callout.anchor]
            NameRefusal(sentence: callout.sentence)
              .offset(x: field.minX, y: field.maxY + NameRefusal.gap)
          }
        }
        .allowsHitTesting(false)
      }
  }
}

/// What was not entered into a name field, hung under the field. It is
/// drawn in the window, so the field keeps the keyboard while it shows.
struct NameRefusal: View {
  let sentence: String
  @Environment(\.accessibilitySettings) private var settings

  /// Between the field and the callout.
  nonisolated static let gap: CGFloat = 6

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Metrics.cardRadius)
    HStack(alignment: .top, spacing: Metrics.gap) {
      ToneSymbol(tone: .blocked)
      Text(sentence)
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(Typography.secondary)
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .frame(width: Metrics.nameErrorPopover, alignment: .leading)
    .background(Theme.card, in: shape)
    .overlay { shape.strokeBorder(Theme.blocked(settings), lineWidth: 1) }
    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    .fixedSize()
    .allowsHitTesting(false)
  }
}
