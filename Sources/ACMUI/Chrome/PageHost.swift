import QuadroAppCore
import SwiftUI

extension EnvironmentValues {
  /// Whether the page takes no input for now: its device is away, or a
  /// write is running. A page applies it to what its scroll view holds,
  /// not to the scroll view, so a paused page can still be scrolled.
  @Entry var isPagePaused = false
}

/// What stands below the header.
struct PageHostModel: Equatable {
  enum Content: Equatable {
    /// No device whose settings were read: nothing to show a page of.
    case empty(EmptyStateModel)
    case page(Page)
  }

  var content: Content
  /// The warning about the device's firmware, above every page of it and
  /// above a device that could not be read after its firmware was; `nil`
  /// for a firmware the protocol was confirmed on, and for a device that
  /// was never read.
  var banner: String?
  /// The page's settings take no input: the device is away, or a write is
  /// running. The page is drawn as it is: its controls that are disabled
  /// look so by the system's own means, and only what is stale is dimmed,
  /// by the views that show it.
  var isPaused: Bool
  /// The row of a save that was not confirmed, above every page of the
  /// device and, without its buttons, above a device that could not be
  /// read; `nil` for none.
  var saveNotConfirmed: StatusRowModel? = nil
  /// That the devices are simulated, above everything the window can show
  /// below its header; `nil` on hardware.
  var demoBanner: String? = nil
  /// Whether that banner, and the empty window under it, offer to open
  /// the app on real devices (`UIEnvironment.offersHardware`).
  var offersHardware = false
  /// While a serial is listed more than once: which, and what the app
  /// does about it (`WayOutCopy.repeatedSerial`).
  var repeatedSerialBanner: String? = nil
  /// That devices are read and sent nothing, above everything the window
  /// can show below its header; `nil` unless the app was started read-only.
  var readOnlyBanner: String? = nil
  /// Why the buttons of the save row cannot be pressed: the app was
  /// started read-only. `nil` while they can.
  /// And while the device is read again with its page on show, the reason
  /// the header's Write has: no review opens until the read has ended.
  var saveActionsRefusal: String? {
    readOnlyBanner ?? (isReadAgain ? DeviceStateCopy.tag(DeviceStateCopy.beingReadAgain) : nil)
  }
  /// The device is being read again with its page on show.
  var isReadAgain = false

  /// `page` is the one the window shows and `device` its device;
  /// `hasContent` is whether its draft holds settings and `isLocked`
  /// whether that draft takes no edits. `isSimulated` is the launch's
  /// (`UIEnvironment.isSimulated`), and `isReadOnly` whether the app was
  /// started read-only (`AppModel.isReadOnly`). `offersHardware` is the
  /// launch's too, and counts only on a simulated one.
  static func make(
    page: Page?, device: DeviceFacts?, hasContent: Bool, isLocked: Bool, isSimulated: Bool = false,
    isReadOnly: Bool = false, repeatedSerials: [String] = [], locale: Locale = .autoupdatingCurrent,
    timeZone: TimeZone = .autoupdatingCurrent, offersHardware: Bool = false
  ) -> PageHostModel {
    var model = content(
      page: page, device: device, hasContent: hasContent, isLocked: isLocked, locale: locale,
      timeZone: timeZone)
    model.offersHardware = isSimulated && offersHardware
    // With no device at all, the empty window offers it as well.
    if model.offersHardware, model.content == .empty(.connect) {
      var connect = EmptyStateModel.connect
      connect.offersHardware = true
      model.content = .empty(connect)
    }
    // Whatever stands below it: a page, a device being read, one that could
    // not be read, or no device at all.
    model.demoBanner = isSimulated ? DemoCopy.banner : nil
    model.repeatedSerialBanner =
      repeatedSerials.isEmpty ? nil : WayOutCopy.repeatedSerial(repeatedSerials)
    // Of the launch, so also with no device listed, and of the device
    // whatever state it is in: read, being read, away or unreadable.
    model.readOnlyBanner =
      isReadOnly || device?.isReadOnly == true ? ReadOnlyCopy.banner : nil
    if case .page = model.content {
      model.isReadAgain = device?.state == .connecting || device?.isReadingAgain == true
    }
    return model
  }

