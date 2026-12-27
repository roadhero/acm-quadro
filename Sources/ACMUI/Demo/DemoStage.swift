import AppKit
import QuadroAppCore
import SwiftUI

/// What a scenario launch writes, and where.
public struct DemoOutputs: Equatable, Sendable {
  /// The picture of the window, as PNG.
  public var snapshot: URL?
  /// The accessibility tree and the menu bar, as text.
  public var axDump: URL?
  /// The directory of the design's frames, each `<id>.png`. With it, the
  /// frame beside the picture is written next to the snapshot, as
  /// `compare/<id>.png`.
  public var references: URL?

  public init(snapshot: URL? = nil, axDump: URL? = nil, references: URL? = nil) {
    self.snapshot = snapshot
    self.axDump = axDump
    self.references = references
  }

  /// Nothing is written: the window stays for a person to look at.
  public var isEmpty: Bool { snapshot == nil && axDump == nil }

  func reference(for id: String) -> URL? {
    references?.appendingPathComponent("\(id).png", isDirectory: false)
  }

  func comparison(for id: String) -> URL? {
    guard references != nil else { return nil }
    return snapshot?.deletingLastPathComponent()
      .appendingPathComponent("compare", isDirectory: true)
      .appendingPathComponent("\(id).png", isDirectory: false)
  }

  /// How the launch went, beside its first output. The app is started with
  /// `open`, which passes on neither what it prints nor how it exits.
  var report: URL? { (snapshot ?? axDump)?.appendingPathExtension("report") }
}

/// A scenario launch that is not carried out: the sentence to print and the
/// exit code.
public struct DemoRefusal: Error, Equatable, Sendable {
  public var message: String
  public var exitCode: Int32

  public init(message: String, exitCode: Int32) {
    self.message = message
    self.exitCode = exitCode
  }
}

/// Stages a scenario on simulated devices for a capture.
@MainActor public enum DemoStage {
  /// The simulated devices of the scenario `id`, with their files in a
  /// temporary root of their own.
  public static func rig(for id: String) throws -> DemoRig {
    guard let scenario = DemoScenario.named(id) else { throw LaunchError.unknownScenario(id) }
    return try DemoRig.make(units: scenario.units)
  }

