import Foundation
import Synchronization

/// The one lock that keeps programs apart on a QUADRO: a program that
/// writes to a device holds it alone, programs that only read hold it
/// together, and neither starts while the other kind holds it. A read that
/// lands behind another program's set is refused by the device and can
/// leave it refusing everything, so readers are kept from writers too.
///
/// It is the kernel's advisory lock (`flock`) on one file, taken without
/// waiting. The kernel releases it when the process that holds it ends,
/// however it ends, so there is no lock of a dead process to take over.
/// Beside the lock file each holder leaves a small file that says who it
/// is, for the sentence a refused program prints. Those files decide
/// nothing: one left by a process that has ended is ignored and removed.
///
/// The lock is held for as long as the value lives.
public final class DeviceLock: Sendable {
  public enum Mode: String, Sendable, Codable {
    /// For a program that only reads devices.
    case shared
    /// For a program that may write to a device.
    case exclusive
  }

  /// A program that holds the lock, as it described itself.
  public struct Holder: Equatable, Sendable, Codable {
    public var pid: Int32
    /// The program's name: `ACM`, `quadro-bench`.
    public var program: String
    public var mode: Mode
    /// When it took the lock.
    public var since: Date

    public init(pid: Int32, program: String, mode: Mode, since: Date) {
      self.pid = pid
      self.program = program
      self.mode = mode
      self.since = since
    }
  }

  public enum Refusal: Error, Equatable, Sendable {
    /// Another program holds the lock. The holders that have said who they
    /// are, ordered by when they took it; none when a holder has not
    /// written its file yet or could not.
    case held([Holder])
    /// The lock file cannot be used: its directory cannot be made, or the
    /// file cannot be opened or locked. Nothing says whether another
    /// program is on a device, so nothing may be opened.
    case unavailable(String)
  }

  private static let lockName = "device.lock"
  private static let holdersName = "device.lock.d"

  /// The lock file in `directory`.
  public static func file(in directory: URL) -> URL {
    directory.appendingPathComponent(lockName, isDirectory: false)
  }

  /// `~/Library/Application Support/ACM`: the one directory every program
  /// takes the lock in, wherever it keeps its own files.
  public static var standardDirectory: URL {
    let support =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support", isDirectory: true)
    return support.appendingPathComponent("ACM", isDirectory: true)
  }

  private let descriptor: Int32
  /// The file that says who holds the lock; `nil` when it could not be
  /// written.
  private let holderFile: URL?

  private init(descriptor: Int32, holderFile: URL?) {
    self.descriptor = descriptor
    self.holderFile = holderFile
  }

  deinit {
    if let holderFile { try? FileManager.default.removeItem(at: holderFile) }
    // Closing the descriptor releases the lock.
    close(descriptor)
  }

