import QuadroAppCore
import QuadroKit
import SwiftUI

/// Which requests to move the keyboard a fan page answers itself.
enum FanPageFocus {
  /// A place on the page, as the id the page scrolls to.
  enum Anchor: Hashable {
    case mode
    case field(FieldID)
    /// The curve editor as a whole. The page brings it into view; the
    /// card and its table give the keyboard and clear the request.
    case curveCard
  }

  /// Where the page of `fan` takes a request to, while the fan is in `mode`.
  ///
  /// - The mode: the mode picker. In Follow Fan it is the leader's picker,
  ///   where an issue of the mode is said.
  /// - A setting the mode shows: its control.
  /// - A setting, or a place in the curve editor, that the mode does not
  ///   show: the mode picker, which is what brings it back.
  /// - In Curve mode a place in the curve editor, the chart, a cell of the
  ///   table and the startup temperature: the card, which answers it. The
  ///   source has its row above the card, in Curve mode as in Target
  ///   Temperature mode.
  /// - `nil`, a request the page leaves alone: one for another page, for
  ///   the name in the header, and in Curve mode the field of a curve
  ///   point, which the table asks for whenever a cell takes the keyboard.
  static func anchor(for target: FocusTarget?, fan: Int, mode: FanMode?) -> Anchor? {
    let segment = mode.flatMap(ModeSegment.init)
    let modeAnchor: Anchor = segment == .follow ? .field(.fan(fan, .mode)) : .mode
    /// A place in the curve editor.
    var inCurveCard: Anchor { segment == .curve ? .curveCard : .mode }
    switch target {
    case .mode:
      return modeAnchor
    case .chart, .tableCell:
      return inCurveCard
    case .field(.fan(fan, let setting)):
      let field = Anchor.field(.fan(fan, setting))
      switch setting {
      case .mode: return modeAnchor
      case .name: return nil
      case .minPower, .maxPower, .holdMinPower, .startBoost, .fallbackPower, .chartMaxRPM:
        return field
      case .presetPower:
        return segment == .powerPreset ? field : .mode
      case .targetTemperature, .p, .i, .d, .resetTime, .hysteresis:
        return segment == .targetTemperature ? field : .mode
      case .source:
        return segment == .targetTemperature || segment == .curve ? field : .mode
      case .startupTemperature:
        return inCurveCard
      case .curveTemperature, .curveOutput:
        // In Curve mode the table's own: it asks for a cell's field each
        // time a cell takes the keyboard, by a click or Tab as well, and
        // the page does not move for that. From elsewhere a cell is asked
        // for as `.tableCell`.
        return segment == .curve ? nil : .mode
      }
    default:
      return nil
    }
  }
}

/// One fan: readings, mode, the mode's settings and the setup groups.
struct FanPage: View {
  static let legend = "Changed, not yet written"

  private let fan: Int
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @Environment(\.isPagePaused) private var isPagePaused
  /// The scroll view's width, and the width it offers its content.
  @State private var outerWidth: CGFloat = 0
  @State private var offeredWidth: CGFloat = 0

  init(fan: Int, device: DeviceModel) {
    self.fan = fan
    self.device = device
  }

