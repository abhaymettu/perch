import SwiftUI

/// Hover as clear glass. At rest everything is at full strength. Under the
/// pointer the item keeps it and lifts a hair while its neighbours recede,
/// and one clear lens, all rim and almost no body, glides to it with a glint
/// where the pointer is. Tooltips are glass too, and wait a moment. Nothing
/// runs while nothing is hovered.
@Observable
final class HoverField {
    private(set) var hovered: String?
    private(set) var hoveredGroup: String?
    /// The pointer in the surface's space, while it is over the surface.
    private(set) var point: CGPoint?
    /// The item whose tooltip shows, and where the pointer was when it opened.
    private(set) var tip: String?
    private(set) var tipPoint: CGPoint = .zero
    @ObservationIgnored let frozen: Bool
    /// Leaving one item and entering the next crosses the gap between them.
    /// The exit waits this long so the lens glides across instead of blinking.
    @ObservationIgnored private var leaving: Task<Void, Never>?
    /// Items with a tooltip under the pointer, outermost first.
    @ObservationIgnored private var tipStack: [String] = []
    @ObservationIgnored private var tipping: Task<Void, Never>?

    static let tipDelay: Duration = .milliseconds(350)

    init() { frozen = false }

    #if DEBUG
    /// For the preview harness: a fixed hover, deaf to the real pointer.
    init(frozen hovered: String?, group: String?, point: CGPoint? = nil, tip: String? = nil) {
        self.hovered = hovered
        hoveredGroup = hovered == nil ? nil : group
        self.point = point
        self.tip = tip
        tipPoint = point ?? .zero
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

    func track(_ point: CGPoint?) {
        guard !frozen else { return }
        self.point = point
    }

    /// The pointer entered or left an item that has a tooltip. The innermost
    /// one speaks. The first waits `tipDelay`; once one shows, the next
    /// follows at once, as the system's do.
    func tipHover(_ id: String, _ inside: Bool) {
        guard !frozen else { return }
        tipStack.removeAll { $0 == id }
        if inside { tipStack.append(id) }
        let next = tipStack.last
        guard next != tip else { return }
        tipping?.cancel()
        if tip != nil || next == nil {
            tipping = Task { @MainActor [weak self] in
                // A short grace, so crossing a gap does not close and reopen it.
                try? await Task.sleep(for: .milliseconds(next == nil ? 90 : 0))
                guard !Task.isCancelled, let self else { return }
                self.show(tip: self.tipStack.last)
            }
            return
        }
        tipping = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.tipDelay)
            guard !Task.isCancelled, let self else { return }
            self.show(tip: self.tipStack.last)
        }
    }

    /// A click answers the question a tooltip would.
    func dismissTip() {
        guard !frozen else { return }
        tipping?.cancel()
        tip = nil
    }

    private func show(tip next: String?) {
        if let next, next != tip, let point { tipPoint = point }
        tip = next
    }

    /// The panel reopened: whatever was under the pointer when it closed is gone.
    func reset() {
        guard !frozen else { return }
        leaving?.cancel()
        tipping?.cancel()
        tipStack = []
        hovered = nil
        hoveredGroup = nil
        point = nil
        tip = nil
    }
}

extension EnvironmentValues {
    @Entry var hoverField: HoverField?
    /// The lens rim's colour while this item is hovered: the lamp's, while it is on.
    @Entry var hoverTint: Color?
    /// True inside the item under the pointer, for its icon's lift.
    @Entry var focusHovered = false
}

private struct HoverTarget {
    let anchor: Anchor<CGRect>
    /// The lens's corner radius; nil draws no lens for this item.
    let lens: CGFloat?
    let tint: Color?
}

private struct HoverTargetsKey: PreferenceKey {
    static var defaultValue: [String: HoverTarget] { [:] }