  /// The launch of the scenario `id`: its devices, its models, the app in
  /// the scenario's light or dark, and a limit on how long the whole launch
  /// may take when something is to be written.
  public static func launch(_ id: String, outputs: DemoOutputs) -> Result<DemoSession, DemoRefusal>
  {
    guard let scenario = DemoScenario.named(id) else {
      return .failure(
        DemoRefusal(
          message: LaunchPlan.message(for: .unknownScenario(id)),
          exitCode: LaunchPlan.usageExitCode))
    }
    guard outputs.references == nil || outputs.snapshot != nil else {
      return .failure(
        DemoRefusal(
          message: "ACM: “--compare” needs “--snapshot”.", exitCode: LaunchPlan.usageExitCode))
    }
    // The files go into a directory that is there, and none is made for
    // them: a launch that starts after whoever asked for it has given up
    // and removed the directory writes nothing, and brings nothing back.
    if let directory = outputs.report?.deletingLastPathComponent() {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        return .failure(
          DemoRefusal(
            message: DemoSession.sentence(scenario.id, .directory(directory.path)),
            exitCode: EXIT_FAILURE))
      }
    }
    let rig: DemoRig
    do {
      rig = try DemoRig.make(units: scenario.units)
    } catch {
      return .failure(
        DemoRefusal(
          message: DemoSession.sentence(scenario.id, .devices("\(error)")),
          exitCode: EXIT_FAILURE))
    }
    let session = DemoSession(scenario: scenario, rig: rig, outputs: outputs)
    session.begin()
    return .success(session)
  }

  // MARK: - The app's own settings

  /// The id of the window of a scenario launch. The system stores a
  /// window's frame, and the position of its split view, in the app's
  /// settings under the window's id. Under an id of its own a staged
  /// window never changes where the app's window opens, and never opens
  /// where the app's window was left.
  public nonisolated static let windowID = "acm-scenario"

  /// Removes what the system stored for the window of a scenario launch,
  /// so that no launch starts from what another left and the app's
  /// settings hold nothing of a scenario once it has ended.
  static func forgetWindowState(in defaults: UserDefaults, domain: String) {
    for key in (defaults.persistentDomain(forName: domain) ?? [:]).keys
    where key.contains(windowID) {
      defaults.removeObject(forKey: key)
    }
  }

  /// Has the window of a scenario launch store nothing of itself from here
  /// on: neither its frame nor where its split view stands, so a sidebar a
  /// scenario hides is not on record anywhere. The system stores both under
  /// the window's id in the app's own settings whenever they change, and
  /// once more as the app ends, which is after a launch has removed what
  /// was stored (`forgetWindowState`).
  static func stopStoringState(of window: NSWindow) {
    window.setFrameAutosaveName("")
    func splitViews(in view: NSView) -> [NSSplitView] {
      ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splitViews)
    }
    for split in window.contentView.map(splitViews) ?? [] { split.autosaveName = nil }
  }

  /// The same for the settings of the running app.
  static func forgetWindowState() {
    forgetWindowState(
      in: UserDefaults.standard,
      domain: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
  }

  // MARK: - Roots left behind

  /// How old a root without a lock file is before a later launch takes it
  /// for left behind, in seconds. A build before the lock made it, and
  /// nothing tells whether its process still runs.
  nonisolated static let locklessStaleAfter: TimeInterval = 86_400

  /// Whether `name` is what `DemoRig.make` calls a root, whole. Nothing
  /// but an entry of this name is looked at by a sweep, so it is strict.
  nonisolated static func isRootName(_ name: String) -> Bool {
    guard name.hasPrefix(rootPrefix) else { return false }
    let identifier = String(name.dropFirst(rootPrefix.count))
    // As `UUID().uuidString` writes it, and nothing more lenient.
    return UUID(uuidString: identifier)?.uuidString == identifier
  }

  /// The prefix of a root's name; a sweep reads the names of the temporary
  /// directory and asks nothing else about an entry that does not have it.
  private nonisolated static let rootPrefix = "ACM Demo "

  /// Whether a root without a lock file was left behind: last changed more
  /// than `locklessStaleAfter` before `launched`. One of unknown age is
  /// left alone.
  nonisolated static func isStaleWithoutLock(modified: Date?, launched: Date) -> Bool {
    guard let modified else { return false }
    return launched.timeIntervalSince(modified) > locklessStaleAfter
  }

  /// Removes the roots that earlier launches left in `temporary`, sparing
  /// `root`, this launch's own.
  ///
  /// A launch that is killed outright cannot remove its root. A rig holds
  /// the lock of its root for as long as its process lives
  /// (`DemoRootLock`), so a root is removed only when its lock can be
  /// taken, and the lock is held while the root goes: a root in use by
  /// this or any other process stays, whatever its age. A root without a
  /// lock file is removed once it is a day old, counted from when `root`
  /// was made, so no clock is read.
  ///
  /// The temporary directory holds tens of thousands of entries. Only
  /// their names are read; nothing more is asked about an entry unless it
  /// is named as a root is.
  static func sweepStaleRoots(
    besides root: URL, in temporary: URL = FileManager.default.temporaryDirectory
  ) {
    let files = FileManager.default
    // Tidying up after others: a directory that cannot be listed or an
    // entry that cannot be removed is left for the next launch.
    guard let launched = try? root.resourceValues(forKeys: [.creationDateKey]).creationDate,
      let names = try? files.contentsOfDirectory(atPath: temporary.path)
    else { return }
    let own = root.standardizedFileURL.path
    for name in names where isRootName(name) {
      let entry = temporary.appendingPathComponent(name, isDirectory: true)
      guard entry.standardizedFileURL.path != own,
        let values = try? entry.resourceValues(forKeys: [
          .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey,
        ]), values.isDirectory == true, values.isSymbolicLink != true
      else { continue }
      switch DemoRootLock.claim(entry) {
      case .held: continue
      case .taken(let lock):
        withExtendedLifetime(lock) { try? files.removeItem(at: entry) }
      case .absent:
        if isStaleWithoutLock(modified: values.contentModificationDate, launched: launched) {
          try? files.removeItem(at: entry)
        }
      }
    }
  }

  /// One line for each scenario: its id, `snapshot` or `manual`, and its
  /// accent colour or `-`. What a script reads to know what to run.
  public nonisolated static func listing(of scenarios: [DemoScenario] = DemoScenario.all) -> String
  {
    scenarios.map { scenario in
      let capture =
        switch scenario.capture {
        case .snapshot: "snapshot"
        case .manual: "manual"
        }
      return "\(scenario.id) \(capture) \(scenario.accent.map(String.init) ?? "-")"
    }
    .joined(separator: "\n")
  }
}