  private static func content(
    page: Page?, device: DeviceFacts?, hasContent: Bool, isLocked: Bool, locale: Locale,
    timeZone: TimeZone
  ) -> PageHostModel {
    if let empty = EmptyStateModel.make(device: device, hasContent: hasContent) {
      // A read that failed takes back nothing that was known before it: the
      // firmware of an earlier read, and a save that was not confirmed.
      guard let device, case .unreadable = device.state else {
        return PageHostModel(content: .empty(empty), banner: nil, isPaused: false)
      }
      // The row's buttons lead to a review, and none opens for a device
      // that could not be read: it says what is so and offers nothing.
      var row = StatusRowModel.deviceRow(device, locale: locale, timeZone: timeZone)
      row?.actions = []
      return PageHostModel(
        content: .empty(empty),
        banner: device.firmwareUnverified ? ReviewModel.firmwareWarning(device.firmware) : nil,
        isPaused: false, saveNotConfirmed: row)
    }
    guard let page, let device else {
      return PageHostModel(content: .empty(.connect), banner: nil, isPaused: false)
    }
    return PageHostModel(
      content: .page(page),
      banner: device.firmwareUnverified ? ReviewModel.firmwareWarning(device.firmware) : nil,
      isPaused: isLocked || !device.isAttached || device.state == .offline,
      // About a restore that was not finished when there is one, else
      // about a save that was not confirmed.
      saveNotConfirmed: StatusRowModel.deviceRow(device, locale: locale, timeZone: timeZone))
  }

  /// What the button that lists the page's other issues is called: "And 2
  /// more on this page."
  static func spokenMore(_ count: Int) -> String {
    "And \(count) more on this page."
  }

  /// The title of a button of the "Save not confirmed" row; `nil` for an
  /// action the row does not offer.
  static func title(of action: AlertAction) -> String? {
    switch action {
    case .writeAgain: "Write Again…"
    case .restoreAutomaticBackup: "Restore Backup…"
    case .dismiss, .reviewChanges, .showBackupFolder, .continueToReview, .deleteBackup, .quit,
      .openOnHardware:
      nil
    }
  }
}

/// Everything below the header: the firmware warning, the rows about the
/// device and the page, then the page of the current route or, with no
/// device that was read, the empty state. A device that could not be read
/// keeps the rows about the device above its empty state.
struct PageHost: View {
  private let device: DeviceModel?
  private let page: Page?
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(device: DeviceModel?, page: Page?) {
    self.device = device
    self.page = page
  }

  var body: some View {
    // With what the flows know of a failed write: the row about an
    // unconfirmed save says of the device what the alert said.
    let facts = device.map { DeviceFacts($0, in: root) }
    let model = PageHostModel.make(
      page: page, device: facts, hasContent: device?.draft.content != nil,
      isLocked: device?.draft.isLocked ?? false, isSimulated: root.environment.isSimulated,
      isReadOnly: root.model.isReadOnly,
      repeatedSerials: root.model.serialsListedMoreThanOnce, locale: locale,
      timeZone: root.environment.timeZone, offersHardware: root.environment.offersHardware)
    switch model.content {
    case .empty(let empty):
      VStack(spacing: 0) {
        if model.demoBanner != nil || model.readOnlyBanner != nil || model.banner != nil
          || model.repeatedSerialBanner != nil
          || model.saveNotConfirmed != nil
        {
          VStack(spacing: Metrics.stickyRowGap) {
            deviceRows(model, device: device)
          }
          .padding(.horizontal, Metrics.pagePadding)
        }
        EmptyState(model: empty, isHardwareOfferPaused: !root.flows.canOpenOnHardware) {
          guard let device else { return }
          Task { await device.reload() }
        } openOnHardware: { readOnly in
          root.flows.requestOpenOnHardware(readOnly: readOnly)
        }
      }
    case .page(let page):
      if let device, let facts {
        VStack(spacing: 0) {
          VStack(spacing: Metrics.stickyRowGap) {
            deviceRows(model, device: device)
            statusRow(
              StatusRowModel.make(
                page: page, device: facts, issues: device.draft.issues,
                content: device.draft.content, notice: root.window.notice, live: device.live,
                locale: locale, timeZone: root.environment.timeZone,
                deviceContent: device.draft.device),
              device: device)
          }
          .padding(.horizontal, Metrics.pagePadding)
          // A page that draws nothing still takes the room below the rows.
          ZStack(alignment: .topLeading) {
            Color.clear
            pageView(page, device: device)
          }
          // Each page pauses what its scroll view holds, which goes on
          // scrolling. The page is not dimmed as a whole: parts of it take
          // input while the device is away, and would look as if they did not.
          .environment(\.isPagePaused, model.isPaused)
        }
      }
    }
  }

