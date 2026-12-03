import SwiftUI

/// The lamp switch, built like No Sleep's: the whole row turns it on or off,
/// the switch is the picture of the state. The chip by the switch opens the
/// colours under the row. Every colour is said in words: the line under the
/// title names what the lamp shows, and each palette entry carries its name.
struct LampRow: View {
    let lamp: Lamp
    @State private var paletteOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(lamp: Lamp, paletteOpen: Bool = false) {
        self.lamp = lamp
        _paletteOpen = State(initialValue: paletteOpen)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                Task { await lamp.setOn(!lamp.displayedOn) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: lamp.displayedOn ? "lightbulb.fill" : "lightbulb")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(lamp.displayedOn ? Color.ink : Color.inkMuted)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 20)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Lamp")
                            .font(.rowTitle)
                        detail
                            .font(.rowMeta)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    // The chip's place; the chip itself sits over the row so
                    // its click is its own.
                    Color.clear.frame(width: ColourChip.width, height: ColourChip.height)

                    PerchSwitch(isOn: lamp.displayedOn)
                        .opacity(reachable ? 1 : 0.4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PanelRowButtonStyle())
            .disabled(!lamp.canCommand)
            .overlay(alignment: .trailing) {
                if reachable {
                    ColourChip(preset: lamp.displayedPreset, open: paletteOpen) { toggle(palette: !paletteOpen) }
                        .disabled(!lamp.canCommand)
                        // Row padding, the switch, the gap between them.
                        .padding(.trailing, 10 + PerchSwitch.width + 10)
                        .padding(.bottom, 1)
                }
            }
            .help(help)
            .accessibilityRepresentation {
                Toggle("Lamp", isOn: Binding(
                    get: { lamp.displayedOn },
                    set: { value in Task { await lamp.setOn(value) } }
                ))
            }

            if paletteOpen && reachable {
                LampPalette(selected: lamp.displayedOn ? lamp.displayedPreset : nil) { preset in
                    toggle(palette: false)
                    Task { await lamp.pick(preset) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 9)
                .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .perchPanelWillOpen)) { _ in
            paletteOpen = false
        }
    }

    private var reachable: Bool { lamp.reading?.canCommand == true }

    private func toggle(palette open: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { paletteOpen = open }
    }

    private var help: String {
        switch lamp.reading {
        case .noSignal: "The bridge cannot hear the lamp. Is it plugged in?"
        case .bridgeOffline: "The lamp bridge on this Mac is not answering."
        default: lamp.displayedOn ? "Click to turn the lamp off." : "Turn the lamp on, warm white unless a colour was picked."
        }
    }

    @ViewBuilder private var detail: some View {
        if let pending = lamp.pending {
            Text(pending == .off ? "Turning off…"
                 : lamp.reading?.isOn == true ? "Changing to \(pending.preset?.longName ?? "colour")…"
                 : "Turning on…")
                .foregroundStyle(Color.inkFaint)
        } else if let problem = lamp.problem {
            Label(problem, systemImage: "exclamationmark.triangle")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(Color.alert)
        } else {
            Text(stateLine)
                .foregroundStyle(Color.inkFaint)
        }
    }

    private var stateLine: String {
        switch lamp.reading {
        case nil: "Reading…"
        case .bridgeOffline: "Bridge offline"
        case .noSignal: "No signal"
        case .off: "Off"
        case let .on(preset): preset?.longName ?? "On"
        }
    }
}

/// The current colour as a swatch, and a chevron that says it opens.
private struct ColourChip: View {
    static let width: CGFloat = 34
    static let height: CGFloat = 19

    let preset: LampPreset?
    let open: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Swatch(preset: preset)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Color.inkMuted)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .frame(width: Self.width, height: Self.height)
            .background(Capsule().fill(hovered || open ? Color.rowPress : Color.meterTrack))
            .overlay(Capsule().strokeBorder(Color.panelStroke, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Colour")
        .accessibilityLabel("Colour, \(preset?.longName ?? "other")")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// The six presets, two rows of three, each a name beside its swatch. The one
/// the lamp shows sits in a solid ink chip in heavier type, as Send to marks
/// its choice.
private struct LampPalette: View {
    let selected: LampPreset?
    let pick: (LampPreset) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(LampPreset.allCases, id: \.self) { preset in
                PaletteEntry(preset: preset, on: preset == selected) { pick(preset) }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.meterTrack.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.panelStroke, lineWidth: 0.5))
    }
}

private struct PaletteEntry: View {
    let preset: LampPreset
    let on: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Swatch(preset: preset)
                Text(preset.name)
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.panelBase : Color.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(on ? Color.meterFill : (hovered ? Color.rowHover : .clear))
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(preset.longName)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A preset's colour in a dot, ringed so the pale whites hold their edge on
/// either panel. A colour no preset names is a hollow ring.
private struct Swatch: View {
    let preset: LampPreset?

    var body: some View {
        Circle()
            .fill(preset.map { Color(hex: $0.swatch) } ?? .clear)
            .overlay(Circle().strokeBorder(preset == nil ? Color.inkMuted : Color.panelStroke, lineWidth: preset == nil ? 1 : 0.75))
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }
}
