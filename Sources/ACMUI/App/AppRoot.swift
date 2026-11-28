import Foundation
import Observation
import QuadroAppCore

/// Everything one window works with, made once at the composition root.
///
/// It is the one object in the SwiftUI environment. `RootView` injects it with
/// `.environment(root)`; a view reads `@Environment(AppRoot.self)` and reaches
/// `window`, `flows`, `history` and `environment` through it. Nothing injects
/// or reads `WindowState`, `FlowController`, `SensorHistory` or
/// `UIEnvironment` on their own. A device is not in the environment: a view
/// that shows one takes it in its initialiser.
@MainActor @Observable public final class AppRoot {
  public let model: AppModel
  public let window: WindowState
  public let flows: FlowController
  public let history: SensorHistory
  public let environment: UIEnvironment

  /// Counts the times the calendar day was said to have changed. Read by
  /// `today`, so that whatever is drawn from the day is drawn anew.
  private var dayChanges = 0

  /// The start of the day it is now, on the environment's clock and in its
  /// time zone: what a time of another day is told from, to carry its
  /// date. Observable through `dayChanged()`, which is the only thing that
  /// makes a view ask again; the clock alone redraws nothing.
  public var today: Date {
    _ = dayChanges
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = environment.timeZone
    return calendar.startOfDay(for: environment.now())
  }

  /// The calendar day changed (the system says so at midnight, and after
  /// the clock or the time zone was set): a time shown without its date
  /// may now need it.
  public func dayChanged() {
    dayChanges += 1
  }

  public init(model: AppModel, environment: UIEnvironment) {
    let window = WindowState()
    self.model = model
    self.window = window
    self.flows = FlowController(model: model, window: window, environment: environment)
    self.history = SensorHistory()
    self.environment = environment
  }
}
