import SwiftUI

/// The text styles of the design, at the sizes macOS gives them. The root
/// view applies `.monospacedDigit()` once for every number.
enum Typography {
  /// 15 pt bold: the page title, a fan's name and the two key readings.
  static let title = Font.title3.bold()
  /// 13 pt.
  static let body = Font.body
  /// 12 pt: secondary values, the status row, banners and sheet text.
  static let secondary = Font.callout
  /// 11 pt: captions, ticks and headers.
  static let caption = Font.subheadline
  /// A serial number.
  static let serial = Font.system(.subheadline, design: .monospaced)
}
