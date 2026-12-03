import SwiftUI

/// The lamp switch, built like No Sleep's: the whole row turns it on or off,
/// the switch is the picture of the state. The chip by the switch opens
/// brightness and the colours under the row. Every colour is said in words:
/// the line under the title names what the lamp shows and how bright, and each
/// palette entry carries its name.
struct LampRow: View {
    let lamp: Lamp
    @State private var paletteOpen: Bool
    /// The colours' own hover, inside the panel's.
    @State private var paletteHover: HoverField
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    init(lamp: Lamp, paletteOpen: Bool = false, paletteHover: HoverField = HoverField()) {
        self.lamp = lamp
        _paletteOpen = State(initialValue: paletteOpen)
        _paletteHover = State(initialValue: paletteHover)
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
                        .hoverLift()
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
            .buttonStyle(PanelRowButtonStyle(id: "lamp", group: "utility", dims: false))
            .environment(\.hoverTint, rimTint)
            .disabled(!lamp.canCommand)
            .overlay(alignment: .trailing) {
                if reachable {
                    ColourChip(preset: lamp.displayedSetting?.preset, open: paletteOpen) { toggle(palette: !paletteOpen) }
                        .disabled(!lamp.canCommand)
                        // Row padding, the switch, the gap between them.
                        .padding(.trailing, 10 + PerchSwitch.width + 10)
                        .padding(.bottom, 1)
                }
            }
            .glassTip("lamp", tip)
            .accessibilityRepresentation {
                Toggle("Lamp", isOn: Binding(
                    get: { lamp.displayedOn },
                    set: { value in Task { await lamp.setOn(value) } }
                ))
            }

            if paletteOpen && reachable {
                VStack(spacing: 6) {
                    BrightnessCapsule(percent: lamp.displayedSetting?.brightness ?? lamp.remembered.brightness) { percent in
                        Task { await lamp.setBrightness(percent) }
                    }
                    LampPalette(selected: lamp.displayedOn ? lamp.displayedSetting?.preset : nil, hover: paletteHover) { preset in
                        Task { await lamp.pick(preset) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 9)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        // The switch, its chip and the colours soften together.
        .hoverDims("lamp", group: "utility")
        .onReceive(NotificationCenter.default.publisher(for: .perchPanelWillOpen)) { _ in
            paletteOpen = false
            paletteHover.reset()
        }
    }

    /// While the lamp is on, the lens rim takes its colour. Decoration only:
    /// the line under the title says the colour in words. The pale whites
    /// would vanish on the light panel, so there the rim stays plain glass.
    private var rimTint: Color? {
        guard lamp.displayedOn, let preset = lamp.displayedSetting?.preset else { return nil }
        if scheme == .light && Self.luminance(preset.swatch) > 0.55 { return nil }
        return Color(hex: preset.swatch)
    }

    /// Relative luminance of an sRGB hex colour, 0 for black to 1 for white.
    static func luminance(_ hex: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let c = Double((hex >> shift) & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }

    private var reachable: Bool { lamp.reading?.canCommand == true }

    private func toggle(palette open: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.9)) { paletteOpen = open }
    }

    /// What the row cannot say itself: why it is unreachable, or what a
    /// click turns on.
    private var tip: String? {
        switch lamp.reading {
        case .noSignal: "The bridge cannot hear the lamp"
        case .bridgeOffline: "The lamp bridge is not answering"
        case .off: "Turns on at \(Self.describe(lamp.remembered))"
        default: nil
        }
    }

    @ViewBuilder private var detail: some View {
        if let pending = lamp.pending {
            Text(pending == .off ? "Turning off…"
                 : lamp.reading?.isOn == true ? "\(Self.describe(pending.setting))…"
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
        case let .on(setting): Self.describe(setting)
        }
    }

    private static func describe(_ setting: LampSetting?) -> String {
        guard let setting else { return "On" }
        return "\(setting.preset.longName) · \(setting.brightness)%"
    }
}

/// The current colour as a swatch, and a chevron that says it opens.
private struct ColourChip: View {
    static let width: CGFloat = 34
    static let height: CGFloat = 19

    let preset: LampPreset?
    let open: Bool
    let action: () -> Void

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
            .background(Capsule().fill(open ? Color.rowPress : Color.meterTrack))
            .overlay(Capsule().strokeBorder(Color.panelStroke, lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(ChipLiftStyle())
        .glassTip("lamp.chip", "Brightness and colour")
        .accessibilityLabel("Brightness and colour, \(preset?.longName ?? "other")")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}

/// Brightness as a Control Center capsule: the fill is the level, the number
/// beside it says it. The fill follows the pointer 1:1 and the lamp hears only
/// the release, so a drag is one command.
private struct BrightnessCapsule: View {
    let percent: Int
    let commit: (Int) -> Void
    @State private var dragging: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 22
    private static let range = LampSetting.range

    private var shown: Int { dragging ?? percent }

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                let fill = max(Self.height, geo.size.width * CGFloat(shown) / 100)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.meterTrack)
                    Capsule().fill(Color.meterFill).frame(width: fill)
                    Image(systemName: shown < 50 ? "sun.min.fill" : "sun.max.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(fill > 26 ? Color.panelBase : Color.inkMuted)
                        .frame(width: Self.height)
                        .contentTransition(.symbolEffect(.replace))
                }
                .overlay(Capsule().strokeBorder(Color.panelStroke, lineWidth: 0.5))
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragging = Self.percent(at: $0.location.x, width: geo.size.width) }
                        .onEnded { value in
                            let final = Self.percent(at: value.location.x, width: geo.size.width)
                            dragging = nil
                            if final != percent { commit(final) }
                        }
                )
            }
            .frame(height: Self.height)

            Text("\(shown)%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.inkMuted)
                .frame(width: 34, alignment: .trailing)
        }
        // Only a change from elsewhere glides; under the pointer it is 1:1.
        .animation(dragging == nil && !reduceMotion ? .spring(response: 0.25, dampingFraction: 1) : nil, value: shown)
        .accessibilityElement()
        .accessibilityLabel("Brightness")
        .accessibilityValue("\(shown) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: commit(LampSetting.clamp(percent + 10))
            case .decrement: commit(LampSetting.clamp(percent - 10))
            @unknown default: break
            }
        }
    }

    private static func percent(at x: CGFloat, width: CGFloat) -> Int {
        LampSetting.clamp(Int((x / max(width, 1) * 100).rounded()))
    }
}

