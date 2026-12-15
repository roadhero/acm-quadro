import QuadroKit
import SwiftUI

/// The primitive components in every state, one page per gallery frame.
///
/// The four pages hold the same rows. The window's appearance, which the
/// scenario sets, decides light or dark; the page decides Increase Contrast
/// for the theme's colours and outlines, so they show without the system
/// setting being on.
struct ComponentGallery: View {
  private let page: Int

  @State private var number = 35
  @State private var invalidNumber = 120
  @State private var sensor = 0
  @State private var isOn = true
  @State private var isOff = false
  @State private var level = 0.55
  @State private var mode = 1

  init(page: Int) {
    self.page = page
  }

  private var settings: DisplayAccommodations { Self.settings(forPage: page) }

  /// Pages 3 and 4 are the Increase Contrast frames.
  nonisolated static func settings(forPage page: Int) -> DisplayAccommodations {
    DisplayAccommodations(increaseContrast: (3...4).contains(page))
  }

  var body: some View {
    HStack(alignment: .top, spacing: Metrics.pageBottomPadding) {
      VStack(alignment: .leading, spacing: 16) {
        focusRow
        buttonsRow
        fieldsRow
        togglesRow
        rowsRow
      }
      .frame(width: Self.column, alignment: .leading)
      VStack(alignment: .leading, spacing: 16) {
        tonesRow
        markersRow
        historyRow
        coloursRow
        notes
      }
      .frame(width: Self.column, alignment: .leading)
    }
    .font(Typography.body)
    .monospacedDigit()
    .padding(Metrics.pagePadding)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .windowBackgroundColor))
    .environment(\.accessibilitySettings, settings)
  }

  private static let column: CGFloat = 548
  private static let sampleCurve = Curve(
    temperatures: Array(stride(from: 2000, through: 6050, by: 270)),
    outputs: [
      2000, 2200, 2500, 2800, 3300, 3800, 4800, 4800, 5300, 5900, 6500, 7200, 7900, 8500, 9300,
      10000,
    ])
  /// The same curve after Auto Setup gave it a steeper start.
  private static let sampleDraft = Curve(
    temperatures: sampleCurve.temperatures,
    outputs: [
      3000, 3600, 4200, 4800, 5400, 6000, 6500, 7000, 7400, 7800, 8200, 8600, 9000, 9400, 9700,
      10000,
    ])
  /// A full history that swings by 0.6 °C.
  private static let sampleHistory = (0..<Sparkline.capacity).map { index in
    3250 + Int((sin(Double(index) / 9) * 30).rounded())
  }

  // MARK: - Rows

  private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: Metrics.gap) {
      Text(title)
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(.secondary)
      content()
    }
  }

  private var focusRow: some View {
    row("Focus ring: the system's, in the system accent") {
      HStack(spacing: 12) {
        numberField($number)
        Button("Revert") {}
        Toggle("Switch", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        Text("field · button · switch").font(Typography.caption).foregroundStyle(.secondary)
      }
    }
  }

  private var buttonsRow: some View {
    row("Buttons: default, normal, disabled, small (in status rows and banners), symbol only") {
      HStack(spacing: 12) {
        Button("Write to Device") {}.buttonStyle(.borderedProminent)
        Button("Revert") {}
        Button("Write to Device") {}.disabled(true)
        SmallButton(label: "Show") {}
        SmallButton(label: "Show") {}.disabled(true)
        SmallButton(symbol: Symbols.undo, label: "Undo") {}
        SmallButton(symbol: Symbols.redo, label: "Redo") {}
      }
    }
  }

  private var fieldsRow: some View {
    row("Field with stepper: normal, disabled, invalid · pop-up button") {
      HStack(spacing: 12) {
        stepperField($number)
        Text("%").foregroundStyle(.secondary)
        stepperField(.constant(30)).disabled(true)
        stepperField($invalidNumber)
          .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5)
              .strokeBorder(Theme.blocked(settings), lineWidth: 1)
              .frame(width: Metrics.shortField)
          }
        Picker("Source sensor", selection: $sensor) {
          Text("Sensor 1 — Water in · 32.7 °C").tag(0)
          Text("Sensor 2 — Water out · 34.8 °C").tag(1)
        }
        .labelsHidden()
        .frame(maxWidth: 220)
      }
    }
  }

  private var togglesRow: some View {
    row("Switch on, off · slider · segmented control") {
      HStack(spacing: 12) {
        Toggle("On", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        Toggle("Off", isOn: $isOff).toggleStyle(.switch).labelsHidden()
        Slider(value: $level).frame(width: 120).accessibilityLabel("Level")
        Picker("Mode", selection: $mode) {
          Text("Target Temperature").tag(0)
          Text("Curve").tag(1)
          Text("Follow Fan").tag(2)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }
    }
  }

  private var rowsRow: some View {
    row("Rows: selected table row · selected curve row · sidebar row · popover") {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 16) {
            Text("23 Nov 2026")
            Text("14:02:11")
            Text("1034")
            Spacer(minLength: 0)
          }
          .foregroundStyle(.white)
          .padding(.horizontal, Metrics.gap)
          .frame(height: Metrics.row)
          .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))

          HStack(spacing: 12) {
            Text("8").foregroundStyle(.secondary)
            Text("38.9")
            Text("48")
            Spacer(minLength: 0)
          }
          .padding(.horizontal, Metrics.gap)
          .frame(height: Metrics.row)
          .background(Color(nsColor: .quaternarySystemFill))
          .overlay(alignment: .leading) { Color.accentColor.frame(width: 2) }

          HStack(spacing: Metrics.gap) {
            Image(symbol: Symbols.fan).foregroundStyle(.secondary)
            Text("Fan 1")
            Text("Front intake").foregroundStyle(.secondary)
            Spacer(minLength: 0)
            ToneSymbol(tone: .warning)
            CountBadge(count: 4)
          }
          .padding(.horizontal, Metrics.gap)
          .frame(height: Metrics.sidebarRow)
          .tintedSurface(.neutral)
        }
        .frame(width: 250)

        Card {
          Text(
            "\(Text("\(UnprovenMarker.title).").fontWeight(.semibold)) Location confirmed, but the value is not yet confirmed on the device."
          )
          .font(Typography.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 12)
          .padding(.vertical, Metrics.gap)
          .frame(width: Metrics.unprovenPopover, alignment: .leading)
        }
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
      }
    }
  }

  private var tonesRow: some View {
    row("Blocked · warning · neutral · clear: shape and colour both differ") {
      VStack(alignment: .leading, spacing: 4) {
        StatusRow(
          tone: .blocked, head: "Cannot write: Minimum power is above maximum power.", text: ""
        ) {
          SmallButton(label: "Show") {}
        }
        StatusRow(tone: .warning, head: "This fan can stop where the curve reaches 0 %.", text: "")
        StatusRow(
          tone: .neutral, head: "Disconnected.",
          text: "Showing the settings read at 14:02:11. Editing is paused; your changes are kept.")
        StatusRow(tone: .clear, head: "No problems on this page.", text: "")
        Text("Blocked: above maximum power (90 %).")
          .font(Typography.caption)
          .foregroundStyle(Theme.blocked(settings))
          .padding(.leading, 12)
        Text("Warning: with Hold minimum power off, the fan can stop where the curve reaches 0 %.")
          .font(Typography.caption)
          .foregroundStyle(Theme.warning)
          .padding(.leading, 12)
      }
    }
  }

  private var markersRow: some View {
    row("Modified · unproven · unverified firmware · device and prediction") {
      VStack(alignment: .leading, spacing: Metrics.gap) {
        HStack(spacing: 12) {
          HStack(spacing: 6) {
            ChangedDot()
            Text("Maximum power")
          }
          HStack(spacing: 6) {
            ChangedDot()
            Text("4 changes").fontWeight(.semibold)
          }
          .padding(.horizontal, 10)
          .frame(height: Metrics.row)
          .overlay {
            RoundedRectangle(cornerRadius: Metrics.pillRadius).strokeBorder(.primary, lineWidth: 1)
          }
          HStack(spacing: 0) {
            Text("Fallback power")
            UnprovenMarker {}
          }
          HStack(spacing: 4) {
            Path { line in
              line.move(to: CGPoint(x: 0, y: 1))
              line.addLine(to: CGPoint(x: 16, y: 1))
            }
            .stroke(Theme.deviceLine(settings), style: StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
            .frame(width: 16, height: 2)
            Image(symbol: Symbols.dot).font(.system(size: 8))
            Text("Device")
          }
          HStack(spacing: 4) {
            Rectangle().fill(Theme.curve).frame(width: 12, height: 2)
            Image(symbol: Symbols.ring).font(.system(size: 8, weight: .bold))
            Text("After write")
          }
        }
        .fixedSize()
        Banner(
          text:
            "This firmware is unverified. Writing may leave the device misconfigured or non-functional."
        )
      }
    }
  }

  private var historyRow: some View {
    row("Sensor history · curve on device and in the draft") {
      HStack(spacing: 24) {
        Sparkline(samples: Self.sampleHistory)
        CurveThumbnail(device: Self.sampleCurve, draft: Self.sampleDraft)
          .frame(width: 200)
        Text("Fan power %").font(Typography.caption).foregroundStyle(Theme.axisText(settings))
      }
    }
  }

  private var coloursRow: some View {
    row("Colour roles") {
      Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: Metrics.gap) {
        GridRow {
          swatch(Color.accentColor, "System accent: default button, switch, selection")
          swatch(Theme.curve, "Curve and fan-power axis (fixed)")
          swatch(Theme.curveFill(settings), "Area under the curve")
          swatch(Theme.deviceLine(settings), "“On device” line")
        }
        GridRow {
          swatch(Color.primary, "Ink: text, modified dot, device dot")
          swatch(Color.secondary, "Secondary text, units")
          swatch(Theme.warning, "Warning")
          swatch(Theme.blocked(settings), "Blocked")
        }
        GridRow {
          swatch(Theme.clear(settings), "Clear")
          swatch(Theme.card, "Card")
          swatch(Theme.fill(for: .warning, settings), "Warning fill")
          swatch(Theme.fill(for: .blocked, settings), "Blocked fill")
        }
      }
    }
  }

  private var notes: some View {
    Text(
      "Type: 15 title and the two key readings · 13 body · 12 secondary values · 11 captions, ticks, headers. Spacing on a 4/8 grid; rows 24, 28, 48."
    )
    .font(Typography.caption)
    .foregroundStyle(.secondary)
    .fixedSize(horizontal: false, vertical: true)
  }

  // MARK: - Pieces

  private func numberField(_ value: Binding<Int>) -> some View {
    TextField("Value", value: value, format: .number)
      .labelsHidden()
      // A hidden label is hidden from assistive technology too.
      .accessibilityLabel("Value")
      .multilineTextAlignment(.trailing)
      .textFieldStyle(.roundedBorder)
      .frame(width: Metrics.shortField)
  }

  private func stepperField(_ value: Binding<Int>) -> some View {
    HStack(spacing: 4) {
      numberField(value)
      Stepper("Value", value: value).labelsHidden()
    }
  }

  private func swatch(_ colour: Color?, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      RoundedRectangle(cornerRadius: 4)
        .fill(colour ?? .clear)
        .frame(height: Metrics.row)
        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.separator, lineWidth: 1) }
      Text(label)
        .font(Typography.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

#Preview("Light") {
  ComponentGallery(page: 1).frame(width: 1180, height: 780)
}

#Preview("Increase Contrast") {
  ComponentGallery(page: 3).frame(width: 1180, height: 780)
}
