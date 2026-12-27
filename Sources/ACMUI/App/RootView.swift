import Combine
import QuadroAppCore
import SwiftUI

/// The window's content: sidebar, header, page and the presentations over them.
public struct RootView: View {
  /// The smallest frame of the design, in points.
  nonisolated static let minimumSize = CGSize(width: 1000, height: 720)
  /// The window as it first opens: the whole curve card is in view, with
  /// the row of the source above it and the firmware banner too.
  public nonisolated static let defaultSize = CGSize(width: 1180, height: 840)

  private let root: AppRoot
  private let stagedAccommodations: DisplayAccommodations?

  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Whether the sidebar shows; the header makes room for the window's
  /// buttons while it does not.
  @State private var columnVisibility = NavigationSplitViewVisibility.all
  /// The height of the window's hidden title bar, which the content lies
  /// under: the top of its safe area. Zero outside a window.
  @State private var titleBar: CGFloat = 0
  /// Whether it is settled where the keyboard starts in this window: the
  /// sidebar was given it, or a control was asked for.
  @State private var hasSettledFocus = false
  /// Counts the times the sidebar is asked to take the keyboard.
  @State private var sidebarFocusRequests = 0
  @Environment(\.controlActiveState) private var controlActiveState

  /// `accommodations` replaces the system's display settings for a staged
  /// frame; `nil` follows the system.
  public init(root: AppRoot, accommodations: DisplayAccommodations? = nil) {
    self.root = root
    self.stagedAccommodations = accommodations
  }

  public var body: some View {
    NavigationSplitView(columnVisibility: $columnVisibility) {
      // The order is the one that was found to work: the width last, or
      // the column comes out narrower.
      Sidebar(devices: root.model.devices, focusRequests: sidebarFocusRequests)
        .toolbar(removing: .sidebarToggle)
        .navigationSplitViewColumnWidth(
          min: Metrics.sidebar, ideal: Metrics.sidebar, max: Metrics.sidebar)
    } detail: {
      let shown = Self.shown(root.window.route, among: root.model.devices)
      VStack(spacing: 0) {
        HeaderBar(
          device: shown, page: shown == nil ? nil : root.window.route?.page,
          isSidebarCollapsed: columnVisibility == .detailOnly)
        PageHost(device: shown, page: shown == nil ? nil : root.window.route?.page)
      }
      // Once, around the header and the page: a name's refusal hangs from
      // the header's field over the page.
      .fieldCalloutHost()
      .background(Color(nsColor: .windowBackgroundColor))
      // The header starts at the window's top edge, beside the sidebar.
      .ignoresSafeArea(.container, edges: .top)
    }
    // The keyboard starts in the sidebar, the first stop of the window,
    // every time it opens. Showing a page leaves it where it is; a control
    // that is asked for by `WindowState.pendingFocus` takes it, and when
    // one was asked for before the window was ready, the sidebar does not
    // take it back.
    .onChange(of: controlActiveState, initial: true) { _, state in
      guard Self.focusesSidebar(
        isKey: state == .key, isSettled: hasSettledFocus,
        isAsked: root.window.pendingFocus != nil)
      else { return }
      hasSettledFocus = true
      sidebarFocusRequests += 1
    }
    .onChange(of: root.window.pendingFocus, initial: true) { _, target in
      if target != nil { hasSettledFocus = true }
    }
    .background {
      ForEach(root.model.devices) { device in
        DeviceWatcher(device: device)
      }
    }
    // Closing the only window quits the app, so it asks what quitting asks.
    .background {
      WindowCloseGuard { QuitGuard.mayQuit(root) }
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
    .rootedSheet(isPresented: isPresentingSheet) {
      sheet
    }
    .modifier(FlowAlerts())
    .monospacedDigit()
    .frame(
      minWidth: Self.minimumSize.width, maxWidth: .infinity,
      minHeight: Self.minimumContentHeight(titleBar: titleBar), maxHeight: .infinity
    )
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.safeAreaInsets.top
    } action: { inset in
      titleBar = inset
    }
    .environment(root)
    // The locale the flows word their sentences in: the system's, and in a
    // demo the one its frames are written in.
    .environment(\.locale, root.environment.locale)
    .environment(
      \.accessibilitySettings,
      Self.accommodations(
        contrast: contrast, differentiate: differentiate,
        reduceTransparency: reduceTransparency, reduceMotion: reduceMotion,
        override: stagedAccommodations)
    )
    // The window follows the devices the app lists: the first one's first
    // page when there is nothing to show, nothing of a device that is gone.
    .onChange(of: root.model.devices.map(\.id), initial: true) { _, serials in
      root.window.reconcile(with: serials)
      root.flows.devicesChanged(to: serials)
      root.history.forget(allBut: serials)
    }
    .modifier(DayFollower(root: root))
    .task { await root.model.run() }
  }

