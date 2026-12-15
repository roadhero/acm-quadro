import QuadroAppCore
import QuadroKit

/// The rows of one device in the sidebar.
public struct SidebarModel: Equatable, Sendable {
  public struct Row: Equatable, Sendable, Identifiable {
    public var page: Page
    /// "Fan 1", "Sensors", "Device".
    public var title: String
    /// The fan's name; empty for the other pages, for a device whose names
    /// were not read, and for a name that is the row's title.
    public var name: String
    /// The unwritten changes of the page, as the person counts them.
    public var changeCount: Int
    /// `.blocked` or `.warning` for the worst issue of the page.
    public var issue: Tone?
    public var isEnabled: Bool

    public var id: Page { page }

    public init(
      page: Page, title: String, name: String, changeCount: Int, issue: Tone?, isEnabled: Bool
    ) {
      self.page = page
      self.title = title
      self.name = name
      self.changeCount = changeCount
      self.issue = issue
      self.isEnabled = isEnabled
    }
  }

  /// The device's label, or "QUADRO" for one without.
  public var title: String
  public var serial: String
  /// One word on the device's state.
  public var status: String
  /// `.blocked` for a device that cannot be read, else `.neutral`.
  public var statusTone: Tone
  public var rows: [Row]

  public static var pages: [Page] { pages(offersLighting: LightingPageOffer.isOn) }

  /// The pages in the sidebar's order, which is the order of the View
  /// menu's keys: Lighting between Sensors and Device where it is offered.
  public static func pages(offersLighting: Bool) -> [Page] {
    [.fan(0), .fan(1), .fan(2), .fan(3), .sensors] + (offersLighting ? [.lighting] : [])
      + [.device]
  }

  /// The status word. While a save is not confirmed it is "Not saved",
  /// never "In sync".
  public static func status(_ device: DeviceFacts) -> String {
    switch device.state {
    case .connecting: "Reading"
    case .unreadable: "Unreadable"
    case .offline: "Disconnected"
    case .writing: "Writing"
    case .inSync: device.saveNotConfirmed ? "Not saved" : "In sync"
    case .draftPending: device.saveNotConfirmed ? "Not saved" : "Draft"
    case .verifyFailed: device.saveNotConfirmed ? "Not saved" : "Not verified"
    case .writeIncomplete: device.saveNotConfirmed ? "Not saved" : "Incomplete"
    }
  }

  /// `content`, `changes` and `issues` are the draft's. A device that is
  /// being read or cannot be read shows the titles alone, disabled:
  /// names that were never read are not shown.
  public static func make(
    device: DeviceFacts, content: DraftContent?, changes: [FieldChange], issues: [DraftIssue],
    offersLighting: Bool = LightingPageOffer.isOn
  ) -> SidebarModel {
    let isRead: Bool
    switch device.state {
    case .unreadable: isRead = false
    // Being read again, a device keeps the names it was read with.
    case .connecting, .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete,
      .offline:
      isRead = content != nil
    }

    let rows = pages(offersLighting: offersLighting).map { page in
      guard isRead, let content else {
        return Row(
          page: page, title: FieldLabels.page(page), name: "", changeCount: 0, issue: nil,
          isEnabled: false)
      }
      var name = ""
      // A fan named as its row is titled, as a device holds it before
      // anyone names it, has nothing to add to the title.
      if case .fan(let fan) = page, case .text(let text) = content.value(of: .fan(fan, .name)),
        text != FieldLabels.page(page)
      {
        name = text
      }
      if page == .lighting { name = lighting(of: content) }
      // Also a follower's issue whose caption stands on this page.
      let onPage = issues.filter { IssueCopy.belongs($0, to: page) }
      let issue: Tone? =
        onPage.contains { $0.severity == .block } ? .blocked : onPage.isEmpty ? nil : .warning
      return Row(
        page: page, title: FieldLabels.page(page), name: name,
        changeCount: changes.filter { FieldLabels.page(of: $0.field) == page }
          .countedChanges(in: content),
        issue: issue, isEnabled: true)
    }

    var isUnreadable = false
    if case .unreadable = device.state { isUnreadable = true }
    return SidebarModel(
      title: device.label.flatMap { $0.isEmpty ? nil : $0 } ?? "QUADRO", serial: device.serial,
      status: status(device), statusTone: isUnreadable ? .blocked : .neutral, rows: rows)
  }
}

extension SidebarModel {
  /// What the Lighting row says in the name's place, of the draft: "Off"
  /// while the strip is off, else how many zones have an effect.
  static func lighting(of content: DraftContent) -> String {
    guard let lighting = content.config.lighting else { return "" }
    if lighting.strip.isOff { return LightingCopy.off }
    let inUse = lighting.records.filter(\.isInUse).count
    return inUse == 0 ? LightingCopy.noZones : LightingCopy.zones(inUse)
  }
}

/// "Remove from Sidebar": the one item in the menu of a device's row, and
/// why it cannot be chosen.
///
/// Removing drops the device from the list and nothing else: its label,
/// backups and presets stay, and it is listed again when it reconnects.
/// Whether it can be removed is the model's to say (`ForgetRefusal`); each
/// reason has one sentence here, which names the QUADRO, since it is also
/// shown as a refusal on another device's page, and says what has to be
/// done first. Revert and Undo are paused while a device is away, so
/// every way out begins with connecting it.
public enum SidebarRemoval {
  public static let title = "Remove from Sidebar"

  /// The item's help tag: the reason it cannot be chosen, or nothing. The
  /// model's reason comes first. `keepsUnenteredText` is the window's: a
  /// field of the device's page holds text it could not enter because the
  /// device is away, which would go with the device. `keepsRefusedLabel`
  /// is the window's too: the label field of the Device page holds a label
  /// that was refused.
  public static func help(
    for refusal: ForgetRefusal?, keepsUnenteredText: Bool = false, keepsRefusedLabel: Bool = false
  ) -> String {
    refusal.map(sentence(for:))
      ?? (keepsRefusedLabel ? refusedLabel : keepsUnenteredText ? unenteredText : "")
  }

  /// Which field it is the window does not know: it knows that one holds
  /// text, not what it is called.
  public static let unenteredText =
    "This QUADRO has text in a field that was not entered because it is not connected. To"
    + " remove it, first press Escape in that field, or connect it."

  /// The Device page's label field holds a label that was refused and not
  /// saved. It would go with the device.
  public static let refusedLabel =
    "This QUADRO has a label in its field that was not saved. To remove it, first press Escape"
    + " in that field, or enter a shorter label."

  /// Every reason is worded: a reason added to the model does not compile
  /// until it has its sentence here.
  public static func sentence(for refusal: ForgetRefusal) -> String {
    switch refusal {
    case .attached: "Connected. Only a disconnected QUADRO can be removed."
    case .writing: "This QUADRO is still being written. Wait until that has ended."
    case .restoreOnRecord:
      "A restore to this QUADRO was not finished. To remove it, first connect it and write again."
    case .saveUnconfirmed:
      "A save to this QUADRO’s permanent memory is not confirmed. To remove it, first connect"
        + " it and write again."
    case .failureOnRecord:
      "A write to this QUADRO failed. To remove it, first connect it and write again or restore"
        + " the backup."
    case .unwrittenChanges(let count):
      "This QUADRO has \(SubtitleCopy.changes(count) ?? "unwritten changes"). To remove it,"
        + " first connect it and write or revert them."
    }
  }
}
