import CoreGraphics

/// Sizes and spacings, in points.
enum Metrics {
  // MARK: Window and page
  static let sidebar: CGFloat = 240
  /// The header: its padding above, the row of title and controls, a gap,
  /// the subtitle, and its padding below.
  static let header: CGFloat = 62
  static let headerTopPadding: CGFloat = 8
  static let headerTitleRow: CGFloat = 24
  /// Between the title's row and the subtitle.
  static let headerSubtitleGap: CGFloat = 4
  static let headerSubtitleRow: CGFloat = 18
  /// Under the subtitle, above the first banner or status row.
  static let headerBottomPadding: CGFloat = 8
  /// Between the banners and status rows that stand under the header.
  static let stickyRowGap: CGFloat = 10
  static let pagePadding: CGFloat = 20
  /// Above a page's first block, under the status row.
  static let pageTopPadding: CGFloat = 16
  static let pageBottomPadding: CGFloat = 24
  static let gap: CGFloat = 8
  /// Between the blocks that open a page: notice, readings, mode, editor.
  static let blockGap: CGFloat = 12
  /// Between the titled groups of a page.
  static let groupGap: CGFloat = 24
  /// Between a group's title and its card.
  static let groupTitleGap: CGFloat = 8
  static let cardRadius: CGFloat = 8
  static let pillRadius: CGFloat = 12
  /// Status rows, banners and small buttons.
  static let surfaceRadius: CGFloat = 6

  // MARK: Rows
  static let row: CGFloat = 24
  static let sidebarRow: CGFloat = 28
  /// A form row with a one-line caption, and the pitch of a group's rows
  /// less the hairline between them.
  static let formRow: CGFloat = 56
  /// Above and below a form row's label line and caption.
  static let formRowVerticalPadding: CGFloat = 9

  // MARK: Forms
  static let numberField: CGFloat = 64
  static let shortField: CGFloat = 56
  static let textField: CGFloat = 220
  static let pickerMaxWidth: CGFloat = 320
  static let slider: CGFloat = 180
  static let modePickerMaxWidth: CGFloat = 560

  // MARK: Curve card
  static let curveCardVerticalPadding: CGFloat = 12
  static let curveCardHorizontalPadding: CGFloat = 16
  static let plotHeight: CGFloat = 358
  static let plotSideInset: CGFloat = 32
  static let curveTable: CGFloat = 184
  static let curveTableIndexColumn: CGFloat = 28
  static let curveTableGap: CGFloat = 4

  // MARK: Readings strip
  static let readingsStrip: CGFloat = 48
  static let readingsHead: CGFloat = 72

  // MARK: Grids; `nil` is the column that takes the rest
  static let backupsColumns: [CGFloat?] = [128, 96, 88, nil]

  // MARK: Sheets and popovers
  static let reviewSheet: CGFloat = 540
  static let reviewValueColumn: CGFloat = 112
  static let presetSheet: CGFloat = 420
  static let changesPopover: CGFloat = 400
  static let issuesPopover: CGFloat = 420
  static let unprovenPopover: CGFloat = 240
  static let autoSetupPopover = CGSize(width: 620, height: 132)
  static let nameErrorPopover: CGFloat = 320

  // MARK: Lighting
  /// The preview of the strip, pinned over the page.
  static let stripPreviewCard: CGFloat = 96
  /// Left of the LED axis, in the preview and in the zones card alike, so
  /// that an LED, its tick and every zone's bar stand in one line.
  static let zoneLabelColumn: CGFloat = 264
  static let zoneLabelColumnNarrow: CGFloat = 216
  /// Under this width of the window the label column is the narrow one.
  static let zoneLabelColumnNarrowBelow: CGFloat = 1100
  static func zoneLabelColumn(windowWidth: CGFloat) -> CGFloat {
    windowWidth < zoneLabelColumnNarrowBelow ? zoneLabelColumnNarrow : zoneLabelColumn
  }
  /// Between the label column and the first LED.
  static let ledAxisGap: CGFloat = 12
  static let ledRuler: CGFloat = 14
  static let ledRow: CGFloat = 28
  /// The most one LED takes of the axis, however few there are.
  static let ledPitchMax: CGFloat = 24
  /// The brackets that say which zone shows on which LEDs.
  static let shownBand: CGFloat = 16
  static let zoneRow: CGFloat = 28
  static let colourWell = CGSize(width: 44, height: 24)
  static let colourPopover: CGFloat = 320

  /// The side of the square that takes clicks for the unproven marker, a
  /// small button and a curve point, whatever their drawn size.
  static let hitArea: CGFloat = 24
}
