import SwiftUI

/// Hover without boxes. The hovered item keeps full strength while its
/// neighbours soften, and one thin tick glides along the surface's left edge
/// to the item under the pointer. Nothing is filled behind anything, and
/// nothing runs while nothing is hovered.
@Observable
final class HoverField {
    private(set) var hovered: String?
    private(set) var hoveredGroup: String?
    @ObservationIgnored let frozen: Bool
    /// Leaving one item and entering the next crosses the gap between them.
    /// The exit waits this long so the tick glides across instead of blinking.
    @ObservationIgnored private var leaving: Task<Void, Never>?

    init() { frozen = false }

    #if DEBUG
    /// For the preview harness: a fixed hover, deaf to the real pointer.
    init(frozen hovered: String?, group: String?) {
        self.hovered = hovered
        hoveredGroup = hovered == nil ? nil : group
        frozen = true
    }
    #endif

    func move(_ id: String, group: String) {
        guard !frozen else { return }
        leaving?.cancel()
        leaving = nil
        if hovered != id {
            hovered = id
            hoveredGroup = group
        }
    }

    func leave(_ id: String) {
        guard !frozen, hovered == id else { return }
        leaving?.cancel()
        leaving = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let self, self.hovered == id else { return }
            self.hovered = nil
            self.hoveredGroup = nil
        }
    }

    /// The panel reopened: whatever was under the pointer when it closed is gone.
    func reset() {
        guard !frozen else { return }
        leaving?.cancel()
        hovered = nil
        hoveredGroup = nil
    }
}

/// Where an item's tick sits: its height, how far in from the item's left
/// edge, and, for tall items, how far down from the top (else centred).
struct TickSpec: Equatable {
    var height: CGFloat
    var inset: CGFloat
    var top: CGFloat?

    static let row = TickSpec(height: 15, inset: 3)
    static let card = TickSpec(height: 15, inset: 3, top: 18)
    static let chip = TickSpec(height: 12, inset: 2)
}

extension EnvironmentValues {
    @Entry var hoverField: HoverField?
    /// The tick's colour while this item is hovered: the lamp's, while it is on.
    @Entry var hoverTint: Color?
    /// True inside the item under the pointer, for its icon's lift.
    @Entry var focusHovered = false
}

private struct HoverTarget {
    let anchor: Anchor<CGRect>
    let tick: TickSpec?
    let tint: Color?
}

private struct HoverTargetsKey: PreferenceKey {
    static var defaultValue: [String: HoverTarget] { [:] }

    static func reduce(value: inout [String: HoverTarget], nextValue: () -> [String: HoverTarget]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Draws the tick for every `hoverItem` inside, and keeps them from the
    /// surface around this one.
    func hoverSurface(_ field: HoverField) -> some View {
        environment(\.hoverField, field)
            .backgroundPreferenceValue(HoverTargetsKey.self) { targets in
                GeometryReader { proxy in
                    HoverTick(field: field, targets: targets, proxy: proxy)
                }
            }
            .transformPreference(HoverTargetsKey.self) { $0 = [:] }
    }

    /// Tracks the pointer over this item. `tick: nil` lifts the item without
    /// moving the tick to it.
    func hoverItem(_ id: String, group: String, tick: TickSpec?) -> some View {
        modifier(HoverItem(id: id, group: group, tick: tick))
    }

    /// Softens this view while another item of its group is hovered.
    func hoverDims(_ id: String, group: String) -> some View {
        modifier(HoverDims(id: id, group: group))
    }

    /// The icon of the hovered item steps forward a little.
    func hoverLift() -> some View {
        modifier(HoverLift())
    }
}

private struct HoverItem: ViewModifier {
    let id: String
    let group: String
    let tick: TickSpec?
    @Environment(\.hoverField) private var field
    @Environment(\.hoverTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .environment(\.focusHovered, field?.hovered == id)
            .anchorPreference(key: HoverTargetsKey.self, value: .bounds) {
                [id: HoverTarget(anchor: $0, tick: tick, tint: tint)]
            }
            .onHover { inside in
                if inside && isEnabled { field?.move(id, group: group) } else { field?.leave(id) }
            }
    }
}

private struct HoverDims: ViewModifier {
    let id: String
    let group: String
    @Environment(\.hoverField) private var field
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let dimmed = field?.hoveredGroup == group && field?.hovered != id
        content
            .opacity(dimmed ? 0.66 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: dimmed)
    }
}

