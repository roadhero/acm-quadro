import ACMUI
import QuadroAppCore
import QuadroIOKit
import QuadroKit
import SwiftUI

/// The composition root: the one place that makes a device provider. What a
/// launch does is decided by `LaunchPlan`; this only carries it out.
@main struct ACMApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  private let root: AppRoot
  /// The staged frame of a scenario launch; `nil` for the app itself.
  private var session: DemoSession?
  /// Held from before a real device is looked for until the process ends;
  /// `nil` for every launch that reaches none. A static, so that it lives
  /// as long as the process and not as long as SwiftUI keeps this value.
  private static var deviceLock: DeviceLock?

  init() {
    // AppKit takes a bare word left over on the command line for a file to
    // open, and the window then never appears. This comes before anything
    // reads the arguments.
    UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])

    let plan = LaunchPlan.make(arguments: Array(CommandLine.arguments.dropFirst()))
    switch plan {
    case .refuse(let message, let exitCode): Self.stop(message, exitCode)
    case .checkDemo: Self.checkDemo()
    case .demo(let directories):
      root = Self.makeRoot(Self.demoProvider(), directories, marksDemo: plan.marksDemo)
    case .listScenarios: Self.listScenarios()
    case .scenario(let id, let outputs):
      let session = Self.stage(id, outputs)
      root = session.root
      self.session = session
    case .hardware(let directories, let readOnly, let timing):
      // One program on a device at a time: alone to write, with other
      // readers when read-only. Refused, the launch ends here.
      Self.deviceLock = Self.takeDeviceLock(readOnly ? .shared : .exclusive, in: directories.root)
      let devices = IOKitDeviceProvider()
      // Every exchange with a real device is kept, next to the device: what
      // it answered cannot be had again without another write.
      let logs = directories.logs(ofLaunchAt: Date())
      let logged = LoggingDeviceProvider(devices, directory: logs)
      // Read-only twice over: the models refuse to write, and a transport
      // that refuses every set and save stands before each device.
      let provider: any QuadroDeviceProvider = readOnly ? ReadOnlyDeviceProvider(logged) : logged
      root = Self.makeRoot(
        provider, directories, readOnly: readOnly, timing, exchangeLog: logs, isHardware: true)
    }
    // Quitting asks the same models the window shows.
    delegate.root = root
  }

  var body: some Scene {
    Window("ACM", id: session == nil ? "main" : DemoStage.windowID) {
      if let session {
        DemoStageView(session: session)
      } else {
        RootView(root: root)
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(RootView.defaultSize)
    .windowResizability(.contentMinSize)
    .commands { ACMCommands(root: root) }
  }

  private static func makeRoot(
    _ provider: any QuadroDeviceProvider, _ directories: AppDirectories, readOnly: Bool = false,
    _ timing: WriteTimingOverrides = WriteTimingOverrides(), marksDemo: Bool = false,
    exchangeLog: URL? = nil, isHardware: Bool = false
  ) -> AppRoot {
    var environment = AppEnvironment.live(
      directories: directories, readOnly: readOnly, timing: timing)
    // A real device sends a status report about every second: readings
    // that are not renewed for a few of those are not shown as current.
    // The demo device sends one only when something changes.
    if isHardware { environment.readingsStaleAfter = AppEnvironment.defaultReadingsStaleAfter }
    var ui = UIEnvironment.live(
      directories: directories, isSimulated: marksDemo, exchangeLog: exchangeLog,
      isHardware: isHardware)
    // The window on the demo device offers to open the app on real
    // devices, where there is a bundle to open. Nothing else is given the
    // means: not a staged frame, and not a launch on hardware.
    if marksDemo { ui.openOnHardware = HardwareRelaunch.opener }
    let root = AppRoot(
      model: AppModel(provider: provider, environment: environment),
      environment: ui)
    // Quitting waits for a write, but not for one that has outlasted
    // every deadline of the session it runs in.
    root.flows.writeTimeLimit = FlowController.writeTimeLimit(in: environment)
    return root
  }

  /// The device lock, or the end of the launch with a sentence that names
  /// who holds it: no window, and no device looked for.
  private static func takeDeviceLock(_ mode: DeviceLock.Mode, in directory: URL) -> DeviceLock {
    let program = "ACM"
    do {
      return try DeviceLock.take(mode, in: directory, program: program, now: Date())
    } catch {
      stop(error.sentence(for: program, in: directory, timeZone: .current), EX_TEMPFAIL)
    }
  }

  /// The simulated device; a bundle without its reports ends the launch.
  private static func demoProvider() -> SimulatedDeviceProvider {
    do {
      return try DemoDevice.provider()
    } catch {
      stop("ACM: the demo device did not load: \(error)", EXIT_FAILURE)
    }
  }

  /// A scenario on its simulated devices; one that cannot be staged ends
  /// the launch.
  private static func stage(_ id: String, _ outputs: DemoOutputs) -> DemoSession {
    switch DemoStage.launch(id, outputs: outputs) {
    case .success(let session): return session
    case .failure(let refusal): stop(refusal.message, refusal.exitCode)
    }
  }

  private static func listScenarios() -> Never {
    print(DemoStage.listing())
    exit(EXIT_SUCCESS)
  }

  /// Loads the demo device and runs `DemoCheck` on it, without a window, a
  /// file or a wait: a write and a restore, the same with a fault that has
  /// to be found, the same with the demo's lighting, and then a lighting
  /// write, a names write and a refused write. It also requires that the
  /// build offers the Lighting page and carries the factory lighting.
  /// Each step of every run is printed as it passes; the first that fails
  /// ends the launch with its name.
  private static func checkDemo() -> Never {
    _ = demoProvider()
    print("demo device loaded")
    let device: SimulatedQuadro
    do {
      device = try DemoDevice.make()
    } catch {
      stop("ACM: the demo device did not load: \(error)", EXIT_FAILURE)
    }
    // What the bundle has to bring besides the code: the lighting page it
    // offers, and the lighting a QUADRO is delivered with.
    guard LightingPageOffer.isOn else {
      stop("ACM: the demo check failed: this build does not offer the Lighting page", EXIT_FAILURE)
    }
    do {
      let factory = try FactoryLighting.preset()
      print("factory lighting loaded: \(factory.bytes.count) bytes")
    } catch {
      stop("ACM: the demo check failed: the factory lighting did not load: \(error)", EXIT_FAILURE)
    }
    Task.detached {
      if let failure = await DemoCheck.run(on: device, log: { print($0) }) {
        stop("ACM: the demo check failed at \(failure.step): \(failure.reason)", EXIT_FAILURE)
      }
      // And once with a fault, which the verification has to find.
      guard let faulty = try? DemoDevice.make() else {
        stop("ACM: the demo device did not load a second time", EXIT_FAILURE)
      }
      print("with a set the device ignores:")
      if let failure = await DemoCheck.runCatchingAnIgnoredSet(
        on: faulty, log: { print("  \($0)") })
      {
        stop("ACM: the demo check failed at \(failure.step): \(failure.reason)", EXIT_FAILURE)
      }
      // And once on the device the app shows: the same write and restore
      // with the demo's lighting in the settings.
      guard let shown = try? DemoDevice.make(withDemoLighting: true) else {
        stop("ACM: the demo device did not load with its lighting", EXIT_FAILURE)
      }
      print("with the demo's lighting:")
      if let failure = await DemoCheck.run(on: shown, log: { print("  \($0)") }) {
        stop(
          "ACM: the demo check failed with the demo's lighting at \(failure.step):"
            + " \(failure.reason)", EXIT_FAILURE)
      }
      // And on that device what the write above leaves out: a write that
      // changes the lighting, a write of the names, and a write that has
      // to be refused.
      print("the lighting, the names and a refused write:")
      if let failure = await DemoCheck.runLightingAndNames(on: shown, log: { print("  \($0)") }) {
        stop(
          "ACM: the demo check failed at \(failure.step) of the lighting and the names:"
            + " \(failure.reason)", EXIT_FAILURE)
      }
      print("demo check passed")
      exit(EXIT_SUCCESS)
    }
    dispatchMain()
  }

  /// Not on the main actor: the demo check ends the launch from its own task.
  private nonisolated static func stop(_ message: String, _ exitCode: Int32) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(exitCode)
  }
}
