import AppKit
import QuadroAppCore
import SwiftUI

/// The devices and their pages.
struct Sidebar: View {
  nonisolated static let heading = "Devices"
  nonisolated static let noDevice = "No QUADRO connected"

  /// In the order they were first connected.
  private let devices: [DeviceModel]
  @Environment(AppRoot.self) private var root

  /// Each time this counts up, the list takes the keyboard.
  private let focusRequests: Int

  init(devices: [DeviceModel], focusRequests: Int = 0) {
    self.devices = devices
    self.focusRequests = focusRequests
  }

  /// The row that is selected: the window's page, when the sidebar offers
  /// it. A device that cannot be read, or is being read for the first
  /// time, offers none of its pages, so nothing is selected while the
  /// window is on it.
  nonisolated static func selection(_ route: Route?, in devices: [SidebarModel]) -> Route? {
    guard let route,
      let device = devices.first(where: { $0.serial == route.serial }),
      device.rows.contains(where: { $0.page == route.page && $0.isEnabled })
    else { return nil }
    return route
  }

  /// The colour of a fan's name, the serial and the state. By name: the
  /// style that follows the surroundings is drawn through the sidebar's
  /// material, and in dark it comes out dimmer than the label colour it
  /// stands for.
  static let secondaryText = Color(nsColor: .secondaryLabelColor)

  nonisolated static func symbol(for page: Page) -> String {
    switch page {
    case .fan: Symbols.fan
    case .sensors: Symbols.sensor
    case .lighting: Symbols.lighting
    case .device: Symbols.device
    }
  }

  var body: some View {
    let models = devices.map { device in
      SidebarModel.make(
        device: DeviceFacts(device, in: root.model), content: device.draft.content,
        changes: device.draft.changes, issues: device.draft.issues)
    }
    let selected = Self.selection(root.window.route, in: models)
    List(selection: selection(in: models)) {
      Section(Self.heading) {
        if models.isEmpty {
          Text(Self.noDevice)
            .font(Typography.secondary)
            .foregroundStyle(.secondary)
        }
        ForEach(models, id: \.serial) { model in
          DisclosureGroup(isExpanded: isExpanded(model.serial)) {
            ForEach(model.rows) { row in
              let route = Route(serial: model.serial, page: row.page)
              SidebarPageRow(row: row, isSelected: route == selected)
                .tag(route)
                .disabled(!row.isEnabled)
                .selectionDisabled(!row.isEnabled)
            }
          } label: {
            SidebarDeviceLabel(model: model, isSimulated: root.environment.isSimulated)
              .contextMenu { removal(of: model.serial) }
          }
        }
      }
    }
    .listStyle(.sidebar)
    .environment(\.defaultMinListRowHeight, Metrics.sidebarRow)
    .background(SidebarKeyboard(requests: focusRequests))
  }

  /// The one item of a device's menu. It can be chosen exactly when the
  /// model has no reason against forgetting the device, and says the
  /// reason otherwise.
  @ViewBuilder private func removal(of serial: String) -> some View {
    if let device = root.model.device(serial: serial) {
      let refusal = root.model.forgetRefusal(for: device)
      let keepsText = Self.keepsUnenteredText(of: device, in: root.window)
      let keepsLabel = Self.keepsRefusedLabel(of: device, in: root.window)
      Button(SidebarRemoval.title) { Self.remove(device, in: root) }
        .disabled(refusal != nil || keepsText || keepsLabel)
        .help(
          SidebarRemoval.help(
            for: refusal, keepsUnenteredText: keepsText, keepsRefusedLabel: keepsLabel))
    }
  }

  /// Whether a field of the page of `device`, which the window shows,
  /// holds typed text that is not entered. For a device that is away that
  /// is text the field could not enter and keeps.
  static func keepsUnenteredText(of device: DeviceModel, in window: WindowState) -> Bool {
    // Both: the first is what a view is drawn anew for, the second is
    // asked of the field this moment.
    (window.hasPendingEdit || window.hasTypedText) && window.route?.serial == device.id
  }