/// One scenario launch: the rig, the models on it, and the way from the
/// staged state to the files.
///
/// Everything a scenario writes lies below the rig's temporary root. The
/// rig is discarded when the launch ends: when it has written its files,
/// when it fails, when the app quits and when the process is told to stop
/// or is interrupted. A process that is killed outright leaves its root
/// behind, unlocked, and a later launch removes it
/// (`DemoStage.sweepStaleRoots`).
///
/// Nothing here waits for a length of time to let the window settle. The
/// picture is taken when the scenario's `expected` is reached and, for what
/// it presents, at the signal that was observed to mark a finished
/// presentation:
/// - a sheet or an alert: its window became key, then one turn of the main
///   queue;
/// - a popover: `NSPopover.didShowNotification`, in the same turn, because
///   a popover closes when the app loses the front.
/// The durations below only end a launch that would otherwise never end.
@MainActor public final class DemoSession {
  public let scenario: DemoScenario
  public let root: AppRoot

  private let rig: DemoRig
  private let outputs: DemoOutputs
  private let signals = PresentationSignals()
  private let stagingTimeout: Duration
  private let captureTimeout: Duration

  private weak var window: NSWindow?
  private var isStaged = false
  private var isCapturing = false
  /// What the picture was last refused for, while that is waited out.
  private var refused: SnapshotError?
  private var isClosed = false
  private var ending: CheckedContinuation<Int32, Never>?
  private var watchdog: Task<Void, Never>?
  /// Set by `begin`: this is the launch of the process, not a session that
  /// a test made, and the process's settings are its to tidy. Not private,
  /// so that a test can say a session is one without doing what `begin`
  /// does to the process.
  var isLaunched = false
  /// How often the window was given the scenario's size.
  private var sizeAssertions = 0
  private var interruptions: [any DispatchSourceSignal] = []

  /// The whole launch, from the process starting to its exit.
  static let launchTimeout = Duration.seconds(45)

  init(
    scenario: DemoScenario, rig: DemoRig, outputs: DemoOutputs,
    stagingTimeout: Duration = .seconds(10), captureTimeout: Duration = .seconds(10)
  ) {
    self.scenario = scenario
    self.rig = rig
    self.outputs = outputs
    self.stagingTimeout = stagingTimeout
    self.captureTimeout = captureTimeout
    self.root = AppRoot(
      model: AppModel(provider: rig.provider, environment: rig.environment),
      environment: rig.ui(
        for: scenario, capturing: LaunchPlan.scenario(scenario.id, outputs).isCapture))
    signals.onChange = { [weak self] source in
      guard let self else { return }
      // What happens to another window says nothing of this one's size, and
      // must not use up its tries: a sheet resizes several times as it
      // comes, and a test can run several launches in one process.
      if source == nil || source == self.window.map(ObjectIdentifier.init) { self.assertSize() }
      self.advance()
    }
    signals.onTerminate = { [weak self] in self?.close() }
  }

  /// The display settings of the frame, whole: nothing of the machine's own
  /// settings is mixed in.
  public var accommodations: DisplayAccommodations {
    DisplayAccommodations(increaseContrast: scenario.increaseContrast)
  }