  /// Takes the lock in `directory` for `program`, or says why not, at once:
  /// it never waits. `directory` is made if it is missing.
  public static func take(
    _ mode: Mode, in directory: URL, program: String, now: Date
  ) throws(Refusal) -> DeviceLock {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
      throw .unavailable(error.localizedDescription)
    }
    let descriptor = open(file(in: directory).path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
    guard descriptor >= 0 else { throw .unavailable(String(cString: strerror(errno))) }

    let operation = (mode == .exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB
    guard flock(descriptor, operation) == 0 else {
      let reason = errno
      close(descriptor)
      guard reason == EWOULDBLOCK else { throw .unavailable(String(cString: strerror(reason))) }
      throw .held(holders(in: directory, removingAll: false))
    }

    // Alone on the lock, every holder file there is was left behind.
    _ = holders(in: directory, removingAll: mode == .exclusive)
    let holder = Holder(pid: getpid(), program: program, mode: mode, since: now)
    return DeviceLock(descriptor: descriptor, holderFile: write(holder, in: directory))
  }

  // MARK: - Holder files

  /// Counts the locks this process has taken, for the names of their
  /// holder files.
  private static let taken = Atomic<Int>(0)

  /// The names of the holder files this process has written in this run.
  /// Any other file under its pid was left by a process that has ended and
  /// had the same pid: the pid is alive, the holder is not.
  private static let written = Mutex<Set<String>>([])

  /// The holders that have a file in `directory` and are still running,
  /// ordered by when they took the lock: by the second they said, then by
  /// process, then by the order in which that process took them, which the
  /// file's name carries. The order is total, so it is the same every
  /// time. A file of a process that has ended is removed, also when its
  /// pid is this process's by now, and so is one that cannot be read; with
  /// `removingAll`, every file is.
  private static func holders(in directory: URL, removingAll: Bool) -> [Holder] {
    let folder = directory.appendingPathComponent(holdersName, isDirectory: true)
    let files =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    var holders: [(holder: Holder, order: Int, name: String)] = []
    for file in files where file.pathExtension == "json" {
      let holder = (try? Data(contentsOf: file)).flatMap {
        try? decoder.decode(Holder.self, from: $0)
      }
      let isLeftover =
        holder?.pid == getpid() && !written.withLock { $0.contains(file.lastPathComponent) }
      if let holder, !removingAll, !isLeftover, isRunning(holder.pid) {
        let name = file.deletingPathExtension().lastPathComponent
        // `<pid>-<n>`; a file named otherwise comes after those, by name.
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        let order = (parts.count == 2 ? Int(parts[1]) : nil) ?? Int.max
        holders.append((holder, order, name))
      } else {
        try? FileManager.default.removeItem(at: file)
      }
    }
    return
      holders
      .sorted {
        ($0.holder.since, $0.holder.pid, $0.order, $0.name)
          < ($1.holder.since, $1.holder.pid, $1.order, $1.name)
      }
      .map(\.holder)
  }

  /// Writes the file that names `holder`; `nil` when it cannot be written.
  /// The lock is held all the same: a refused program then cannot say by
  /// whom.
  private static func write(_ holder: Holder, in directory: URL) -> URL? {
    let folder = directory.appendingPathComponent(holdersName, isDirectory: true)
    // The process can hold the lock more than once, each with its own
    // file, numbered in the order they were taken. A file of that name is
    // one a process with this pid left behind, and is replaced.
    let number = taken.add(1, ordering: .sequentiallyConsistent).newValue
    let file = folder.appendingPathComponent("\(holder.pid)-\(number).json")
    // Before the file is there: a listing must never find it unknown.
    _ = written.withLock { $0.insert(file.lastPathComponent) }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try encoder.encode(holder).write(to: file, options: .atomic)
      return file
    } catch {
      return nil
    }
  }

  /// Whether a process with `pid` exists. One that exists and may not be
  /// signalled counts.
  private static func isRunning(_ pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    return kill(pid, 0) == 0 || errno == EPERM
  }

  private static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }

  private static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

extension DeviceLock.Refusal {
  /// What `program` prints when it was refused the lock in `directory` and
  /// has opened nothing. Times are given in `timeZone`.
  public func sentence(for program: String, in directory: URL, timeZone: TimeZone) -> String {
    switch self {
    case .held(let holders):
      guard !holders.isEmpty else {
        return "\(program): the QUADRO is in use by another program. "
          + "Quit it and start again; nothing was opened."
      }
      let named = holders.map { holder in
        let doing = holder.mode == .exclusive ? "writing" : "reading"
        let since = Self.time(holder.since, timeZone)
        return "\(holder.program) (pid \(holder.pid), \(doing) since \(since))"
      }
      let list =
        named.count == 1
        ? named[0] : named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1]
      return "\(program): the QUADRO is in use by \(list). "
        + "Quit \(holders.count == 1 ? "it" : "them") and start again; nothing was opened."
    case .unavailable(let reason):
      return "\(program): the lock file \(DeviceLock.file(in: directory).path) cannot be used "
        + "(\(reason)); nothing was opened."
    }
  }

  /// `05:16:02`, whatever the locale.
  private static func time(_ date: Date, _ timeZone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
    return [parts.hour, parts.minute, parts.second]
      .map { value in
        let digits = String(value ?? 0)
        return digits.count < 2 ? "0" + digits : digits
      }
      .joined(separator: ":")
  }
}
