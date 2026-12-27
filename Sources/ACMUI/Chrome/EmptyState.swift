import QuadroAppCore
import QuadroKit
import SwiftUI

/// What the window says in place of a page, with no device whose settings
/// were read.
struct EmptyStateModel: Equatable {
  var symbol: String
  var title: String
  var text: String
  /// One line in the serial's type: the device and why it could not be
  /// read. Empty for none.
  var detail: String
  /// The title of the button that reads the device again; `nil` for none.
  var action: String?
  /// Whether the two buttons that open the app on real devices stand
  /// here: with no device in the window of a launch that offers them.
  var offersHardware = false

  static let readAgain = "Read Again"

  /// `nil` for a device that was read, whose page shows instead. `device`
  /// is the one the window shows; `hasContent` is whether its draft holds
  /// settings. A device that is read by its state and holds none is shown
  /// as one being read. One that is being read and holds settings, read
  /// again after it was attached anew, keeps its page: replacing the page
  /// for the length of a read would lose its place, its keyboard focus
  /// and what was being typed.
  static func make(device: DeviceFacts?, hasContent: Bool) -> EmptyStateModel? {
    guard let device else { return connect }
    switch device.state {
    case .unreadable(let reason):
      return EmptyStateModel(
        symbol: Symbols.warning, title: "This QUADRO could not be read",
        // And what can put settings back when this app cannot.
        text: text(reason) + " " + WayOutCopy.unreadableAgain,
        detail: "\(device.serial) · \(detail(reason))", action: readAgain)
    case .connecting, .inSync, .draftPending, .writing, .verifyFailed, .writeIncomplete,
      .offline:
      return hasContent ? nil : reading
    }
  }

  /// With no device in the window at all. The page host adds the two
  /// buttons that open the app on real devices where the launch offers
  /// them.
  static let connect = EmptyStateModel(
    symbol: Symbols.device, title: "Connect a QUADRO",
    text: "Plug the Aqua Computer QUADRO into this Mac with a USB cable."
      + " It appears in the sidebar as soon as it is found.",
    detail: "", action: nil)

  static let reading = EmptyStateModel(
    symbol: Symbols.device, title: "Reading the QUADRO…", text: "", detail: "", action: nil)

  /// A read changes nothing on the device: that much is the app's own
  /// doing and can be said. No more is said, for a write before this read
  /// may have changed the device. Whether the device answered is said only
  /// when it did.
  private static func text(_ reason: UnreadableReason) -> String {
    let answer =
      switch reason {
      case .malformed:
        "The device answered, but not in a form this app understands,"
      case .readFailed:
        "The device did not answer as expected,"
      }
    return answer
      + " so it cannot be edited or written. Reading changed nothing on it."
      + " Disconnect it and connect it again; if this repeats, its firmware may be one this"
      + " app does not understand."
  }

  /// The reason itself, without a count of attempts.
  private static func detail(_ reason: UnreadableReason) -> String {
    switch reason {
    case .readFailed(let cause):
      return cause
    case .malformed(.badChecksum):
      return "its answer is damaged (checksum mismatch)"
    case .malformed(.wrongLength(let expected, let actual)):
      return "its answer is the wrong size (\(actual) bytes, not \(expected))"
    case .malformed(.wrongReportID(let expected, let actual)):
      return "its answer is of the wrong kind (ID \(actual), not \(expected))"
    case .malformed(.unknownStructure):
      return "its answer is in a format this app does not know"
    }
  }
}

/// What the window shows with no readable device. Its buttons: "Read
/// Again" for a device that could not be read, and, with no device on a
/// launch that offers it, the two that open the app on real devices.
struct EmptyState: View {
  private let model: EmptyStateModel
  private let readAgain: () -> Void
  private let openOnHardware: (_ readOnly: Bool) -> Void
  /// Those two take no press for now.
  private let isHardwareOfferPaused: Bool

  init(
    model: EmptyStateModel, isHardwareOfferPaused: Bool = false,
    readAgain: @escaping () -> Void = {},
    openOnHardware: @escaping (_ readOnly: Bool) -> Void = { _ in }
  ) {
    self.model = model
    self.isHardwareOfferPaused = isHardwareOfferPaused
    self.readAgain = readAgain
    self.openOnHardware = openOnHardware
  }

  var body: some View {
    ContentUnavailableView {
      Label {
        Text(model.title)
      } icon: {
        Image(symbol: model.symbol)
      }
    } description: {
      if !model.text.isEmpty {
        Text(model.text)
      }
      if !model.detail.isEmpty {
        Text(model.detail)
          .font(Typography.serial)
          .textSelection(.enabled)
      }
    } actions: {
      if let action = model.action {
        Button(action, action: readAgain)
      }
      if model.offersHardware {
        Button(DemoCopy.openOnHardware) { openOnHardware(false) }
          .disabled(isHardwareOfferPaused)
        Button(DemoCopy.openReadOnly) { openOnHardware(true) }
          .disabled(isHardwareOfferPaused)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

#Preview {
  EmptyState(model: .connect)
}