  /// What only a real launch does: the app's light or dark for every window
  /// it will open, nothing of an earlier launch at its outputs or in the
  /// temporary directory, the rig discarded when the process is told to
  /// stop, and the end of a launch whose window never comes.
  func begin() {
    isLaunched = true
    NSApplication.shared.appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)
    clearOutputs()
    DemoStage.forgetWindowState()
    DemoStage.sweepStaleRoots(besides: root.environment.directories.root)
    for number in [SIGTERM, SIGINT] {
      // Ignored as a signal, so that it arrives here as an event instead.
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { exit(EXIT_FAILURE) }
          exit(self.end(.failed(Self.sentence(self.scenario.id, .interrupted))))
        }
      }
      source.resume()
      interruptions.append(source)
    }
    guard !outputs.isEmpty else { return }
    let limit = Self.launchTimeout
    watchdog = Task { [weak self] in
      guard (try? await Task.sleep(for: limit)) != nil, let self, !self.isClosed else { return }
      exit(self.end(.failed(self.sentenceAtTheEnd())))
    }
  }

  /// Removes what an earlier launch wrote where this one writes: the
  /// picture, the comparison, the dump and the report. A launch that fails
  /// or is killed then leaves no old picture and no old "captured" behind.
  /// Only files: a directory at one of the paths is not this launch's.
  func clearOutputs() {
    let files = FileManager.default
    for url in [
      outputs.snapshot, outputs.comparison(for: scenario.id), outputs.axDump, outputs.report,
    ].compactMap(\.self) {
      var isDirectory: ObjCBool = false
      guard files.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
      else { continue }
      // One that cannot be removed is overwritten, or the launch fails on it.
      try? files.removeItem(at: url)
    }
  }

  /// Called with the window the staged view is in: the scenario's size.
  func attach(_ window: NSWindow) {
    self.window = window
    if isLaunched { DemoStage.stopStoringState(of: window) }
    assertSize()
    signals.changedLater()
  }

  /// How often a launch gives its window the scenario's size. More than the
  /// system was seen to take it back; the limit ends an exchange with
  /// something that takes it back every time.
  nonisolated static let sizeAssertionLimit = 8

  /// The size to give the window now: the scenario's, while the window has
  /// another and was given it fewer than `sizeAssertionLimit` times.
  nonisolated static func sizeToAssert(
    windowSize: CGSize?, wantedSize: CGSize, asserted: Int
  ) -> CGSize? {
    guard let windowSize, windowSize != wantedSize, asserted < sizeAssertionLimit else {
      return nil
    }
    return wantedSize
  }

  /// Gives the window the scenario's size if it has another.
  ///
  /// Once is not enough: the system sizes a window that opens after the
  /// view is in it, and was seen to leave it at its smallest size. So the
  /// size is given again at every signal about this window while it is what
  /// is missing: when the view is in it, when it was resized, when it
  /// became key, and when the app came to the front. A window that still has
  /// another size when the time runs out fails the launch (`Missing.size`).
  private func assertSize() {
    guard let window,
      let size = Self.sizeToAssert(
        windowSize: window.frame.size, wantedSize: scenario.size, asserted: sizeAssertions)
    else { return }
    sizeAssertions += 1
    window.setContentSize(size)
  }

  /// Stages the scenario and writes what was asked for. The exit code, or
  /// `nil` when nothing was asked for and the window stays open.
  public func run() async -> Int32? {
    do {
      try await rig.arrange(scenario, in: root, timeout: stagingTimeout)
    } catch {
      return end(.failed(Self.sentence(scenario.id, Self.missing(after: error))))
    }
    guard !outputs.isEmpty else { return nil }

    isStaged = true
    // What the models changed last is in the views one turn later.
    await AXDump.mainQueueTurn()
    let limit = captureTimeout
    let deadline = Task { [weak self] in
      guard (try? await Task.sleep(for: limit)) != nil, let self else { return }
      self.finish(.failed(self.sentenceAtTheEnd()))
    }
    defer { deadline.cancel() }
    return await withCheckedContinuation { continuation in
      ending = continuation
      advance()
    }
  }

  /// Ends the launch: the rig and its files go. Safe to call again.
  func close() {
    guard !isClosed else { return }
    isClosed = true
    watchdog?.cancel()
    signals.stop()
    rig.discard()
    if isLaunched { DemoStage.forgetWindowState() }
  }

  // MARK: - From the staged state to the files

  /// What a launch waits for, or failed on.
  enum Missing: Equatable, Sendable {
    /// The directory the files are to go into is not there.
    case directory(String)
    /// The simulated devices could not be made.
    case devices(String)
    /// A device was not read.
    case read
    /// The scenario's `expected` was not reached.
    case expected
    case arranging(String)
    case window
    case size(actual: CGSize, wanted: CGSize)
    case activation
    case sheet, alert, sheetAndAlert, dismissal
    case popover
    /// Nothing was missing when the time ran out, and still no signal had
    /// come at which to take the picture.
    case signal
    /// The process was told to stop.
    case interrupted
    case capture(String)
  }

  /// What keeps the picture from being taken now; `nil` when nothing does.
  nonisolated static func missing(
    expected: DemoScenario.Expected, wantsSnapshot: Bool, windowSize: CGSize?, wantedSize: CGSize,
    isActive: Bool, sheetsOnScreen: Int, sheetsSettled: Int, isPopoverShown: Bool
  ) -> Missing? {
    guard let windowSize else { return .window }
    if windowSize != wantedSize { return .size(actual: windowSize, wanted: wantedSize) }
    // Only a picture needs the app in front; the tree is the same behind.
    if wantsSnapshot, !isActive { return .activation }

    let wanted = (expected.showsSheet ? 1 : 0) + (expected.showsAlert ? 1 : 0)
    if sheetsOnScreen > wanted { return .dismissal }
    if sheetsOnScreen < wanted || sheetsSettled < wanted {
      return !expected.showsSheet ? .alert : !expected.showsAlert ? .sheet : .sheetAndAlert
    }
    if expected.opensPopover, !isPopoverShown { return .popover }
    return nil
  }

  /// Whether a picture that was refused for `error` is tried again at the
  /// next signal. A window the scenario presents may not be there yet: an
  /// alert that follows a sheet comes after the sheet has gone, and until
  /// then the sheet is the one window presented. Every other refusal is of
  /// what is there, and waiting does not change it.
  nonisolated static func waitsOn(_ error: any Error) -> Bool {
    if case SnapshotError.notFound = error { return true }
    return false
  }

  /// What a launch that ran out of time says it failed on: what is still
  /// missing; else what the picture was last refused for; else that no
  /// signal came.
  nonisolated static func missingAtTheEnd(_ missing: Missing?, refused: SnapshotError?) -> Missing {
    missing ?? refused.map { .capture("\($0)") } ?? .signal
  }

  private func sentenceAtTheEnd() -> String {
    Self.sentence(scenario.id, Self.missingAtTheEnd(missing(), refused: refused))
  }

  nonisolated static func missing(after error: any Error) -> Missing {
    switch error {
    case DemoRigError.expectedNotReached: .expected
    case DemoRigError.timedOut: .read
    default: .arranging("\(error)")
    }
  }

  /// One sentence that names the scenario and what was not reached.
  nonisolated static func sentence(_ id: String, _ missing: Missing) -> String {
    let what =
      switch missing {
      case .directory(let path): "there is no directory at \(path) to write into"
      case .devices(let error): "its simulated devices could not be made (\(error))"
      case .read: "its simulated devices were not read in time"
      case .expected: "the state it expects was not reached"
      case .arranging(let error): "arranging it failed (\(error))"
      case .window: "its window did not open"
      case .size(let actual, let wanted):
        "its window is \(Int(actual.width))×\(Int(actual.height)) pt, not "
          + "\(Int(wanted.width))×\(Int(wanted.height)) pt"
      case .activation: "the app was not active"
      case .sheet: "its sheet did not finish presenting"
      case .alert: "its alert did not finish presenting"
      case .sheetAndAlert: "its sheet and its alert did not finish presenting"
      case .dismissal: "a sheet or an alert it does not expect was still on screen"
      case .popover: "its popover did not show"
      case .signal:
        "everything it waits for was there, and no signal came to take the picture at"
      case .interrupted: "the launch was interrupted"
      case .capture(let error): error
      }
    return "ACM: scenario “\(id)” was not captured: \(what)."
  }

  private func missing() -> Missing? {
    guard window != nil else { return .window }
    guard isStaged else { return .expected }
    let sheets = NSApplication.shared.windows.filter { $0.isVisible && $0.sheetParent != nil }
    return Self.missing(
      expected: scenario.expected, wantsSnapshot: outputs.snapshot != nil,
      windowSize: window?.frame.size, wantedSize: scenario.size,
      isActive: NSApplication.shared.isActive, sheetsOnScreen: sheets.count,
      sheetsSettled: sheets.count(where: signals.isSettled), isPopoverShown: signals.isPopoverShown)
  }

  /// Takes the picture if nothing is missing. Called at every signal, in
  /// the signal's own turn of the run loop.
  private func advance() {
    guard isStaged, !isCapturing, ending != nil, missing() == nil else { return }
    isCapturing = true

    var report = DemoReport(scenario: scenario.id)
    do {
      if let snapshot = outputs.snapshot {
        let picture = try Snapshotter.image(
          expecting: Snapshotter.Presented(scenario.expected))
        // Taken: a launch that fails later does not fail on what was waited out.
        refused = nil
        report.snapshot = "\(picture.pixelsWide)x\(picture.pixelsHigh)"
        try Snapshotter.save(picture, to: snapshot)
        if let comparison = outputs.comparison(for: scenario.id),
          let reference = outputs.reference(for: scenario.id)
        {
          if FileManager.default.fileExists(atPath: reference.path) {
            try Snapshotter.save(
              try Snapshotter.sideBySide(reference: reference, build: picture), to: comparison)
            report.comparison = "written"
          } else {
            report.comparison = "no reference"
          }
        }
      }
    } catch let error as SnapshotError where Self.waitsOn(error) {
      // The next signal tries again; the launch's time limit ends the wait.
      refused = error
      isCapturing = false
      return
    } catch {
      finish(.failed(Self.sentence(scenario.id, .capture("\(error)"))))
      return
    }
    guard let dump = outputs.axDump else {
      finish(.captured(report))
      return
    }
    // After the picture: asking for the tree is not known to leave what is
    // drawn alone.
    let captured = report
    Task {
      var report = captured
      do {
        let text = try await AXDump.text()
        try FileManager.default.createDirectory(
          at: dump.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: dump, options: .atomic)
        report.elements = text.split(separator: "\n").count(where: {
          AXAudit.element(in: $0) != nil
        })
        report.violations = AXAudit.violations(in: text)
      } catch {
        finish(.failed(Self.sentence(scenario.id, .capture("\(error)"))))
        return
      }
      finish(.captured(report))
    }
  }

  private enum Outcome {
    case captured(DemoReport)
    case failed(String)
  }

  /// Hands the exit code to `run`, once.
  private func finish(_ outcome: Outcome) {
    guard let ending else { return }
    self.ending = nil
    ending.resume(returning: end(outcome))
  }

  /// Writes the report, discards the rig and gives the exit code.
  private func end(_ outcome: Outcome) -> Int32 {
    var report: DemoReport
    switch outcome {
    case .captured(let captured): report = captured
    case .failed(let message):
      report = DemoReport(scenario: scenario.id, message: message)
      FileHandle.standardError.write(Data("\(message)\n".utf8))
    }
    report.isActive = NSApplication.shared.isActive
    if !report.isActive {
      report.front = NSWorkspace.shared.frontmostApplication?.localizedName
    }
    if let url = outputs.report {
      // The report is how a script learns of a failure; one that cannot be
      // written is told the only other way there is.
      do {
        try FileManager.default.createDirectory(
          at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(report.text.utf8).write(to: url, options: .atomic)
      } catch {
        FileHandle.standardError.write(
          Data("ACM: the report at \(url.path) was not written: \(error)\n".utf8))
        close()
        return EXIT_FAILURE
      }
    }
    close()
    return report.message == nil ? EXIT_SUCCESS : EXIT_FAILURE
  }
}