  /// Whether the label field of the Device page of `device`, which the
  /// window shows, holds a label that was refused and never stored.
  static func keepsRefusedLabel(of device: DeviceModel, in window: WindowState) -> Bool {
    window.keepsRefusedText && window.route?.serial == device.id
  }

  /// Drops `device` from the list. Nothing is asked: nothing is lost. The
  /// model decides again, now: a device that came back, or was written,
  /// since the menu opened stays, and the status row says why.
  ///
  /// What is being typed is entered first. Text a field of this device
  /// could not enter, because the device is away, is kept by that field
  /// and would go with the device: the device stays, and the field's own
  /// refusal, which the status row shows, says what holds it. The item
  /// cannot be chosen in that state; this is for text typed since the
  /// menu opened.
  ///
  /// A label that was refused and is still in its field on the Device
  /// page was never stored and would go with the device too: the device
  /// stays, and the status row says so (`SidebarRemoval.refusedLabel`).
  static func remove(_ device: DeviceModel, in root: AppRoot) {
    // Before anything is entered: entering the label again would say only
    // why it was refused.
    if keepsRefusedLabel(of: device, in: root.window) {
      root.window.notice = .refused(SidebarRemoval.refusedLabel)
      return
    }
    root.window.commitPendingEdit()
    if keepsUnenteredText(of: device, in: root.window) { return }
    // A label typed since the menu opened, and refused just now: its field
    // says why.
    if keepsRefusedLabel(of: device, in: root.window) { return }
    switch root.model.forget(device) {
    case nil:
      // The view follows the list; told here too, so nothing of the device
      // is left for as long as that takes.
      let listed = root.model.devices.map(\.id)
      root.window.reconcile(with: listed)
      root.flows.devicesChanged(to: listed)
    case let refusal?:
      root.window.notice = .refused(SidebarRemoval.sentence(for: refusal))
    }
  }

  /// Choosing a row goes through the window, which first enters what is
  /// being typed and stays where it is when that is refused.
  private func selection(in models: [SidebarModel]) -> Binding<Route?> {
    Binding(
      get: { Self.selection(root.window.route, in: models) },
      set: { route in
        guard let route, route != root.window.route else { return }
        root.window.show(route.page, on: route.serial)
      })
  }

  private func isExpanded(_ serial: String) -> Binding<Bool> {
    Binding(
      get: { root.window.expanded.contains(serial) },
      set: { isExpanded in
        if isExpanded {
          root.window.expanded.insert(serial)
        } else {
          root.window.expanded.remove(serial)
        }
      })
  }
}

/// A device: its label, its serial and one word on its state. A simulated
/// device carries "Demo" beside its label, which gives way to it.
struct SidebarDeviceLabel: View {
  let model: SidebarModel
  var isSimulated = false
  @Environment(\.accessibilitySettings) private var settings

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text(model.title)
          .fontWeight(.semibold)
          .lineLimit(1)
        if isSimulated {
          Spacer(minLength: Metrics.gap)
          Text(DemoCopy.tag)
            .font(Typography.caption.weight(.semibold))
            .padding(.horizontal, 5)
            .overlay {
              Capsule().strokeBorder(Sidebar.secondaryText, lineWidth: 1)
            }
            .foregroundStyle(Sidebar.secondaryText)
            .fixedSize()
        }
      }
      HStack(spacing: Metrics.gap) {
        Text(model.serial)
          .font(Typography.serial)
          .foregroundStyle(Sidebar.secondaryText)
          .fixedSize()
        Spacer(minLength: 0)
        Text(model.status)
          .font(Typography.caption)
          .foregroundStyle(
            model.statusTone == .blocked ? Theme.blocked(settings) : Sidebar.secondaryText
          )
          .fixedSize()
      }
    }
    // Clear of the chevron that opens and closes the device.
    .padding(.leading, 4)
    .accessibilityElement(children: .combine)
  }
}

