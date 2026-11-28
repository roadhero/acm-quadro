import SwiftUI

/// The system's accessibility display settings the views follow. Named so
/// as not to collide with the system's own `AccessibilitySettings`, which
/// every file that imports AppKit or SwiftUI sees.
public struct DisplayAccommodations: Equatable, Sendable {
  public var increaseContrast: Bool
  public var differentiate: Bool
  public var reduceTransparency: Bool
  public var reduceMotion: Bool

  public init(
    increaseContrast: Bool = false, differentiate: Bool = false,
    reduceTransparency: Bool = false, reduceMotion: Bool = false
  ) {
    self.increaseContrast = increaseContrast
    self.differentiate = differentiate
    self.reduceTransparency = reduceTransparency
    self.reduceMotion = reduceMotion
  }
}

extension EnvironmentValues {
  @Entry public var accessibilitySettings = DisplayAccommodations()
}
