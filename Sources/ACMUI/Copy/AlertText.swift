/// An alert as text: what a native alert shows, and what a test quotes.
public struct AlertText: Equatable, Sendable {
  public struct Button: Equatable, Sendable {
    public var title: String
    public var action: AlertAction
    public var isDestructive: Bool

    public init(title: String, action: AlertAction, isDestructive: Bool = false) {
      self.title = title
      self.action = action
      self.isDestructive = isDestructive
    }
  }

  public var title: String
  public var paragraphs: [String]
  public var buttons: [Button]
  /// The index in `buttons` of the one Return presses.
  public var defaultButton: Int

  public init(title: String, paragraphs: [String], buttons: [Button], defaultButton: Int) {
    self.title = title
    self.paragraphs = paragraphs
    self.buttons = buttons
    self.defaultButton = defaultButton
  }
}
