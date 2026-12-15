import SwiftUI

/// The notice before the first write to hardware (`FirstWriteNoticeCopy`),
/// in the place of the review it follows. Cancel is the default and has
/// Return; Escape is the sheet's own dismissal, which is the same Cancel.
/// The confirming button has the key of a warned review, ⌥⌘↩, so that
/// Return alone cannot write.
struct FirstWriteNoticeSheet: View {
  let serial: String
  @Environment(AppRoot.self) private var root

  /// Which device the notice is about, said only among several: as the
  /// alerts name one, its label, with the serial where another device
  /// carries the same label.
  static func deviceLine(_ facts: DeviceFacts) -> String? {
    facts.listedDevices > 1 ? FailureCopy.name(of: facts) : nil
  }

  /// Whether the notice stands for a write that changes the lighting: the
  /// write of the review it is in front of, on the device as last read.
  /// The line on the lighting is shown then, and only then.
  @MainActor static func standsForLighting(_ sheet: SheetRoute?, in root: AppRoot) -> Bool {
    guard case .firstWriteNotice(let serial, let kind) = sheet,
      let device = root.model.device(serial: serial)
    else { return false }
    return root.flows.changesLighting(kind, on: device)
  }

  var body: some View {
    FirstWriteNoticeBody(
      device: root.model.device(serial: serial).flatMap {
        Self.deviceLine(DeviceFacts($0, in: root))
      },
      standsForLighting: Self.standsForLighting(root.window.sheet, in: root),
      cancel: { root.flows.cancelFirstWriteNotice() },
      confirm: { Task { await root.flows.acceptFirstWriteNotice() } })
  }
}

/// The notice as drawn.
struct FirstWriteNoticeBody: View {
  /// The line above the title that says which device; `nil` for none.
  var device: String?
  /// The write changes the lighting: `FirstWriteNoticeCopy.lightingFirst`
  /// is read first, before the paragraphs.
  var standsForLighting = false
  /// Where the notice counts itself in while it is on screen: the
  /// application's filter, unless another is given.
  var heldReturns: HeldReturnFilter?
  let cancel: () -> Void
  let confirm: () -> Void
  /// Cancel is the default, as in a review that warns.
  static let cancelKey = ReviewKeys.cancel(cancelIsDefault: true)
  static let confirmKey = ReviewKeys.confirm(cancelIsDefault: true)
  @FocusState private var cancelHasFocus: Bool

  /// What is read under the title: the paragraphs, after the line on the
  /// lighting when the notice stands for a write that changes it.
  nonisolated static func paragraphs(_ standsForLighting: Bool) -> [String] {
    (standsForLighting ? [FirstWriteNoticeCopy.lightingFirst] : [])
      + FirstWriteNoticeCopy.paragraphs
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        Image(symbol: Symbols.warning)
          .font(.system(size: 18))
          .foregroundStyle(Theme.warning)
          .frame(width: 24, height: 24)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 8) {
          if let device {
            Text(device)
              .font(Typography.secondary)
              .foregroundStyle(.secondary)
          }
          Text(FirstWriteNoticeCopy.title)
            .font(Typography.title)
            .accessibilityAddTraits(.isHeader)
          ForEach(Array(Self.paragraphs(standsForLighting).enumerated()), id: \.offset) {
            _, paragraph in
            Text(paragraph)
              .font(Typography.secondary)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      HStack(spacing: Metrics.gap) {
        Spacer(minLength: 0)
        Button(FirstWriteNoticeCopy.cancel, action: cancel)
          .keyboardShortcut(Self.cancelKey)
          .focused($cancelHasFocus)
        Button(FirstWriteNoticeCopy.confirm, action: confirm)
          .keyboardShortcut(Self.confirmKey)
          .help(ReviewKeys.confirmHelp(cancelIsDefault: true) ?? "")
      }
      .padding(.top, 16)
    }
    .padding(.horizontal, 24)
    .padding(.top, 20)
    .padding(.bottom, 16)
    // As wide as the review it stands in front of.
    .frame(width: Metrics.reviewSheet)
    .defaultFocus($cancelHasFocus, true)
    // The key that confirmed the review is this sheet's confirming key
    // too, and is still down when it appears: its repeats press nothing.
    .onAppear { (heldReturns ?? .shared).reviewAppeared() }
    .onDisappear { (heldReturns ?? .shared).reviewDisappeared() }
  }
}
