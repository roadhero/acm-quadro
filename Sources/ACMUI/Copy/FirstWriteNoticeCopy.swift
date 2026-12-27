/// The notice before the first write to a unit of real hardware, and again
/// on a firmware it was not accepted for on that unit. Nothing is added to
/// the words and nothing is widened, in particular not what has been
/// tested.
public enum FirstWriteNoticeCopy {
  public static let title = "Before you write to the device"

  public static let paragraphs = [
    "ACM is unofficial software. It is not made or supported by Aqua Computer.",
    "Writing changes settings stored in the QUADRO. A wrong setting can stop a fan or keep it"
      + " from running, and components can then overheat.",
    "ACM stores a backup of the current settings before it writes, and it can restore that"
      + " backup.",
    "Writing has been tested on one unit with firmware 1034. Other units and other firmware"
      + " versions have not been tested.",
    "You use ACM at your own risk.",
  ]

  /// Read first, before the paragraphs, and only when the notice stands
  /// for a write that changes the lighting.
  public static let lightingFirst =
    "This write changes lighting settings. Lighting has not been tested on an LED strip:"
    + " its settings are not yet confirmed."

  public static let cancel = "Cancel"
  public static let confirm = "I understand, write"

  /// Under the name and version in the About panel, and nothing else
  /// about the vendor.
  public static let about = "Unofficial. Not affiliated with Aqua Computer GmbH & Co. KG."
}