extension DemoScenario.Expected {
  /// Whether the expected popover is one of the system's, in a window of
  /// its own, whose showing a launch waits for and a picture looks for. A
  /// refused name is told in a callout drawn inside the page
  /// (`FieldCalloutHost`): it is there with the page.
  var opensPopover: Bool {
    switch popover {
    case nil, .nameError: false
    case .changes, .issues, .autoSetup, .unproven: true
    }
  }
}

/// How a scenario launch went, as the lines a script reads: `key: value`.
struct DemoReport: Equatable, Sendable {
  var scenario: String
  /// The sentence of a failed launch; `nil` for one that wrote its files.
  var message: String?
  /// Whether the app was in front at the end. A picture is not taken
  /// without; a script tries once more.
  var isActive = false
  /// The picture's size in pixels, "2360x1560".
  var snapshot: String?
  /// "written", or "no reference" for a scenario the design has no frame of.
  var comparison: String?
  var elements: Int?
  var violations: [String] = []
  /// The app that was in front instead, when this one was not: what took
  /// the front from a launch whose picture was refused.
  var front: String?

  var text: String {
    var lines = [
      "scenario: \(scenario)", "result: \(message == nil ? "captured" : "failed")",
      "active: \(isActive)",
    ]
    if let message { lines.append("message: \(message)") }
    if let snapshot { lines.append("snapshot: \(snapshot)") }
    if let comparison { lines.append("comparison: \(comparison)") }
    if let elements { lines.append("elements: \(elements)") }
    lines += violations.map { "violation: \($0)" }
    if let front { lines.append("front: \(front)") }
    return lines.joined(separator: "\n") + "\n"
  }
}

