/// What the window says while its devices are simulated: the launch without
/// flags, and `--demo`.
public enum DemoCopy {
  /// The banner above every page, and the last paragraph of the write
  /// sheet. It is the app's own doing and so a fact: the simulated device
  /// is all a write reaches.
  public static let banner = "Demo device — simulated. Nothing is sent to a QUADRO."
  /// The word beside the device's name in the sidebar.
  public static let tag = "Demo"
}

/// What the window on the demo device says of opening the app on real
/// devices: the two buttons beside the banner, the question before the
/// app is opened again, and what is said when it did not open.
extension DemoCopy {
  /// Opens the app on real devices, to read them and to write.
  public static let openOnHardware = "Open on Hardware…"
  /// Opens it to read them only.
  public static let openReadOnly = "Open Read-Only…"

  /// The question behind either button. It says what the app does once
  /// it is open there, and what does not come along. Cancel is the
  /// default.
  static func openOnHardwareQuestion(readOnly: Bool) -> AlertText {
    let reach =
      readOnly
      ? "The app opens again and reads every QUADRO connected to this Mac. It sends them"
        + " nothing: every command that writes or restores is disabled."
      : "The app opens again and reads every QUADRO connected to this Mac. It can then write"
        + " to them: a write there changes the settings of the device."
    return AlertText(
      title: readOnly ? "Open ACM on real hardware, read-only?" : "Open ACM on real hardware?",
      paragraphs: [
        reach,
        "This window on the demo device closes once the app has opened there. Changes made on"
          + " the demo device are not carried over.",
      ],
      buttons: [
        .init(title: "Cancel", action: .dismiss),
        .init(
          title: readOnly ? "Open Read-Only" : "Open on Hardware",
          action: .openOnHardware(readOnly: readOnly)),
      ], defaultButton: 0)
  }

  /// The app did not open on real devices. Why is not known here: a
  /// launch that another program keeps off the devices ends without a
  /// window, and so does one that fails otherwise. Only of this window
  /// is it said that nothing was sent: the other launch may have got as
  /// far as reading a device. With `bundleMissing` nothing was started,
  /// and no other program is brought into it.
  static func notOpenedOnHardware(bundleMissing: Bool) -> AlertText {
    AlertText(
      title: "The app did not open on the QUADRO",
      paragraphs: [
        (bundleMissing
          ? "The app is no longer where it was opened from, so it could not be opened again."
          : "Another program may be using it.")
          + " This window stays on the demo device and sent nothing to a QUADRO."
      ],
      buttons: [.init(title: "OK", action: .dismiss)], defaultButton: 0)
  }
}