private struct HoverLift: ViewModifier {
    @Environment(\.focusHovered) private var hovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let lifted = hovered && !reduceMotion
        content
            .scaleEffect(lifted ? 1.07 : 1)
            .offset(x: lifted ? 1.5 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: lifted)
    }
}

/// A full-width panel row: the whole row is the target. It sinks a little
/// under a press; hover dims its neighbours and brings the tick.
struct PanelRowButtonStyle: ButtonStyle {
    let id: String
    let group: String
    var tick: TickSpec = .row
    /// Off when the row's section dims as a whole, chip and palette included.
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        PressBody(id: id, group: group, tick: tick, dims: dims, hoverScale: 1, pressScale: 0.985,
                  isPressed: configuration.isPressed,
                  label: configuration.label
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 11))
    }
}

/// A small chip on a surface of chips, like a lamp colour: it grows a touch
/// under the pointer and gives under a press.
struct ChipButtonStyle: ButtonStyle {
    let id: String
    var group = "palette"

    func makeBody(configuration: Configuration) -> some View {
        PressBody(id: id, group: group, tick: .chip, dims: true, hoverScale: 1.03, pressScale: 0.97,
                  isPressed: configuration.isPressed, label: configuration.label)
    }
}

private struct PressBody<Label: View>: View {
    let id: String
    let group: String
    let tick: TickSpec
    let dims: Bool
    let hoverScale: CGFloat
    let pressScale: CGFloat
    let isPressed: Bool
    let label: Label
    @Environment(\.hoverField) private var field
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = field?.hovered == id
        let scale: CGFloat = reduceMotion ? 1 : isPressed ? pressScale : hovered ? hoverScale : 1
        label
            .scaleEffect(scale)
            .animation(.spring(response: 0.2, dampingFraction: 0.9), value: scale)
            .contentShape(Rectangle())
            .hoverItem(id, group: group, tick: tick)
            .modifier(OptionalDims(id: id, group: group, on: dims))
    }
}

private struct OptionalDims: ViewModifier {
    let id: String
    let group: String
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.hoverDims(id, group: group) } else { content }
    }
}

/// The tick: a 2 pt capsule at the left edge of the hovered item. It rises
/// in where the pointer enters, glides between items on a spring, and fades
/// on the way out. With Reduce Motion it only appears and disappears.
private struct HoverTick: View {
    let field: HoverField
    let targets: [String: HoverTarget]
    let proxy: GeometryProxy

    @State private var spot: CGPoint = .zero
    @State private var height: CGFloat = 15
    @State private var tint: Color?
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Placement: Equatable {
        let spot: CGPoint
        let height: CGFloat
    }

    private var target: HoverTarget? { field.hovered.flatMap { targets[$0] } }

    private var placement: Placement? {
        guard let target, let tick = target.tick else { return nil }
        let rect = proxy[target.anchor]
        return Placement(spot: CGPoint(x: rect.minX + tick.inset + 1, y: tick.top.map { rect.minY + $0 } ?? rect.midY),
                         height: tick.height)
    }

    var body: some View {
        Capsule()
            .fill(tint ?? Color.hoverTick)
            .frame(width: 2, height: height)
            .scaleEffect(x: 1, y: visible || reduceMotion ? 1 : 0.6)
            .opacity(visible ? 1 : 0)
            .position(spot)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: placement, initial: true) { _, new in show(new, tint: target?.tint) }
            .onChange(of: target?.tint) { _, new in
                withAnimation(reduceMotion || field.frozen ? nil : .easeOut(duration: 0.16)) { tint = new }
            }
    }

    private func show(_ new: Placement?, tint newTint: Color?) {
        let instant = reduceMotion || field.frozen
        guard let new else {
            withAnimation(instant ? nil : .easeOut(duration: 0.18)) { visible = false }
            return
        }
        if visible && !instant {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                spot = new.spot
                height = new.height
                tint = newTint
            }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            spot = new.spot
            height = new.height
            tint = newTint
        }
        withAnimation(instant ? nil : .easeOut(duration: 0.16)) { visible = true }
    }
}