    static func reduce(value: inout [String: HoverTarget], nextValue: () -> [String: HoverTarget]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct HoverTipsKey: PreferenceKey {
    static var defaultValue: [String: String] { [:] }

    static func reduce(value: inout [String: String], nextValue: () -> [String: String]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Draws the lens and the tooltips for every item inside, and keeps them
    /// from the surface around this one.
    func hoverSurface(_ field: HoverField) -> some View {
        environment(\.hoverField, field)
            .backgroundPreferenceValue(HoverTargetsKey.self) { targets in
                GeometryReader { proxy in
                    HoverLens(field: field, targets: targets, proxy: proxy)
                }
            }
            .overlayPreferenceValue(HoverTipsKey.self) { tips in
                GeometryReader { proxy in
                    GlassTipLayer(field: field, tips: tips, size: proxy.size)
                }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(point): field.track(point)
                case .ended: field.track(nil)
                }
            }
            .transformPreference(HoverTargetsKey.self) { $0 = [:] }
            .transformPreference(HoverTipsKey.self) { $0 = [:] }
    }

    /// Tracks the pointer over this item. `lens: nil` lifts the item without
    /// moving the lens to it.
    func hoverItem(_ id: String, group: String, lens: CGFloat?) -> some View {
        modifier(HoverItem(id: id, group: group, lens: lens))
    }

    /// Softens this view while another item of its group is hovered. Items
    /// named `<id>.<part>` count as this one.
    func hoverDims(_ id: String, group: String) -> some View {
        modifier(HoverDims(id: id, group: group))
    }

    /// The icon of the hovered item steps forward a little.
    func hoverLift() -> some View {
        modifier(HoverLift())
    }

    /// A glass tooltip, after a moment's hover. Nil or empty shows none. The
    /// text doubles as the accessibility hint.
    func glassTip(_ id: String, _ text: String?) -> some View {
        modifier(GlassTip(id: id, text: text?.isEmpty == false ? text : nil))
    }
}

private struct HoverItem: ViewModifier {
    let id: String
    let group: String
    let lens: CGFloat?
    @Environment(\.hoverField) private var field
    @Environment(\.hoverTint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .environment(\.focusHovered, field?.hovered == id)
            .anchorPreference(key: HoverTargetsKey.self, value: .bounds) {
                [id: HoverTarget(anchor: $0, lens: lens, tint: tint)]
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
        let hovered = field?.hovered
        let dimmed = field?.hoveredGroup == group && hovered != id && hovered?.hasPrefix(id + ".") != true
        content
            .opacity(dimmed ? 0.68 : 1)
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

private struct GlassTip: ViewModifier {
    let id: String
    let text: String?
    @Environment(\.hoverField) private var field

    func body(content: Content) -> some View {
        if let text {
            content
                .transformPreference(HoverTipsKey.self) { $0[id] = text }
                .onHover { field?.tipHover(id, $0) }
                .accessibilityHint(text)
        } else {
            content
        }
    }
}

/// A full-width panel row: the whole row is the target. Under the pointer it
/// lifts a hair inside the lens; it sinks a little under a press.
struct PanelRowButtonStyle: ButtonStyle {
    let id: String
    let group: String
    var lens: CGFloat = 9
    /// Off when the row's section dims as a whole, chip and palette included.
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        PressBody(id: id, group: group, lens: lens, dims: dims, hoverScale: 1.008, pressScale: 0.985,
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
        PressBody(id: id, group: group, lens: 6, dims: true, hoverScale: 1.03, pressScale: 0.97,
                  isPressed: configuration.isPressed, label: configuration.label)
    }
}

private struct PressBody<Label: View>: View {
    let id: String
    let group: String
    let lens: CGFloat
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
            .hoverItem(id, group: group, lens: lens)
            .modifier(OptionalDims(id: id, group: group, on: dims))
            .onChange(of: isPressed) { _, down in if down { field?.dismissTip() } }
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

/// The lens: a clear shape the size of the hovered item. Its body is a faint
/// sheen at the top fading to nothing; what shows is the rim, a catchlight
/// along the top edge and a reflection along the bottom, with a glint where
/// the pointer is. It springs between items, fades in from a hair smaller,
/// and fades out. With Reduce Motion it only appears and disappears, and the
/// glint stays centred.
private struct HoverLens: View {
    let field: HoverField
    let targets: [String: HoverTarget]
    let proxy: GeometryProxy

    @State private var frame: CGRect = .zero
    @State private var radius: CGFloat = 9
    @State private var tint: Color?
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private struct Placement: Equatable {
        let rect: CGRect
        let radius: CGFloat
    }

    private var target: HoverTarget? { field.hovered.flatMap { targets[$0] } }

    private var placement: Placement? {
        guard let target, let lens = target.lens else { return nil }
        return Placement(rect: proxy[target.anchor], radius: lens)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let top = tint ?? Color.lensRimTop
        let width = scheme == .dark ? 0.75 : 1.0
        ZStack {
            shape.fill(LinearGradient(colors: [.lensSheen, .lensSheen.opacity(0)], startPoint: .top, endPoint: .center))
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: top.opacity(tint == nil ? 1 : 0.85), location: 0),
                .init(color: .lensRimSide, location: 0.3),
                .init(color: .lensRimSide, location: 0.7),
                .init(color: .lensRimBottom, location: 1),
            ], startPoint: .top, endPoint: .bottom), lineWidth: width)
            shape.strokeBorder(RadialGradient(colors: [tint ?? .lensGlint, (tint ?? .lensGlint).opacity(0)],
                                              center: glint, startRadius: 0, endRadius: 64), lineWidth: width)
        }
        .frame(width: frame.width, height: frame.height)
        .scaleEffect(visible || reduceMotion ? 1 : 0.985)
        .opacity(visible ? 1 : 0)
        .position(x: frame.midX, y: frame.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: placement, initial: true) { _, new in show(new, tint: target?.tint) }
        .onChange(of: target?.tint) { _, new in
            withAnimation(reduceMotion || field.frozen ? nil : .easeOut(duration: 0.16)) { tint = new }
        }
    }

    /// The glint sits on the top edge, above the pointer.
    private var glint: UnitPoint {
        guard !reduceMotion, let point = field.point, frame.width > 0 else { return UnitPoint(x: 0.5, y: 0) }
        return UnitPoint(x: min(max((point.x - frame.minX) / frame.width, 0), 1), y: 0)
    }

    private func show(_ new: Placement?, tint newTint: Color?) {
        let instant = reduceMotion || field.frozen
        guard let new else {
            withAnimation(instant ? nil : .easeOut(duration: 0.18)) { visible = false }
            return
        }
        if visible && !instant {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                frame = new.rect
                radius = new.radius
                tint = newTint
            }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            frame = new.rect
            radius = new.radius
            tint = newTint
        }
        withAnimation(instant ? nil : .easeOut(duration: 0.16)) { visible = true }
    }
}

/// The tooltip layer: one glass capsule under the pointer, or above it near
/// the bottom, and always inside the surface's edges.
private struct GlassTipLayer: View {
    let field: HoverField
    let tips: [String: String]
    let size: CGSize

