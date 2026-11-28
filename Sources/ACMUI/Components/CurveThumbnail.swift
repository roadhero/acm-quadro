import QuadroKit
import SwiftUI

/// A small drawing of two curves, for the review: the device's dashed, the
/// draft's solid, on one scale. Hidden from accessibility: the review row
/// it stands in says what changed.
struct CurveThumbnail: View {
  private let device: Curve
  private let draft: Curve
  @Environment(\.accessibilitySettings) private var settings

  /// 100 % lies this far below the top edge, so the line is not clipped.
  private nonisolated static let topInset: CGFloat = 2
  private nonisolated static let fullOutput = 10_000

  init(device: Curve, draft: Curve) {
    self.device = device
    self.draft = draft
  }

  /// From the lowest to the highest temperature of either curve.
  nonisolated static func temperatureRange(_ first: Curve, _ second: Curve) -> ClosedRange<Int> {
    let temperatures = first.temperatures + second.temperatures
    guard let low = temperatures.min(), let high = temperatures.max() else { return 0...0 }
    return low...high
  }

  /// The points of `curve` in a drawing of `size`; outputs beyond 0–100 %
  /// are drawn at the edge.
  nonisolated static func points(of curve: Curve, temperatures: ClosedRange<Int>, in size: CGSize)
    -> [CGPoint]
  {
    let width = max(1, temperatures.upperBound - temperatures.lowerBound)
    return zip(curve.temperatures, curve.outputs).map { temperature, output in
      let shown = min(max(output, 0), fullOutput)
      return CGPoint(
        x: CGFloat(temperature - temperatures.lowerBound) * size.width / CGFloat(width),
        y: size.height - CGFloat(shown) * (size.height - topInset) / CGFloat(fullOutput))
    }
  }

  var body: some View {
    GeometryReader { proxy in
      let range = Self.temperatureRange(device, draft)
      Path { $0.addLines(Self.points(of: device, temperatures: range, in: proxy.size)) }
        .stroke(Theme.deviceLine(settings), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
      Path { $0.addLines(Self.points(of: draft, temperatures: range, in: proxy.size)) }
        .stroke(Theme.curve, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }
    .frame(height: 30)
    .accessibilityHidden(true)
  }
}
