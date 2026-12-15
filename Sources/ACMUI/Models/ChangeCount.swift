import QuadroAppCore

extension Array where Element == FieldChange {
  /// What the person counts: derived (follower) changes are none, the 32
  /// curve fields of one fan are one. A mode holds its leader, so a mode
  /// with its leader is one as well.
  public var countedChanges: Int {
    var fansWithChangedCurve: Set<Int> = []
    var count = 0
    for change in self where !change.isDerived {
      switch change.field {
      case .fan(let fan, .curveTemperature), .fan(let fan, .curveOutput):
        if fansWithChangedCurve.insert(fan).inserted { count += 1 }
      case .fan, .sensorOffset, .sensorName, .strip, .light:
        count += 1
      }
    }
    return count
  }
}
