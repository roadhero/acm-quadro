import QuadroKit
import SwiftUI

/// Where the thumb of a colour's slider stands on its track: wholly inside
/// it at both ends, so that the lowest and the highest value are still on
/// the track's colours.
struct ColourTrackGeometry: Equatable {
  var width: Double
  var thumb = Double(ColourTrack.thumb)

  /// The middle of the thumb at `value`.
  func middle(of value: Int, in range: ClosedRange<Int>) -> Double {
    let span = Double(range.upperBound - range.lowerBound)
    let share = span > 0 ? Double(value - range.lowerBound) / span : 0
    return thumb / 2 + max(width - thumb, 0) * min(max(share, 0), 1)
  }

  /// The value under `x`, inside `range`; `nil` on a track no wider than
  /// its thumb, which has no place to tell one value from another.
  func value(at x: Double, in range: ClosedRange<Int>) -> Int? {
    let run = width - thumb
    guard run > 0 else { return nil }
    let share = min(max((x - thumb / 2) / run, 0), 1)
    return range.lowerBound + Int((share * Double(range.upperBound - range.lowerBound)).rounded())
  }
}

/// What the pointer, a key or assistive technology asks of a track: the
/// value to slide to, or `nil` when nothing is to change. A track that is
/// disabled takes none of them, whoever asks.
enum ColourTrackInput {
  static func dragged(
    to x: Double, on geometry: ColourTrackGeometry, in range: ClosedRange<Int>, isEnabled: Bool
  ) -> Int? {
    isEnabled ? geometry.value(at: x, in: range) : nil
  }

  /// One step up (right or up arrow) or down (left or down arrow), not
  /// past either end.
  static func stepped(
    _ value: Int, up: Bool, in range: ClosedRange<Int>, isEnabled: Bool
  ) -> Int? {
    let next = value + (up ? 1 : -1)
    return isEnabled && range.contains(next) ? next : nil
  }

  /// The value assistive technology set, as a whole number of the range.
  static func set(_ position: Double, from value: Int, in range: ClosedRange<Int>, isEnabled: Bool)
    -> Int?
  {
    guard isEnabled, position.isFinite else { return nil }
    let next = min(max(Int(position.rounded()), range.lowerBound), range.upperBound)
    return next == value ? nil : next
  }
}

/// The colours a part's track runs through, so that the slider says what it
/// changes without its number: every hue, white to the colour, black to
/// the colour.
enum ColourTrackStops {
  static func stops(_ part: ColourEditing.Part, of colour: HSV?) -> [HSV] {
    let hue = min(max(colour?.hue ?? 0, 0), HSV.hueTurn - 1)
    switch part {
    case .hue:
      return (0...6).map {
        HSV(hue: min($0 * HSV.hueTurn / 6, HSV.hueTurn - 1), saturation: 255, value: 255)
      }
    case .saturation:
      return [
        HSV(hue: hue, saturation: 0, value: 255), HSV(hue: hue, saturation: 255, value: 255),
      ]
    case .brightness:
      return [
        HSV(hue: hue, saturation: colour?.saturation ?? 255, value: 0),
        HSV(hue: hue, saturation: colour?.saturation ?? 255, value: 255),
      ]
    }
  }
}

/// A slider of the colour popover: a track in the colours the part runs
/// through and a thumb that stays inside it. The pointer drags it, the
/// arrow keys step it, and assistive technology has it as a slider.
struct ColourTrack: View {
  nonisolated static let thumb: CGFloat = 16
  nonisolated static let track: CGFloat = 8

  let label: String
  let spokenValue: String
  let stops: [HSV]
  let value: Int
  let range: ClosedRange<Int>
  /// A new value; `isDrag` while the pointer is held.
  let slide: (Int, _ isDrag: Bool) -> Void
  /// The pointer let go.
  let ended: () -> Void

  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilitySettings) private var settings

  private var colours: [Color] {
    stops.map { ColourValue($0).rgb.map { Color($0) } ?? .clear }
  }

  var body: some View {
    GeometryReader { space in
      let geometry = ColourTrackGeometry(width: Double(space.size.width))
      ZStack(alignment: .leading) {
        Capsule()
          .fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing))
          .overlay {
            Capsule().strokeBorder(
              settings.increaseContrast ? Color.primary : Color(nsColor: .separatorColor),
              lineWidth: 1)
          }
          .frame(height: Self.track)
        Circle()
          .fill(.white)
          .overlay { Circle().strokeBorder(Color.black.opacity(0.35), lineWidth: 1) }
          .frame(width: Self.thumb, height: Self.thumb)
          .offset(x: geometry.middle(of: value, in: range) - Double(Self.thumb) / 2)
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged {
            let x = Double($0.location.x)
            if let next = ColourTrackInput.dragged(
              to: x, on: geometry, in: range, isEnabled: isEnabled)
            {
              slide(next, true)
            }
          }
          .onEnded { _ in if isEnabled { ended() } })
    }
    .frame(height: Self.thumb + 4)
    .opacity(isEnabled ? 1 : 0.5)
    .focusable(isEnabled)
    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
      let up = press.key == .rightArrow || press.key == .upArrow
      if let next = ColourTrackInput.stepped(value, up: up, in: range, isEnabled: isEnabled) {
        slide(next, false)
      }
      return .handled
    }
    .accessibilityRepresentation {
      Slider(
        value: Binding(
          get: { Double(value) },
          set: {
            if let next = ColourTrackInput.set(
              $0, from: value, in: range, isEnabled: isEnabled)
            {
              slide(next, false)
            }
          }),
        in: Double(range.lowerBound)...Double(range.upperBound), step: 1
      )
      .accessibilityLabel(label)
      .accessibilityValue(spokenValue)
    }
  }
}