    @State private var tipSize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = field.tip.flatMap { tips[$0] }
        // One bubble. Opening and closing animate; moving from one item's tip
        // to the next swaps in place, as the system's do, so no copies linger.
        ZStack(alignment: .topLeading) {
            if let text {
                GlassTipBubble(text: text, maxWidth: max(size.width - 24, 80))
                    .onGeometryChange(for: CGSize.self, of: \.size) { tipSize = $0 }
                    .position(position)
                    .transition(reduceMotion ? .opacity
                                : .opacity.combined(with: .offset(y: -3)).combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.86), value: text != nil)
        .allowsHitTesting(false)
    }

    private var position: CGPoint {
        let point = field.tipPoint
        let half = tipSize.width / 2
        let x = min(max(point.x, half + 6), size.width - half - 6)
        let below = point.y + 20 + tipSize.height / 2
        let y = below + tipSize.height / 2 + 6 <= size.height ? below : point.y - 12 - tipSize.height / 2
        return CGPoint(x: x, y: max(y, tipSize.height / 2 + 6))
    }
}

private struct GlassTipBubble: View {
    let text: String
    let maxWidth: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(maxWidth: maxWidth)
            .fixedSize()
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color.tipBody)
                    shape.fill(LinearGradient(colors: [.lensSheen, .clear], startPoint: .top, endPoint: .center))
                    shape.strokeBorder(LinearGradient(colors: [.lensRimTop, .lensRimSide, .lensRimBottom],
                                                      startPoint: .top, endPoint: .bottom),
                                       lineWidth: scheme == .dark ? 0.75 : 1)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 8, y: 3)
            }
    }
}
