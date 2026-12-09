import IOKit
import QuadroKit

/// Where the serial a device is listed under comes from.
///
/// A device is filed under the serial of its status report: backups, the
/// record of unsaved reports and the model that writes to it all use that
/// one. The system's serial property is taken instead of waiting for a
/// report only when it is in the same printed form; in any other form the
/// device would be listed under a name its own reports contradict.
enum ListedSerial {
  /// `property` when it is a serial in printed form, `NNNNN-NNNNN`.
  /// Otherwise `nil`: the serial is to be read from a status report.
  static func printed(_ property: String?) -> String? {
    guard let property, StatusReport.isPrintedSerial(property) else { return nil }
    return property
  }

  /// The serial in the first status report `transport` delivers.
  static func fromStatus(of transport: some QuadroTransport) async throws -> String {
    try StatusReport(validating: try await transport.nextStatus()).serial
  }
}

/// The matched devices of a provider, by IOKit service, and which of them
/// are listed. Bookkeeping only: it opens, reads and closes nothing.
struct DeviceTable<Transport: AnyObject> {
  struct Entry {
    var locationID: Int
    var transport: Transport
    /// `nil` while the serial is still being read from a status report.
    var serial: String?
    /// This stay of the device: made when it was matched.
    var attachment = AttachmentID()
  }

  /// A device as it is listed.
  struct Listed {
    var serial: String
    var locationID: Int
    var transport: Transport
    var attachment: AttachmentID
  }

  private var entries: [io_service_t: Entry] = [:]

  func contains(service: io_service_t) -> Bool {
    entries[service] != nil
  }

  /// Takes a matched device. Returns whether it is listed at once; if not,
  /// its serial is to be read from a status report and handed to
  /// `setSerial`.
  mutating func add(
    service: io_service_t, locationID: Int?, transport: Transport, serialProperty: String?
  ) -> Bool {
    let serial = ListedSerial.printed(serialProperty)
    entries[service] = Entry(locationID: locationID ?? 0, transport: transport, serial: serial)
    return serial != nil
  }

  /// Lists the device under `serial`. Returns `false`, and changes nothing,
  /// when the service is gone or is another device by now than the one
  /// `transport` was opened for.
  mutating func setSerial(
    _ serial: String, service: io_service_t, transport: Transport
  ) -> Bool {
    guard entries[service]?.transport === transport else { return false }
    entries[service]?.serial = serial
    return true
  }

  /// Drops the device, if `transport` is still the one opened for it.
  mutating func leaveOut(service: io_service_t, transport: Transport) {
    if entries[service]?.transport === transport {
      entries[service] = nil
    }
  }

  /// Drops the device at `service` and returns its transport.
  mutating func remove(service: io_service_t) -> Transport? {
    entries.removeValue(forKey: service)?.transport
  }

  /// The devices whose serial is known, ordered by serial, then by port.
  var listed: [Listed] {
    entries.values
      .compactMap { entry in
        entry.serial.map {
          Listed(
            serial: $0, locationID: entry.locationID, transport: entry.transport,
            attachment: entry.attachment)
        }
      }
      .sorted { ($0.serial, $0.locationID) < ($1.serial, $1.locationID) }
  }

  /// The listed devices as a provider publishes them, in the order of
  /// `listed`, each with the attachment it was matched with: the same in
  /// every list for as long as the device stays.
  func attached() -> [AttachedDevice] where Transport: QuadroTransport {
    listed.map {
      AttachedDevice(id: $0.serial, transport: $0.transport, attachment: $0.attachment)
    }
  }
}
