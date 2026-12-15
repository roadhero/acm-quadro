import Foundation
import QuadroAppCore
import QuadroKit

/// The rows and progress of the write sheet: six rows from the seven steps
/// of a pass, and one bar for each pass of the plan that runs.
public struct WriteSheetModel: Equatable, Sendable {
  public enum RowState: Equatable, Sendable { case pending, active, done }

  public struct Row: Equatable, Sendable, Identifiable {
    /// 0...5, in the order the steps run.
    public var id: Int
    public var name: String
    /// "automatic backup", "fixed 4-second pause" (the pause is the save
    /// delay of the write); `nil` for the others.
    public var note: String?
    public var state: RowState

    public init(id: Int, name: String, note: String?, state: RowState) {
      self.id = id
      self.name = name
      self.note = note
      self.state = state
    }
  }

  public struct Pass: Equatable, Sendable, Identifiable {
    public var id: Int
    /// "Pass 1 of 2 · Settings".
    public var label: String
    /// 0...1: the share of the pass's six rows that are done.
    public var fraction: Double

    public init(id: Int, label: String, fraction: Double) {
      self.id = id
      self.label = label
      self.fraction = fraction
    }
  }

  public var title: String
  public var paragraphs: [String]
  public var passes: [Pass]
  /// The rows of the pass that is running.
  public var rows: [Row]
  public var isDone: Bool
  /// How long each pass waits before its save: the pause its row names and
  /// its bar fills over.
  public var pause: Duration

  public init(
    title: String, paragraphs: [String], passes: [Pass], rows: [Row], isDone: Bool,
    pause: Duration = AppEnvironment.defaultSaveDelay
  ) {
    self.title = title
    self.paragraphs = paragraphs
    self.passes = passes
    self.rows = rows
    self.isDone = isDone
    self.pause = pause
  }

  /// The six rows. The initial read is part of "Backing up".
  static let rowNames = [
    "Backing up", "Writing", "Checking", "Waiting before saving", "Saving to permanent memory",
    "Verifying",
  ]

  /// The sheet while `plan` runs and `progress` is its latest step, or,
  /// with `done`, after it was written and verified. `label` is the
  /// device's label, for the title. Passes and their count are the plan's,
  /// that is what is actually sent: a names-only write is one pass.
  /// `saveDelay` is the wait before the save of the environment the device
  /// is written with; without one, the delay an environment starts with.
  /// `changedLighting`: the write changed the lighting. Done, the sheet
  /// then says that the app cannot see the LEDs; while the write runs it
  /// says nothing of the strip.
  public static func make(
    plan: WritePlan, progress: WriteProgress?, done: Bool, label: String? = nil,
    saveDelay: Duration = AppEnvironment.defaultSaveDelay, changedLighting: Bool = false
  ) -> WriteSheetModel {
    let count = plan.passes.count
    let current = progress.flatMap { plan.passes.firstIndex(of: $0.report) }
    let activeRow = progress.map { row(of: $0.step) }

    let passes = plan.passes.enumerated().map { index, report in
      var fraction = 0.0
      if done {
        fraction = 1
      } else if let current, let activeRow {
        if index < current {
          fraction = 1
        } else if index == current {
          fraction = Double(activeRow) / Double(rowNames.count)
        }
      }
      return Pass(
        id: index,
        label: "Part \(index + 1) of \(count) · \(report == .config ? "Settings" : "Names")",
        fraction: fraction)
    }

    let rows = rowNames.enumerated().map { index, name in
      let state: RowState
      if done {
        state = .done
      } else if let activeRow {
        state = index < activeRow ? .done : index == activeRow ? .active : .pending
      } else {
        state = .pending
      }
      let note: String? =
        switch index {
        case 0: "automatic backup"
        case 3: pauseNote(saveDelay)
        default: nil
        }
      return Row(id: index, name: name, note: note, state: state)
    }

    let device = if let label, !label.isEmpty { "“\(label)”" } else { "the QUADRO" }
    let paragraphs: [String]
    if done {
      paragraphs =
        ["After saving, the device read back exactly what was written."]
        + (changedLighting ? [LightingCopy.cannotSeeTheLEDs] : [])
    } else {
      paragraphs = [
        "Keep the QUADRO connected: the write cannot be interrupted."
          + (count > 1 ? " Names are written separately, so the steps run twice." : "")
      ]
    }
    return WriteSheetModel(
      title: done ? "Written and verified" : "Writing to \(device)…", paragraphs: paragraphs,
      passes: passes, rows: rows, isDone: done, pause: saveDelay)
  }

  /// The pause in seconds when it is a whole number of them to the tenth,
  /// and at least one: 4 for 4 s and for the rig's 4.001 s. `nil` for a
  /// pause that cannot be named so: 3.8 s, half a second, none.
  static func pauseSeconds(_ saveDelay: Duration) -> Int? {
    let tenths = Int((saveDelay / .milliseconds(100)).rounded())
    guard tenths >= 10, tenths % 10 == 0 else { return nil }
    return tenths / 10
  }

  /// "fixed 4-second pause", or "fixed pause" for one that is not a whole
  /// number of seconds: it is not named as if it were.
  static func pauseNote(_ saveDelay: Duration) -> String {
    pauseSeconds(saveDelay).map { "fixed \($0)-second pause" } ?? "fixed pause"
  }

  /// "Fan 1 now reports 49.2 % fan power, 1579 rpm.": the live reading
  /// after the write, to one decimal. `nil` for a fan `live` does not have.
  public static func nowReports(fan: Int, live: StatusReport, locale: Locale) -> String? {
    let fans = live.fans
    guard fans.indices.contains(fan) else { return nil }
    let power = ReadingFormat.power(fans[fan].power, locale: locale)
    return "\(FieldLabels.fan(fan)) is now at \(power)\u{00A0}% fan power, \(fans[fan].rpm)\u{00A0}rpm."
  }

  /// The sentence on the backups a write saved, from their titles, oldest
  /// first: as many as were actually saved, which is one for a single pass
  /// and for a restore. `nil` when none was saved.
  public static func backupsSaved(_ titles: [String], plan: WritePlan) -> String? {
    let quoted = titles.map { "“\($0)”" }
    switch quoted.count {
    case 0:
      return nil
    case 1:
      return "One backup was saved: \(quoted[0])."
    case 2 where plan.passes == [.config, .names] && !plan.isRestore:
      return "Two backups were saved: \(quoted[0]) before the settings and \(quoted[1])"
        + " before the names."
    default:
      return "\(quoted.count) backups were saved: \(quoted.joined(separator: ", "))."
    }
  }

  /// The row a step belongs to.
  static func row(of step: WriteStep) -> Int {
    switch step {
    case .reading, .backingUp: 0
    case .writing: 1
    case .verifyingWrite: 2
    case .waiting: 3
    case .saving: 4
    case .verifyingSave: 5
    }
  }
}
