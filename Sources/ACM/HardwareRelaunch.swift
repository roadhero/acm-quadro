import ACMUI
import AppKit

/// The one place that starts the app again: this bundle, as a new
/// instance, with the flag for real devices as its only argument. What
/// the arguments are and how the outcome is read is `HardwareRelaunch`'s,
/// in the views' module; here is only what has to ask the system.
extension HardwareRelaunch {
  /// How long the new launch is given, from the request to the system, to
  /// finish launching or to end.
  private static let patience: Duration = .seconds(20)
  private static let step: Duration = .milliseconds(100)

  /// What the system has said of the request so far.
  @MainActor private final class Launch {
    var application: NSRunningApplication?
    var isRefused = false
    /// The wait is over. A process that comes after it is ended.
    var isGivenUp = false
  }

  /// Opens this bundle on real devices; `nil` for a process that is no
  /// bundle, which has nothing to open again.
  @MainActor static var opener: (@MainActor @Sendable (_ readOnly: Bool) async -> Outcome)? {
    guard Bundle.main.bundleIdentifier != nil else { return nil }
    let bundle = Bundle.main.bundleURL
    return { readOnly in await open(bundle, readOnly: readOnly) }
  }

  /// Starts the bundle and waits until it has finished launching or has
  /// ended. A launch that another program keeps off the devices ends
  /// before it has a window.
  ///
  /// Whatever has not said either in time is taken as not opened, and is
  /// not left to come up later beside a window that says it did not
  /// open: a process that is there by then is ended, and so is one the
  /// system hands over afterwards. It has no window yet and has sent a
  /// device nothing: a launch sends only what a person confirms.
  @MainActor private static func open(_ bundle: URL, readOnly: Bool) async -> Outcome {
    guard FileManager.default.fileExists(atPath: bundle.path) else {
      report("the app is no longer at \(bundle.path)")
      return .bundleMissing
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.arguments = arguments(readOnly: readOnly)
    let launch = Launch()
    // Not awaited here: the system's answer has no time limit of its own.
    Task { @MainActor in
      do {
        let application = try await NSWorkspace.shared.openApplication(
          at: bundle, configuration: configuration)
        if launch.isGivenUp {
          application.forceTerminate()
        } else {
          launch.application = application
        }
      } catch {
        report("the app could not be opened again: \(error.localizedDescription)")
        launch.isRefused = true
      }
    }
    let clock = ContinuousClock()
    let deadline = clock.now + patience
    while clock.now < deadline, !launch.isRefused {
      if let application = launch.application,
        let outcome = outcome(
          isTerminated: application.isTerminated,
          isFinishedLaunching: application.isFinishedLaunching)
      {
        return outcome
      }
      guard (try? await Task.sleep(for: step)) != nil else { break }
    }
    launch.isGivenUp = true
    if let application = launch.application, !application.isTerminated {
      report("the app did not finish opening in time and was ended")
      application.forceTerminate()
    }
    return .notOpened
  }

  /// One line on standard error: why the app did not open, as far as the
  /// system said.
  private static func report(_ reason: String) {
    FileHandle.standardError.write(Data("ACM: \(reason)\n".utf8))
  }
}
