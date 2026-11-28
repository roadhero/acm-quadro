/// One report as a HID report descriptor declares it.
public struct DeclaredReport: Equatable, Sendable {
  public enum Kind: Sendable { case input, output, feature }

  public var kind: Kind
  /// 0 when the descriptor does not number its reports.
  public var id: UInt8
  /// The report on the wire: its fields rounded up to whole bytes, plus the
  /// ID byte when `id` is not 0.
  public var byteLength: Int
}

/// Reads the report sizes out of a HID report descriptor
/// (Device Class Definition for HID 1.11, section 6.2.2).
public enum HIDDescriptor {
  /// Item prefix bytes with the two size bits cleared.
  private enum Item {
    static let input: UInt8 = 0x80
    static let output: UInt8 = 0x90
    static let feature: UInt8 = 0xB0
    static let reportSize: UInt8 = 0x74
    static let reportID: UInt8 = 0x84
    static let reportCount: UInt8 = 0x94
    static let push: UInt8 = 0xA4
    static let pop: UInt8 = 0xB4
    /// The whole prefix byte of a long item.
    static let long: UInt8 = 0xFE
  }

  /// The global items that decide how many bits a main item adds, and to
  /// which report.
  private struct Globals {
    var reportSize = 0
    var reportCount = 0
    var reportID: UInt8 = 0
  }

  /// The declared reports in the order the descriptor first mentions them.
  /// A descriptor that ends inside an item yields what came before it.
  public static func reports(_ descriptor: [UInt8]) -> [DeclaredReport] {
    var globals = Globals()
    var pushed: [Globals] = []
    var order: [(kind: DeclaredReport.Kind, id: UInt8)] = []
    var bits: [DeclaredReport.Kind: [UInt8: Int]] = [:]

    var index = 0
    while index < descriptor.count {
      let prefix = descriptor[index]

      if prefix == Item.long {
        // Prefix, data size, long item tag, data.
        guard index + 1 < descriptor.count else { break }
        index += 3 + Int(descriptor[index + 1])
        continue
      }

      // A size field of 3 means four data bytes.
      let dataCount = [0, 1, 2, 4][Int(prefix & 0x03)]
      let dataStart = index + 1
      guard dataStart + dataCount <= descriptor.count else { break }
      // Little-endian; the three values read here are unsigned.
      let value = descriptor[dataStart..<dataStart + dataCount].reversed().reduce(0) {
        $0 << 8 | Int($1)
      }
      index = dataStart + dataCount

      let kind: DeclaredReport.Kind
      switch prefix & 0xFC {
      case Item.reportSize:
        globals.reportSize = value
        continue
      case Item.reportCount:
        globals.reportCount = value
        continue
      case Item.reportID:
        globals.reportID = UInt8(truncatingIfNeeded: value)
        continue
      case Item.push:
        pushed.append(globals)
        continue
      case Item.pop:
        globals = pushed.popLast() ?? globals
        continue
      case Item.input: kind = .input
      case Item.output: kind = .output
      case Item.feature: kind = .feature
      default:
        continue
      }

      if bits[kind]?[globals.reportID] == nil {
        order.append((kind, globals.reportID))
      }
      // Four-byte size and count can declare more bits than an Int holds;
      // such a report saturates instead of trapping.
      let (added, productOverflow) = globals.reportSize.multipliedReportingOverflow(
        by: globals.reportCount)
      let (total, sumOverflow) = (bits[kind]?[globals.reportID] ?? 0).addingReportingOverflow(
        added)
      bits[kind, default: [:]][globals.reportID] =
        productOverflow || sumOverflow ? Int.max : total
    }

    return order.map { kind, id in
      let total = bits[kind]?[id] ?? 0
      return DeclaredReport(
        kind: kind, id: id, byteLength: total / 8 + (total % 8 == 0 ? 0 : 1) + (id == 0 ? 0 : 1))
    }
  }
}
