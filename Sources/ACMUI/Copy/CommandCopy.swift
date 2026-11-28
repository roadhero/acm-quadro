/// The sentences the menu commands and the quit guard put in the status row.
public enum CommandCopy {
  /// Quitting, or closing the window, while a write runs.
  public static let quitWhileWriting =
    "Wait for the write to finish before quitting or closing the window."

  /// Import Backup… with no window to show the file panel on.
  public static let importNeedsAWindow =
    "Open the app's window to choose a backup to import."
}
