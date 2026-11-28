import SwiftUI

/// The marker on a setting that is not yet confirmed. A button: it shows
/// why.
struct UnprovenMarker: View {
  nonisolated static let title = "Not yet confirmed"
  nonisolated static let spokenLabel = "Not yet confirmed. Show details"

  /// "Maximum power: not yet confirmed. Show details": the button names
  /// the setting it stands beside. Without a name it is `spokenLabel`.
  nonisolated static func spokenLabel(for setting: String?) -> String {
    guard let setting, !setting.isEmpty else { return spokenLabel }
    return "\(setting): not yet confirmed. Show details"
  }

  private let setting: String?
  private let action: () -> Void

  /// `setting` is the label of the setting the marker stands beside.
  init(setting: String? = nil, action: @escaping () -> Void) {
    self.setting = setting
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      Image(symbol: Symbols.unproven)
        .foregroundStyle(.secondary)
        .frame(width: Metrics.hitArea, height: Metrics.hitArea)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(Self.title)
    .accessibilityLabel(Self.spokenLabel(for: setting))
  }
}