  /// Whether the sidebar is given the keyboard now: once, when the window
  /// first becomes the key window, unless a control is or was asked for
  /// (`WindowState.pendingFocus`), which then has it.
  nonisolated static func focusesSidebar(isKey: Bool, isSettled: Bool, isAsked: Bool) -> Bool {
    isKey && !isSettled && !isAsked
  }

  /// The device whose page the window shows; `nil` with no route, and for
  /// a route to a device the app no longer lists.
  static func shown(_ route: Route?, among devices: [DeviceModel]) -> DeviceModel? {
    guard let route else { return nil }
    return devices.first { $0.id == route.serial }
  }

  // MARK: - Sheets

  /// What a sheet's own dismissal, by Escape, does to its route.
  enum SheetDismissal: Equatable { case cancelReview, cancelNotice, close, closeWritten, stay }

  /// A review is cancelled through the flows, which forget what it showed.
  /// A write that is running is not left by closing its sheet: the sheet
  /// goes when the flows take its route away. Once the write is written
  /// and verified, which is when the flows' last write names its device
  /// (`writtenSerial`), Escape closes its sheet as Done does.
  nonisolated static func dismissal(of sheet: SheetRoute?, writtenSerial: String? = nil)
    -> SheetDismissal
  {
    switch sheet {
    case .review: .cancelReview
    // Back to the review, with nothing sent: as its Cancel.
    case .firstWriteNotice: .cancelNotice
    case .writing(let serial, _): serial == writtenSerial ? .closeWritten : .stay
    case .savePreset, .renamePreset, .deletePreset, .saveLightPreset, .renameLightPreset,
      .deleteLightPreset, nil:
      .close
    }
  }

  private var isPresentingSheet: Binding<Bool> {
    Binding(
      get: { root.window.sheet != nil },
      set: { isPresented in
        guard !isPresented else { return }
        switch Self.dismissal(
          of: root.window.sheet, writtenSerial: root.flows.written?.serial)
        {
        case .cancelReview: root.flows.cancelReview()
        case .cancelNotice: root.flows.cancelFirstWriteNotice()
        case .closeWritten:
          if case .writing(let serial, let plan) = root.window.sheet {
            WriteSheetContent.close(serial, plan, in: root.window)
          }
        // Only a preset sheet is closed this way: as its Cancel closes it.
        case .close: PresetActions(root: root).cancel()
        case .stay: break
        }
      })
  }

  @ViewBuilder private var sheet: some View {
    switch root.window.sheet {
    case .review(let serial, let kind):
      ReviewSheet(serial: serial, kind: kind)
    case .writing(let serial, let plan):
      WriteSheet(serial: serial, plan: plan)
    case .firstWriteNotice(let serial, _, _):
      FirstWriteNoticeSheet(serial: serial)
    case .savePreset, .renamePreset, .deletePreset:
      if let route = root.window.sheet { PresetSheets(route: route) }
    case .saveLightPreset, .renameLightPreset, .deleteLightPreset:
      if let route = root.window.sheet { LightPresetSheets(route: route) }
    case nil:
      EmptyView()
    }
  }

  /// The least height to ask for so that the window, title bar included,
  /// can be as small as the smallest frame and no smaller. The system adds
  /// the title bar's height to what the content asks for.
  nonisolated static func minimumContentHeight(titleBar: CGFloat) -> CGFloat {
    minimumSize.height - min(max(titleBar, 0), minimumSize.height)
  }

  /// The display settings the views follow: the staged ones when there are
  /// any, whole, and the system's otherwise.
  nonisolated static func accommodations(
    contrast: ColorSchemeContrast, differentiate: Bool, reduceTransparency: Bool,
    reduceMotion: Bool, override: DisplayAccommodations?
  ) -> DisplayAccommodations {
    override
      ?? DisplayAccommodations(
        increaseContrast: contrast == .increased, differentiate: differentiate,
        reduceTransparency: reduceTransparency, reduceMotion: reduceMotion)
  }
}

/// Tells the app root when the system says the calendar day has changed.
/// At midnight nothing else changes, and a view that shows a time without
/// its date because it was today's would go on showing it so.
struct DayFollower: ViewModifier {
  let root: AppRoot
  /// Where the system posts; a test listens on a centre of its own, which
  /// no other test posts to.
  var center = NotificationCenter.default

  /// The day, and the time zone it is the day of: the live environment's
  /// zone follows the system's, so after a change of zone a time on show
  /// and "today" are both stale.
  static let notifications: [Notification.Name] = [
    .NSCalendarDayChanged, .NSSystemTimeZoneDidChange,
  ]

  func body(content: Content) -> some View {
    // On the main run loop: the system may post from elsewhere, and the
    // root is the main actor's.
    let changes = Publishers.MergeMany(
      Self.notifications.map { center.publisher(for: $0) }
    ).receive(on: RunLoop.main)
    return content.onReceive(changes) { _ in root.dayChanged() }
  }
}
