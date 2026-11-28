import Foundation
import QuadroAppCore
import QuadroKit
import SwiftUI

/// Follows one device: readings into the history, state changes into the
/// flows, and new issues to assistive technology. It draws nothing.
struct DeviceWatcher: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @Environment(\.locale) private var locale
  @State private var announcer = IssueAnnouncer()

  init(device: DeviceModel) {
    self.device = device
  }

  /// One status report as it arrived. Two reports in a row can hold the
  /// same bytes: a fan at rest and a steady sensor. Each is a sample of its
  /// own, told apart by when it arrived.
  private struct Arrival: Equatable {
    var report: StatusReport?
    var at: Date?
  }

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
      // The report that is there when the device is first seen counts too.
      .onChange(of: Arrival(report: device.live, at: device.lastReportAt), initial: true) {
        _, arrival in
        if let report = arrival.report { root.history.append(report, serial: device.id) }
      }
      .onChange(of: device.state) { old, new in
        if new == .offline { root.history.endRun(serial: device.id) }
        root.flows.deviceChanged(device, from: old, to: new)
      }
      // The fact itself, whatever states came between: a restore that is
      // on record when the device is first read counts too.
      .onChange(of: device.unfinishedRestore, initial: true) {
        root.flows.unfinishedRestoreChanged(on: device)
      }
      .onChange(of: IssueSnapshot(device)) { old, new in
        let sentence = announcer.heard(
          from: old, to: new, device: AnnouncementPlanner.deviceName(of: device, in: root.model),
          locale: locale)
        if let sentence { root.environment.announce(sentence) }
      }
  }
}
