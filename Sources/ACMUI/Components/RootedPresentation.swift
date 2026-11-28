import SwiftUI

/// What the content of a popover or a sheet needs from the window that
/// presents it. Presented content is hosted in a window of its own, and
/// that window starts from the system's settings: without these it words
/// its numbers in the system's locale, not the window's.
struct PresentationContext {
  var root: AppRoot
  var locale: Locale
  var settings: DisplayAccommodations
}

extension View {
  /// Gives presented content the root, the locale and the display settings
  /// of its presenter, and the digits of the window.
  func presentationContext(_ context: PresentationContext) -> some View {
    environment(context.root)
      .environment(\.locale, context.locale)
      .environment(\.accessibilitySettings, context.settings)
      .monospacedDigit()
  }

  /// A popover whose content has the root, the locale and the display
  /// settings of this view. Every popover of the app is presented with
  /// this, never with the system's modifier directly. There is no `item:`
  /// form of this or of the sheet, because nothing presents by an item
  /// yet: add one here, with the context, when something does.
  func rootedPopover(
    isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
    arrowEdge: Edge? = nil, @ViewBuilder content: @escaping () -> some View
  ) -> some View {
    modifier(
      RootedPopover(
        isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge,
        popover: content))
  }

  /// A sheet whose content has the root, the locale and the display
  /// settings of this view.
  func rootedSheet(
    isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View
  ) -> some View {
    modifier(RootedSheet(isPresented: isPresented, sheet: content))
  }
}

private struct RootedPopover<Popover: View>: ViewModifier {
  @Binding var isPresented: Bool
  let attachmentAnchor: PopoverAttachmentAnchor
  let arrowEdge: Edge?
  let popover: () -> Popover
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings

  func body(content: Content) -> some View {
    let context = PresentationContext(root: root, locale: locale, settings: settings)
    content.popover(
      isPresented: $isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge
    ) {
      popover().presentationContext(context)
    }
  }
}

private struct RootedSheet<Sheet: View>: ViewModifier {
  @Binding var isPresented: Bool
  let sheet: () -> Sheet
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.accessibilitySettings) private var settings

  func body(content: Content) -> some View {
    let context = PresentationContext(root: root, locale: locale, settings: settings)
    content.sheet(isPresented: $isPresented) {
      sheet().presentationContext(context)
    }
  }
}