/// Whether a sidebar row has to cut its fan's name short, for whoever hosts
/// the row to know.
struct SidebarNameIsCutKey: PreferenceKey {
  static let defaultValue = false

  static func reduce(value: inout Bool, nextValue: () -> Bool) {
    value = value || nextValue()
  }
}

/// A page of a device: symbol, title, the fan's name, the worst issue and
/// the count of unwritten changes.
///
/// The name comes before the spacing: the gaps between the parts close
/// from 8 pt to 4 pt before the name is cut short. A name that is cut
/// short all the same is whole in the row's help tag.
struct SidebarPageRow: View {
  let row: SidebarModel.Row
  /// Whether the row is the list's selection, which draws its own ground.
  var isSelected = false
  /// The width the name is drawn at, and the width it asks for.
  @State private var shownName: CGFloat = 0
  @State private var wholeName: CGFloat = 0

  /// The gap between two parts of the row: what it gives way to, and what
  /// it is where there is room.
  nonisolated static let gap: ClosedRange<CGFloat> = 4...8

  /// The row's help tag: the whole name when it is drawn narrower than it
  /// asks for, else none.
  nonisolated static func help(name: String, shown: CGFloat, whole: CGFloat) -> String {
    whole - shown > 0.5 ? name : ""
  }

  var body: some View {
    let help = Self.help(name: row.name, shown: shownName, whole: wholeName)
    HStack(spacing: 0) {
      Image(symbol: Sidebar.symbol(for: row.page))
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .frame(width: 16)
      gap
      Text(row.title)
        .fixedSize()
      if !row.name.isEmpty {
        gap
        Text(row.name)
          // On the selection the style that follows it: the named colour
          // is one for the sidebar's own ground.
          .foregroundStyle(
            isSelected ? AnyShapeStyle(.secondary) : AnyShapeStyle(Sidebar.secondaryText)
          )
          .lineLimit(1)
          .truncationMode(.tail)
          .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
          } action: { width in
            shownName = width
          }
          .background {
            Text(row.name)
              .fixedSize()
              .hidden()
              .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
              } action: { width in
                wholeName = width
              }
          }
          // Offered its room before the gaps are.
          .layoutPriority(1)
      }
      Spacer(minLength: 0)
      if let issue = row.issue {
        gap
        ToneSymbol(tone: issue)
      }
      if row.changeCount > 0 {
        gap
        CountBadge(count: row.changeCount)
      }
    }
    .help(help)
    .preference(key: SidebarNameIsCutKey.self, value: !help.isEmpty)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Spoken.sidebarRow(row))
  }

  private var gap: some View {
    Color.clear
      .frame(minWidth: Self.gap.lowerBound, maxWidth: Self.gap.upperBound, maxHeight: 0)
  }
}

/// Gives the sidebar's list the keyboard when asked. The list is the
/// system's outline view, and the window is told directly: a request
/// through SwiftUI's focus state was found not to reach it.
private struct SidebarKeyboard: NSViewRepresentable {
  /// Counts the requests; each new one is carried out once.
  let requests: Int

  func makeNSView(context: Context) -> Probe {
    Probe()
  }

  func updateNSView(_ view: Probe, context: Context) {
    guard requests != view.carriedOut else { return }
    view.carriedOut = requests
    guard requests > 0 else { return }
    // After this pass, when the list is in the window.
    DispatchQueue.main.async { [weak view] in view?.focusList() }
  }

  final class Probe: NSView {
    var carriedOut = 0

    /// The list this view stands behind: the first table of the nearest
    /// view above that has one.
    func focusList() {
      var ancestor = superview
      while let current = ancestor {
        if let table = Self.table(in: current) {
          window?.makeFirstResponder(table)
          return
        }
        ancestor = current.superview
      }
    }

    private static func table(in view: NSView) -> NSTableView? {
      if let table = view as? NSTableView { return table }
      for subview in view.subviews {
        if let table = table(in: subview) { return table }
      }
      return nil
    }
  }
}