  @ViewBuilder private func pageView(_ page: Page, device: DeviceModel) -> some View {
    switch page {
    case .fan(let fan): FanPage(fan: fan, device: device)
    case .sensors: SensorsPage(device: device)
    case .lighting: LightingPage(device: device)
    case .device: DevicePage(device: device)
    }
  }

  /// The rows about the device, the same in the same place on every page
  /// and above a device that could not be read: that it is simulated, that
  /// it is read-only, the firmware warning, then the save that was not
  /// confirmed. The one row about the page follows them on a page. Nothing
  /// dismisses the banners.
  @ViewBuilder private func deviceRows(_ model: PageHostModel, device: DeviceModel?) -> some View {
    if let demo = model.demoBanner {
      Banner(tone: .neutral, text: demo) {
        if model.offersHardware {
          // Each asks first, in an alert. Neither is taken under a sheet
          // or a write, where this app could not quit once the other is
          // open.
          Group {
            SmallButton(label: DemoCopy.openOnHardware) {
              root.flows.requestOpenOnHardware(readOnly: false)
            }
            SmallButton(label: DemoCopy.openReadOnly) {
              root.flows.requestOpenOnHardware(readOnly: true)
            }
          }
          .disabled(!root.flows.canOpenOnHardware)
        }
      }
    }
    if let readOnly = model.readOnlyBanner {
      Banner(tone: .neutral, text: readOnly)
    }
    if let repeated = model.repeatedSerialBanner {
      Banner(text: repeated)
    }
    if let banner = model.banner {
      Banner(text: banner)
    }
    if let device, let row = model.saveNotConfirmed {
      StatusRow(tone: row.tone, head: row.head, text: row.text) {
        ForEach(Array(row.actions.enumerated()), id: \.offset) { _, action in
          if let title = PageHostModel.title(of: action) {
            SmallButton(label: title) {
              Task { await root.flows.resolve(action, on: device) }
            }
            // Both lead to a review, and none opens read-only.
            .disabled(model.saveActionsRefusal != nil)
            .help(model.saveActionsRefusal ?? "")
          }
        }
      }
    }
  }

  private func statusRow(_ row: StatusRowModel, device: DeviceModel) -> some View {
    HStack(spacing: Metrics.gap) {
      StatusRow(tone: row.tone, head: row.head, text: row.text) {
        if let target = row.showTarget {
          SmallButton(label: "Show") {
            root.window.reveal(target)
          }
        }
        if let more = row.moreText {
          SmallButton(label: more) {
            root.window.popover = .issues
          }
          // The row's sentence is one element and says itself. That there
          // are more is said here, whole, by the button that lists them.
          .accessibilityLabel(PageHostModel.spokenMore(row.moreCount))
          .rootedPopover(isPresented: isPresentingIssues, arrowEdge: .bottom) {
            IssuesPopover(device: device)
          }
        }
      }
      // With one issue left the row says all there is, and the button
      // that held the list is gone.
      .onChange(of: row.moreCount) { _, more in
        if more == 0, root.window.popover == .issues { root.window.popover = nil }
      }
      // A block on another page stands at the end of the row, at its own
      // width: the row's sentence wraps before this is cut short.
      if let other = row.otherPage {
        HStack(spacing: Metrics.gap) {
          ToneSymbol(tone: .blocked)
          Text(other.text)
          SmallButton(label: other.button) {
            root.window.show(other.page)
          }
        }
        .font(Typography.secondary)
        .fixedSize()
        .padding(.trailing, 12)
      }
    }
  }

  private var isPresentingIssues: Binding<Bool> {
    Binding(
      get: { root.window.popover == .issues },
      set: { isPresented in
        if !isPresented, root.window.popover == .issues { root.window.popover = nil }
      })
  }
}
