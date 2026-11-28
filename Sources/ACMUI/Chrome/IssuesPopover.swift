import QuadroAppCore
import SwiftUI

/// What the issue list of a page holds: the issues the status row counts,
/// in its order.
struct IssuesPopoverModel: Equatable {
  struct Item: Equatable, Identifiable {
    /// The place in the list.
    var id: Int
    var tone: Tone
    /// "Cannot write: Minimum power is above maximum power.", "This fan can
    /// stop on its fallback power."
    var text: String
    /// The control "Show" would go to on this page.
    var target: FocusTarget?
  }

  var items: [Item]

  /// The issues of `page` among `issues`, which are all of the draft's:
  /// the one the status row shows first, then the ones it counts as "and N
  /// more". Ranked as `IssueCopy.ranked`, the page's own fan before a
  /// follower shown on it, and a block a follower has from its leader
  /// listed once, at the leader.
  static func make(
    page: Page, issues: [DraftIssue], content: DraftContent, locale: Locale
  ) -> IssuesPopoverModel {
    let shown = issues.filter { IssueCopy.belongs($0, to: page) }
    let here = IssueCopy.ranked(
      shown.filter { IssueCopy.page(of: $0) == page }
        + shown.filter { IssueCopy.page(of: $0) != page })
    let blocks = IssueCopy.countedBlocks(here, in: content)
    let listed = here.filter { $0.severity != .block || blocks.contains($0) }
    return IssuesPopoverModel(
      items: listed.enumerated().map { index, issue in
        let isBlock = issue.severity == .block
        let head = IssueCopy.head(
          issue, in: content, locale: locale, namesFan: IssueCopy.page(of: issue) != page)
        return Item(
          id: index, tone: isBlock ? .blocked : .warning,
          text: (isBlock ? "Cannot write: " : "") + head,
          target: IssueCopy.target(issue, in: content, on: page))
      })
  }
}

/// Every issue of the page, each a button that goes to its control.
struct IssuesPopover: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale

  init(device: DeviceModel) {
    self.device = device
  }

  private var model: IssuesPopoverModel {
    guard let page = root.window.route?.page, let content = device.draft.content else {
      return IssuesPopoverModel(items: [])
    }
    return IssuesPopoverModel.make(
      page: page, issues: device.draft.issues, content: content, locale: locale)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(model.items) { item in
        Button {
          // As the row's "Show": the control is asked for, on its page.
          root.window.popover = nil
          if let target = item.target { root.window.reveal(target) }
        } label: {
          HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
            ToneSymbol(tone: item.tone)
            Text(item.text)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
          }
        }
        .buttonStyle(PopoverRowStyle())
        .accessibilityLabel(item.text)
      }
    }
    .padding(6)
    .frame(width: Metrics.issuesPopover, alignment: .leading)
  }
}

/// A row of a popover that is a button: plain, as wide as the popover, and
/// marked while the pointer is on it.
struct PopoverRowStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    PopoverRowFace(configuration: configuration)
  }
}

private struct PopoverRowFace: View {
  let configuration: ButtonStyleConfiguration
  @State private var isHovered = false

  var body: some View {
    configuration.label
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .frame(maxWidth: .infinity, minHeight: Metrics.row, alignment: .leading)
      .background {
        if isHovered || configuration.isPressed {
          RoundedRectangle(cornerRadius: 5).fill(.quaternary)
        }
      }
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
  }
}