  private var mode: FanMode? {
    if case .mode(let mode) = device.draft.value(of: .fan(fan, .mode)) { mode } else { nil }
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: Metrics.groupGap) {
          // One block down to the curve editor.
          VStack(alignment: .leading, spacing: Metrics.blockGap) {
            ProvenNotice(fan: fan, registry: root.model.proven, mode: mode)
            if let held = device.draft.device {
              ReadingsStrip(
                model: ReadingsModel.make(
                  fan: fan, device: held, live: device.live,
                  facts: DeviceFacts(device, in: root), locale: locale,
                  timeZone: root.environment.timeZone))
            }
            // The mode and, in the two modes that read a sensor, which one:
            // one row under the other, in the same place in both.
            VStack(alignment: .leading, spacing: 0) {
              ModePicker(fan: fan, device: device)
              if segment == .curve || segment == .targetTemperature {
                SourceRow(fan: fan, device: device)
              }
            }
            if segment == .curve {
              CurveCard(fan: fan, device: device)
                .id(FanPageFocus.Anchor.curveCard)
            }
          }
          modeSettings
          SetupForm(fan: fan, device: device)
          legend
        }
        .padding(.leading, Metrics.pagePadding)
        .padding(
          .trailing, Self.trailingPadding(outerWidth: outerWidth, offeredWidth: offeredWidth))
        .padding(.top, Metrics.pageTopPadding)
        .padding(.bottom, Metrics.pageBottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        // What the scroll view offers its content, whatever the padding.
        .onGeometryChange(for: CGFloat.self) { proxy in
          proxy.size.width
        } action: { width in
          offeredWidth = width
        }
        .disabled(isPagePaused)
        // On the content, not on the scroll view around it: asked in the
        // same pass as the controls, which also read the request.
        .onChange(of: root.window.pendingFocus, initial: true) { _, target in
          guard let anchor = FanPageFocus.anchor(for: target, fan: fan, mode: mode) else {
            return
          }
          switch anchor {
          case .mode:
            proxy.scrollTo(anchor)
          case .curveCard:
            // Brought into view and left as it is: the card and its table
            // clear the request, the table after asking again for the
            // cell's field, which a clear from here would cut short.
            proxy.scrollTo(anchor)
            return
          case .field(let field):
            // Asked for by another name, such as the mode for the leader's
            // picker: the control answers to its field, so ask again.
            guard target == .field(field) else {
              root.window.pendingFocus = .field(field)
              return
            }
            // A field's control carries the field as its id.
            proxy.scrollTo(field)
          }
          // Cleared after that pass, when every control has seen it.
          Task { @MainActor in
            if root.window.pendingFocus == target { root.window.pendingFocus = nil }
          }
        }
      }
    }
    // Another fan, or another device's, starts with a state of its own.
    .id(Route(serial: device.id, page: .fan(fan)))
    .onGeometryChange(for: CGFloat.self) { proxy in
      proxy.size.width
    } action: { width in
      outerWidth = width
    }
  }

  /// The room between the page's content and what the scroll view offers
  /// it at the trailing edge. A scroller that stands beside the content
  /// (always shown, by the system's setting or with a mouse, on a page
  /// that scrolls) takes its width from what the content is offered: the
  /// padding gives that width back, so the page is as wide with it as
  /// without, and what fits the smallest window still does. It goes by
  /// the width that is in fact lost, so a page that shows no scroller
  /// keeps its whole padding. Before either width is known, the whole.
  nonisolated static func trailingPadding(outerWidth: CGFloat, offeredWidth: CGFloat) -> CGFloat {
    guard outerWidth > 0, offeredWidth > 0 else { return Metrics.pagePadding }
    let lost = max((outerWidth - offeredWidth).rounded(), 0)
    return max(Metrics.pagePadding - lost, 0)
  }

  private var segment: ModeSegment? { mode.flatMap(ModeSegment.init) }

  /// The groups of a mode that has groups; the curve editor stands with
  /// the mode picker.
  @ViewBuilder private var modeSettings: some View {
    switch segment {
    case .powerPreset: PresetForm(fan: fan, device: device)
    case .targetTemperature: TargetForm(fan: fan, device: device)
    case .follow: FollowForm(fan: fan, device: device)
    case .curve, nil: EmptyView()
    }
  }

  private var legend: some View {
    HStack(spacing: 4) {
      ChangedDot()
      Text(Self.legend)
        .font(Typography.caption)
        .foregroundStyle(.secondary)
    }
    .padding(.leading, FormRowMetrics.horizontalPadding)
  }
}

/// The line that says which settings of the channel are not yet confirmed.
/// A channel whose settings all are has none.
///
/// It is one line. Where the page is too narrow for the whole list, the
/// line names the first items and counts the rest, and the whole sentence
/// is its help tag and what is spoken. Only when not even one item fits
/// does it wrap.
struct ProvenNotice: View {
  let fan: Int
  let registry: ProvenRegistry
  let mode: FanMode?

  /// The symbol's width and the gap after it.
  private static let symbolSlot: CGFloat = 18

  /// How many items the shorter forms name, longest first.
  nonisolated static let shortForms = [4, 3, 2, 1]

  var body: some View {
    let whole = ProvenSummary.make(fan: fan, registry: registry, mode: mode)
    if let sentence = Self.sentence(of: whole) {
      ViewThatFits(in: .horizontal) {
        line(sentence, of: whole).lineLimit(1)
        ForEach(Self.shortForms, id: \.self) { limit in
          let short =
            Self.sentence(
              of: ProvenSummary.make(fan: fan, registry: registry, mode: mode, listing: limit))
            ?? sentence
          line(short, of: whole).lineLimit(1)
            .help(Self.help(forLine: short, of: sentence))
        }
        line(sentence, of: whole)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(sentence)
    }
  }

  /// The help tag of a line that shows `shown` of the `whole` sentence:
  /// the whole sentence under a line that leaves some of it out, and none
  /// under one that already says it all.
  nonisolated static func help(forLine shown: String, of whole: String) -> String {
    shown == whole ? "" : whole
  }

  nonisolated static func sentence(of summary: ProvenSummary) -> String? {
    switch summary {
    case .allConfirmed: nil
    case .markers(let sentence), .mostUnverified(let sentence): sentence
    }
  }

  private func line(_ sentence: String, of summary: ProvenSummary) -> some View {
    let weight: Font.Weight = if case .mostUnverified = summary { .semibold } else { .regular }
    // The line is as high as its words: the symbol stands on their first
    // baseline and adds no height of its own.
    return Text(sentence)
      .fontWeight(weight)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.leading, Self.symbolSlot)
      .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
        Image(symbol: Symbols.unproven)
      }
      .font(Typography.caption)
      .foregroundStyle(weight == .regular ? .secondary : .primary)
      .padding(.leading, FormRowMetrics.horizontalPadding)
  }
}