/// The signals that mark a finished presentation, and the ones a launch
/// reacts to besides.
@MainActor private final class PresentationSignals: NSObject {
  /// Something that may let the picture be taken has changed: with the
  /// window it happened to, or `nil` for what is about no one window.
  var onChange: (@MainActor (_ window: ObjectIdentifier?) -> Void)?
  var onTerminate: (@MainActor () -> Void)?

  private var settled: Set<ObjectIdentifier> = []
  private var popovers: [WeakPopover] = []

  private struct WeakPopover { weak var popover: NSPopover? }

  override init() {
    super.init()
    let center = NotificationCenter.default
    for (selector, name) in [
      (#selector(windowBecameKey), NSWindow.didBecomeKeyNotification),
      (#selector(changed), NSWindow.didEndSheetNotification),
      (#selector(changed), NSWindow.didResizeNotification),
      (#selector(changed), NSApplication.didBecomeActiveNotification),
      (#selector(popoverShown), NSPopover.didShowNotification),
      (#selector(terminating), NSApplication.willTerminateNotification),
    ] {
      center.addObserver(self, selector: selector, name: name, object: nil)
    }
  }

  func stop() {
    NotificationCenter.default.removeObserver(self)
    onChange = nil
    onTerminate = nil
  }

  /// Whether `window`, a sheet or an alert, has finished presenting.
  func isSettled(_ window: NSWindow) -> Bool {
    settled.contains(ObjectIdentifier(window))
  }

  var isPopoverShown: Bool {
    popovers.contains { $0.popover?.isShown == true }
  }

  @objc private func windowBecameKey(_ notification: Notification) {
    guard let window = notification.object as? NSWindow else { return }
    let id = ObjectIdentifier(window)
    guard window.sheetParent != nil else {
      // Not a sheet: the scenario's own window, which is sized for good
      // only once it is on screen.
      changedLater(id)
      return
    }
    // The window is key before it has its place; one turn later it has.
    DispatchQueue.main.async { [weak self] in
      self?.settled.insert(id)
      self?.onChange?(id)
    }
  }

  @objc private func changed(_ notification: Notification) {
    changedLater((notification.object as? NSWindow).map(ObjectIdentifier.init))
  }

  /// The views follow a window's size, a sheet's end and the app coming to
  /// the front a turn of the main queue later.
  func changedLater(_ window: ObjectIdentifier? = nil) {
    DispatchQueue.main.async { [weak self] in self?.onChange?(window) }
  }

  @objc private func popoverShown(_ notification: Notification) {
    guard let popover = notification.object as? NSPopover else { return }
    popovers.removeAll { $0.popover == nil }
    popovers.append(WeakPopover(popover: popover))
    // In this turn: a popover does not outlast the app losing the front.
    onChange?(nil)
  }

  @objc private func terminating(_ notification: Notification) {
    onTerminate?()
  }
}

/// The window's content for a scenario launch: the app on the scenario's
/// simulated devices, or a page of the component gallery. It stages the
/// scenario, and ends the process once what was asked for is written.
public struct DemoStageView: View {
  private let session: DemoSession

  public init(session: DemoSession) {
    self.session = session
  }

  public var body: some View {
    surface
      .background(WindowReader { session.attach($0) })
      .task {
        if let exitCode = await session.run() { exit(exitCode) }
      }
  }

  @ViewBuilder private var surface: some View {
    switch session.scenario.surface {
    case .app: RootView(root: session.root, accommodations: session.accommodations)
    case .gallery(let page):
      if LightingGallery.pages.contains(page) {
        LightingGallery()
      } else {
        ComponentGallery(page: page)
      }
    }
  }
}

/// Tells which window a view is in, once it is in one.
private struct WindowReader: NSViewRepresentable {
  let found: @MainActor (NSWindow) -> Void

  init(_ found: @escaping @MainActor (NSWindow) -> Void) {
    self.found = found
  }

  func makeNSView(context: Context) -> Probe {
    Probe(found)
  }

  func updateNSView(_ view: Probe, context: Context) {}

  final class Probe: NSView {
    private let found: @MainActor (NSWindow) -> Void

    init(_ found: @escaping @MainActor (NSWindow) -> Void) {
      self.found = found
      super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let window { found(window) }
    }
  }
}
