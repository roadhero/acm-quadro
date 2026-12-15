import QuadroAppCore
import SwiftUI

/// What "LEDs on the strip" takes: a whole number of LEDs a strip can
/// have.
enum StripLengthEntry {
  /// The number `text` stands for; `nil` for anything else.
  static func number(_ text: String) -> Int? {
    guard let number = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
      StripLengths.range.contains(number)
    else { return nil }
    return number
  }

  /// Why a number that was entered is not the strip's; `nil` once it is.
  /// It is kept by the app alone: no draft, no undo, nothing sent.
  @MainActor static func store(_ text: String, for serial: String, in lengths: StripLengths)
    -> String?
  {
    guard let number = number(text) else { return LightingCopy.ledsOnTheStripRefused }
    guard number != lengths.length(for: serial) else { return nil }
    do throws(StoreError) {
      try lengths.setLength(number, for: serial)
      return nil
    } catch {
      switch error {
      case .io(let reason), .malformed(let reason):
        return BackupActions.because(LightingCopy.ledsOnTheStripNotSaved, reason)
      case .invalidSerial, .nameEmpty, .nameTooLong, .nameTaken, .notFound:
        return LightingCopy.ledsOnTheStripNotSaved + "."
      }
    }
  }

  /// One LED more or fewer, within what a strip can have.
  static func stepped(_ length: Int, by step: Int) -> Int {
    min(max(length + step, StripLengths.range.lowerBound), StripLengths.range.upperBound)
  }
}

/// "LEDs on the strip": how many LEDs the person says are connected. The
/// app cannot tell, and the number is for the preview only: it is no
/// setting of the device, so the row has no changed dot, is not undone and
/// is in no review. While the device is away the row is disabled with the
/// rest of the page.
struct StripLengthRow: View {
  private let device: DeviceModel
  @Environment(AppRoot.self) private var root
  @State private var text = ""
  @FocusState private var isFocused: Bool
  @State private var token: WindowState.EditToken?

  init(device: DeviceModel) {
    self.device = device
  }

  private var lengths: StripLengths { root.model.stripLengths }
  private var stored: Int { lengths.length(for: device.id) }

  var body: some View {
    FormRow(label: LightingCopy.ledsOnTheStrip, caption: LightingCopy.ledsOnTheStripCaption) {
      HStack(spacing: 3) {
        TextField(LightingCopy.ledsOnTheStrip, text: $text)
          .textFieldStyle(.roundedBorder)
          .labelsHidden()
          .multilineTextAlignment(.trailing)
          .monospacedDigit()
          .frame(width: Metrics.numberField)
          .focused($isFocused)
          .onSubmit { enter() }
          .onExitCommand { text = String(stored) }
          .onChange(of: isFocused) { _, focused in
            if focused {
              register()
            } else {
              enter()
              unregister()
            }
          }
          .accessibilityLabel(LightingCopy.ledsOnTheStrip)
          .accessibilityHint(LightingCopy.ledsOnTheStripCaption)
        Stepper(
          LightingCopy.ledsOnTheStrip,
          onIncrement: { step(1) }, onDecrement: { step(-1) }
        )
        .labelsHidden()
        .accessibilityHidden(true)
      }
    }
    .onChange(of: stored, initial: true) { _, stored in text = String(stored) }
    .onDisappear { unregister() }
  }

  /// The field is the window's field being edited while it has the
  /// keyboard: what is typed is entered before a command or a change of
  /// page acts, and a number that is refused keeps the page. The number is
  /// no part of the draft, so it is no typed text of the draft and its undo
  /// is the field's own.
  private func register() {
    token = root.window.registerEdit(
      commit: { enter() }, hasTypedText: { false }, ownsUndo: true)
  }

  private func unregister() {
    if let token { root.window.unregisterEdit(token) }
    token = nil
  }

  private func step(_ by: Int) {
    text = String(StripLengthEntry.stepped(StripLengthEntry.number(text) ?? stored, by: by))
    enter()
  }

  /// What is not a strip's number is said in the page's row, and the
  /// field shows the stored number again.
  private func enter() {
    if let refusal = StripLengthEntry.store(text, for: device.id, in: lengths) {
      root.window.notice = .refused(refusal)
    }
    text = String(stored)
  }
}
