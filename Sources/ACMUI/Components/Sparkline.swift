import SwiftUI

/// The recent history of one sensor, in hundredths of a degree. Nothing is
/// drawn for fewer than two samples. Hidden from accessibility: the row it
/// stands in says what it shows.
struct Sparkline: View {
  /// The samples a full history holds; fewer start at the left.
  nonisolated static let capacity = 120
  /// 2 °C: a steady sensor draws a flat line, not its noise.
  nonisolated static let minimumSpan = 200

  private let samples: [Int]

  init(samples: [Int]) {
    self.samples = samples
  }

  /// The temperatures from the bottom edge to the top: the samples' own
  /// range, widened evenly to the minimum span.
  nonisolated static func span(of samples: [Int]) -> ClosedRange<Int>? {
    guard let low = samples.min(), let high = samples.max() else { return nil }
    let missing = minimumSpan - (high - low)
    guard missing > 0 else { return low...high }
    let bottom = low - missing / 2
    return bottom...(bottom + minimumSpan)
  }

  nonisolated static func points(for samples: [Int], in size: CGSize) -> [CGPoint] {
    // Only what is drawn sets the scale.
    let drawn = samples.suffix(capacity)
    guard drawn.count > 1, let span = span(of: Array(drawn)) else { return [] }
    let height = CGFloat(span.upperBound - span.lowerBound)
    return drawn.enumerated().map { index, sample in
      CGPoint(
        x: CGFloat(index) * size.width / CGFloat(capacity - 1),
        y: size.height - CGFloat(sample - span.lowerBound) * size.height / height)
    }
  }

  var body: some View {
    GeometryReader { proxy in
      Path { $0.addLines(Self.points(for: samples, in: proxy.size)) }
        .stroke(Theme.curve, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
    }
    .frame(width: 84, height: 24)
    .accessibilityHidden(true)
  }
}
