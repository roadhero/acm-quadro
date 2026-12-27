/// Opening the app again on real devices, from its window on the demo
/// device: the command line of that launch, and what became of it. Nothing
/// here starts a process; the composition root does, in the one place that
/// may.
public enum HardwareRelaunch {
  /// The arguments of the new launch: the flag for real devices, alone on
  /// the line, as `LaunchOptions.parse` takes it and in no other form.
  public static func arguments(readOnly: Bool) -> [String] {
    [readOnly ? LaunchOptions.readOnlyHardwareFlag : LaunchOptions.hardwareFlag]
  }

  /// What became of the new launch.
  public enum Outcome: Equatable, Sendable {
    /// It finished launching: it has the devices to itself or, read-only,
    /// with other readers, and this app can quit.
    case opened
    /// It did not start, or it ended before it had a window, as a launch
    /// does that another program keeps off the devices, or said nothing
    /// in time and was ended.
    case notOpened
    /// Nothing was started: the bundle is no longer where this app was
    /// started from.
    case bundleMissing
  }

  /// What is known of the new launch from what its process says of
  /// itself; `nil` while it is still launching. A process that has ended
  /// did not open, whatever else it says: one that is kept off the
  /// devices ends before it finishes launching.
  public static func outcome(isTerminated: Bool, isFinishedLaunching: Bool) -> Outcome? {
    if isTerminated { return .notOpened }
    return isFinishedLaunching ? .opened : nil
  }
}
