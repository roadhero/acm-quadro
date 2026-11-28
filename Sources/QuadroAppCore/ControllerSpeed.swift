import QuadroKit

/// The five values of a controller that a controller speed sets together,
/// as raw device integers.
public struct PIDSettings: Equatable, Sendable {
  public var p: Int
  public var i: Int
  public var d: Int
  public var resetTime: Int  // ×0.1 s
  public var hysteresis: Int  // ×0.01 K

  public init(p: Int, i: Int, d: Int, resetTime: Int, hysteresis: Int) {
    self.p = p
    self.i = i
    self.d = d
    self.resetTime = resetTime
    self.hysteresis = hysteresis
  }

  public init(_ controller: Controller) {
    self.init(
      p: controller.p, i: controller.i, d: controller.d, resetTime: controller.resetTime,
      hysteresis: controller.hysteresis)
  }
}

/// The controller speed presets.
public enum ControllerSpeed: CaseIterable, Equatable, Sendable {
  case fastest, faster, normal, slower, slowest

  public var settings: PIDSettings {
    switch self {
    case .fastest: PIDSettings(p: 4000, i: 3500, d: 1000, resetTime: 5, hysteresis: 10)
    case .faster: PIDSettings(p: 2500, i: 2000, d: 500, resetTime: 10, hysteresis: 10)
    case .normal: PIDSettings(p: 1400, i: 1200, d: 0, resetTime: 40, hysteresis: 20)
    case .slower: PIDSettings(p: 1000, i: 800, d: 0, resetTime: 80, hysteresis: 30)
    case .slowest: PIDSettings(p: 500, i: 300, d: 0, resetTime: 100, hysteresis: 30)
    }
  }

  /// The preset whose five values all equal `settings`; `nil` is "User defined".
  public static func matching(_ settings: PIDSettings) -> ControllerSpeed? {
    allCases.first { $0.settings == settings }
  }
}

extension Controller {
  /// Sets P, I, D, reset time and hysteresis to the preset's; nothing else.
  public mutating func apply(_ speed: ControllerSpeed) {
    let settings = speed.settings
    p = settings.p
    i = settings.i
    d = settings.d
    resetTime = settings.resetTime
    hysteresis = settings.hysteresis
  }
}
