import QuadroAppCore

/// The titles of Undo and Redo.
public enum EditCopy {
  /// "Undo Maximum Power"; "Undo" with nothing to undo.
  public static func menuTitle(undo label: EditLabel?) -> String {
    title("Undo", label)
  }

  /// "Redo Maximum Power"; "Redo" with nothing to redo.
  public static func menuTitle(redo label: EditLabel?) -> String {
    title("Redo", label)
  }

  private static func title(_ verb: String, _ label: EditLabel?) -> String {
    guard let label else { return verb }
    return "\(verb) \(name(label))"
  }

  /// What a step did, in title case.
  private static func name(_ label: EditLabel) -> String {
    switch label {
    case .field(.fan(_, .name)): "Fan Name"
    // A drag or a run of nudges: both values of the point in one step.
    case .curvePoint(_, let point): "Move of Point \(point + 1)"
    case .field(let field):
      FieldLabels.label(field).split(separator: " ")
        .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    case .autoSetup: "Auto Setup"
    case .applyPreset(_, let name): "Apply Preset “\(name)”"
    case .speed: "Controller Speed"
    case .revert: "Revert to Device"
    }
  }
}
