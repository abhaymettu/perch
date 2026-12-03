import SwiftUI

/// One glass highlight per surface instead of a box per row. Items publish
/// their bounds; the surface draws a single pill behind them that springs
/// from item to item, with a sheen and a rim that brighten where the pointer
/// is, as light catches frosted glass. Nothing runs while nothing is hovered:
/// the pointer drives every frame, and there is no timer.
@Observable
final class HoverField {
    private(set) var hovered: String?
    private(set) var pressed: String?
    /// The pointer in the hovered item's own space.
    private(set) var point: CGPoint = .zero
    @ObservationIgnored let frozen: Bool
    /// Leaving one item and entering the next crosses the gap between them.
    /// The exit waits this long so the pill glides across instead of blinking.
    @ObservationIgnored private var leaving: Task<Void, Never>?

    init() { frozen = false }

    #if DEBUG
    /// For the preview harness: a fixed hover, deaf to the real pointer.
    init(frozen hovered: String?, at point: CGPoint = CGPoint(x: 120, y: 18)) {
        self.hovered = hovered
        self.point = point
        frozen = true
    }
    #endif

    func move(_ id: String, to point: CGPoint) {
        guard !frozen else { return }
        leaving?.cancel()
        leaving = nil
        if hovered != id { hovered = id }
        self.point = point
    }

    func leave(_ id: String) {
        guard !frozen, hovered == id else { return }
        leaving?.cancel()
        leaving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let self, self.hovered == id else { return }
            self.hovered = nil
            self.pressed = nil
        }
    }

    func press(_ id: String, _ down: Bool) {
        guard !frozen else { return }
        if down { pressed = id } else if pressed == id { pressed = nil }
    }

    /// The panel reopened: whatever was under the pointer when it closed is gone.
    func reset() {
        guard !frozen else { return }
        leaving?.cancel()
        hovered = nil
        pressed = nil
    }
}

extension EnvironmentValues {
    @Entry var hoverField: HoverField?
    /// A hue the hovered glass picks up faintly: the lamp's colour while it is on.
    @Entry var hoverTint: Color?
}

private struct HoverTarget {
    let anchor: Anchor<CGRect>
    let radius: CGFloat
    let tint: Color?
}

private struct HoverTargetsKey: PreferenceKey {
    static var defaultValue: [String: HoverTarget] { [:] }

    static func reduce(value: inout [String: HoverTarget], nextValue: () -> [String: HoverTarget]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Draws the glass for every `hoverItem` inside, and keeps them from the
    /// surface around this one.
    func hoverSurface(_ field: HoverField) -> some View {
        environment(\.hoverField, field)
            .backgroundPreferenceValue(HoverTargetsKey.self) { targets in
                GeometryReader { proxy in
                    HoverGlass(field: field, targets: targets, proxy: proxy)
                }
            }
            .transformPreference(HoverTargetsKey.self) { $0 = [:] }
    }

    func hoverItem(_ id: String, radius: CGFloat) -> some View {
        modifier(HoverItem(id: id, radius: radius))
    }
}

private struct HoverItem: ViewModifier {
    let id: String
    let radius: CGFloat
    @Environment(\.hoverField) private var field
    @Environment(\.hoverTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .anchorPreference(key: HoverTargetsKey.self, value: .bounds) {
                [id: HoverTarget(anchor: $0, radius: radius, tint: tint)]
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(point) where isEnabled: field?.move(id, to: point)
                case .active, .ended: field?.leave(id)
                }
            }
    }
}

/// A pressable item on a glass surface: it sinks a little under the pointer,
/// and so does its glass.
struct GlassButtonStyle: ButtonStyle {
    let id: String
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(id: id, radius: radius, label: configuration.label, isPressed: configuration.isPressed)
    }
}

/// A full-width panel row: one target, on the panel's glass.
struct PanelRowButtonStyle: ButtonStyle {
    let id: String

    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(id: id, radius: 8, label: configuration.label
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 11), isPressed: configuration.isPressed)
    }
}

private struct GlassButtonBody<Label: View>: View {
    let id: String
    let radius: CGFloat
    let label: Label
    let isPressed: Bool
    @Environment(\.hoverField) private var field
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(isPressed && !reduceMotion ? 0.985 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.9), value: isPressed)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .hoverItem(id, radius: radius)
            .onChange(of: isPressed) { _, down in field?.press(id, down) }
    }
}

/// The pill. It appears where the pointer enters (a short fade up from 98%),
/// springs between items, and dissolves on the way out. With Reduce Motion it
/// only fades, and the light stays put instead of following the pointer.
private struct HoverGlass: View {
    let field: HoverField
    let targets: [String: HoverTarget]
    let proxy: GeometryProxy

    @State private var frame: CGRect = .zero
    @State private var radius: CGFloat = 8
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var target: HoverTarget? { field.hovered.flatMap { targets[$0] } }

    var body: some View {
        let target = target
        let pressed = field.pressed != nil && field.pressed == field.hovered
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let light = lightPoint
        let reach = max(frame.width, frame.height)

        ZStack {
            shape.fill(pressed ? Color.rowPress : Color.hoverGlass)
            shape.fill(RadialGradient(colors: [.hoverSheen, .hoverSheen.opacity(0)], center: light,
                                      startRadius: 0, endRadius: reach * 0.55))
            if let tint = target?.tint {
                shape.fill(RadialGradient(colors: [tint.opacity(scheme == .dark ? 0.10 : 0.12), tint.opacity(0)],
                                          center: light, startRadius: 0, endRadius: reach * 0.7))
            }
            shape.strokeBorder(RadialGradient(colors: [.hoverRimLit, .hoverRim], center: light,
                                              startRadius: 0, endRadius: reach * 0.45),
                               lineWidth: scheme == .dark ? 0.75 : 1)
        }
        .frame(width: frame.width, height: frame.height)
        .scaleEffect(visible ? (pressed && !reduceMotion ? 0.985 : 1) : (reduceMotion ? 1 : 0.98))
        .opacity(visible ? 1 : 0)
        .animation(.spring(response: 0.2, dampingFraction: 0.9), value: pressed)
        .position(x: frame.midX, y: frame.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: target.map { proxy[$0.anchor] }, initial: true) { _, rect in
            show(rect, radius: target?.radius ?? radius)
        }
    }

    /// Where the light sits on the glass: under the pointer, or along the top
    /// edge when motion is reduced.
    private var lightPoint: UnitPoint {
        guard !reduceMotion, frame.width > 0, frame.height > 0 else { return UnitPoint(x: 0.5, y: 0) }
        return UnitPoint(x: min(max(field.point.x / frame.width, 0), 1),
                         y: min(max(field.point.y / frame.height, 0), 1))
    }

    private func show(_ rect: CGRect?, radius newRadius: CGFloat) {
        guard let rect else {
            withAnimation(field.frozen ? nil : .easeOut(duration: 0.18)) { visible = false }
            return
        }
        if visible && !reduceMotion {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                frame = rect
                radius = newRadius
            }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            frame = rect
            radius = newRadius
        }
        withAnimation(field.frozen ? nil : .easeOut(duration: 0.14)) { visible = true }
    }
}
