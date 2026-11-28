/// Why the command line was refused. The payload is the flag, or the
/// scenario id.
public enum LaunchError: Error, Equatable, Sendable {
  case unknownFlag(String), missingValue(String), unknownScenario(String)
  case captureNeedsScenario, hardwareWithOtherFlags
  /// A pause under a second without the flag that allows it; the payload
  /// is the flag of the pause.
  case pauseTooShort(String)
}