/// The six presets, two rows of three, each a name beside its swatch. The one
/// the lamp shows sits in a solid ink chip in heavier type, as Send to marks
/// its choice.
private struct LampPalette: View {
    let selected: LampPreset?
    let hover: HoverField
    let pick: (LampPreset) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(LampPreset.allCases, id: \.self) { preset in
                PaletteEntry(preset: preset, on: preset == selected) { pick(preset) }
            }
        }
        .hoverSurface(hover)
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.meterTrack.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.panelStroke, lineWidth: 0.5))
    }
}

private struct PaletteEntry: View {
    let preset: LampPreset
    let on: Bool
    let action: () -> Void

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
                    .fill(on ? Color.meterFill : .clear)
            }
        }
        .buttonStyle(ChipButtonStyle(id: preset.rawValue))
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

/// A lone chip: it grows a touch under the pointer and gives under a press.
/// No fill changes; the panel's lens stays with the row.
private struct ChipLiftStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipLiftBody(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct ChipLiftBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scale: CGFloat = reduceMotion ? 1 : isPressed ? 0.95 : hovered ? 1.06 : 1
        label
            .scaleEffect(scale)
            .animation(.spring(response: 0.2, dampingFraction: 0.9), value: scale)
            .onHover { hovered = $0 }
    }
}
