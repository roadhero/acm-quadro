import QuadroAppCore
import QuadroKit
import SwiftUI

/// The colours of an effect's list as a row of numbered wells, with "+"
/// and "−". "+" is not there at the effect's most and "−" not at its
/// least. "−" and ⌫ remove the list's last colour; its slot keeps what it
/// holds, so "+" brings it back. ← and → move between the wells.
struct ColourList: View {
  let device: DeviceModel
  let zone: Int
  /// Whether the wells may have their hex beside them. Where the row is
  /// too narrow for the hexes, they are the wells' help tags alone.
  var showsHex = true
  /// Whether the list takes edits now. Without them the wells still open,
  /// so that what a colour saves as can be read, and nothing else acts.
  var takesEdits = true

  @State private var open: Int?
  @FocusState private var focused: Int?

  private var list: ColourListEditing { ColourListEditing(draft: device.draft, zone: zone) }

  /// "Colour 2": the well's number in the list, from 1. Words only, so
  /// the models that are built off the main actor can ask for it.
  nonisolated static func label(_ index: Int) -> String { "Colour \(index + 1)" }

  var body: some View {
    let slots = list.slots
    Group {
      if showsHex {
        // With the hexes where they fit, else without: a hex is whole on
        // one line or not shown.
        ViewThatFits(in: .horizontal) {
          row(showsHex: true)
          row(showsHex: false)
        }
      } else {
        row(showsHex: false)
      }
    }
    .onMoveCommand { direction in
      guard let focused, let at = slots.firstIndex(of: focused) else { return }
      switch direction {
      case .left where at > 0: self.focused = slots[at - 1]
      case .right where at < slots.count - 1: self.focused = slots[at + 1]
      default: break
      }
    }
    .onDeleteCommand {
      if takesEdits, Self.deleteRemoves(focused: focused, of: list.slots) { removeLast() }
    }
  }

  private func row(showsHex: Bool) -> some View {
    let list = list
    let slots = list.slots
    return HStack(spacing: 8) {
      ForEach(Array(slots.enumerated()), id: \.element) { index, slot in
        well(index: index, slot: slot, showsHex: showsHex)
      }
      if list.canAdd {
        SmallButton(symbol: Symbols.add, label: LightingCopy.addColour) { list.add() }
          .disabled(!takesEdits)
      }
      if list.canRemove {
        SmallButton(
          symbol: Symbols.remove, label: LightingCopy.removeColour(slots.count),
          help: LightingCopy.removeColourHelp(slots.count)
        ) {
          removeLast()
        }
        .disabled(!takesEdits)
      }
    }
  }

  /// Whether ⌫ removes a colour: with the keyboard on the list's last
  /// colour, which is the one "−" removes. On any other colour it does
  /// nothing, so that no key takes away a colour other than the one under
  /// the keyboard.
  static func deleteRemoves(focused: Int?, of slots: [Int]) -> Bool {
    focused != nil && focused == slots.last
  }

  private func removeLast() {
    let last = list.slots.last
    guard list.removeLast() else { return }
    if open == last { open = nil }
    if focused == last { focused = list.slots.last }
  }

  @ViewBuilder private func well(index: Int, slot: Int, showsHex: Bool) -> some View {
    let editing = ColourEditing(draft: device.draft, zone: zone, slot: slot)
    if let value = editing.value {
      VStack(spacing: 2) {
        ColourWell(label: Self.label(index), colour: value, showsHex: showsHex) { open = slot }
          .focused($focused, equals: slot)
          .rootedPopover(
            isPresented: Binding(
              get: { open == slot }, set: { isShown in if !isShown, open == slot { open = nil } }),
            arrowEdge: .bottom
          ) {
            ColourPopover(title: Self.label(index), device: device, zone: zone, slot: slot)
              .disabled(!takesEdits)
          }
        Text("\(index + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
          .accessibilityHidden(true)
      }
    }
  }
}
