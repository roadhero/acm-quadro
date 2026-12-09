/// What the preview is told of the sensors: the last readings, or the
/// values a person asks to see the lighting at.
public struct PreviewInputs: Equatable, Sendable {
  /// One entry for each temperature sensor, in the unit the status report
  /// gives; `nil` without a reading.
  public var temperatures: [Int?]
  /// The flow sensor's value; `nil` without one.
  public var flow: Int?

  public init(temperatures: [Int?] = [], flow: Int? = nil) {
    self.temperatures = temperatures
    self.flow = flow
  }
}
