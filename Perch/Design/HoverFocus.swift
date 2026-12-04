import SwiftUI

/// Hover as clear glass. At rest everything is at full strength. Under the
/// pointer the item keeps it and lifts a hair while its neighbours recede,
/// and one clear lens, all rim and almost no body, glides to it with a glint
/// where the pointer is.
///
/// One pointer tracker per surface decides what is hovered, by hit-testing
/// the items' published frames on every pointer event, so the lens changes
/// rows on the frame the pointer crosses. A pointer in the hairline gap
/// between two rows stays with the nearer one; only leaving the surface waits,
/// briefly. Nothing runs while the pointer is elsewhere.
@Observable
final class HoverField {
    private(set) var hovered: String?
    private(set) var hoveredGroup: String?
    /// The pointer in the surface's space, while it is over the surface.
    private(set) var point: CGPoint?
    @ObservationIgnored let frozen: Bool
    /// The pointer is moving fast: the lens takes a shorter spring.
    @ObservationIgnored private(set) var flicking = false
    @ObservationIgnored private var regions: [String: HoverRegion] = [:]
    @ObservationIgnored private var lastMove: (point: CGPoint, time: TimeInterval)?
    @ObservationIgnored private var leaving: Task<Void, Never>?

    /// How far past its edge a row still holds the pointer: the gap between
    /// rows is a hairline and its padding.
    static let gapReach: CGFloat = 3
    static let flickSpeed: CGFloat = 1200

    init() { frozen = false }

    #if DEBUG
    /// For the preview harness: a fixed hover, deaf to the real pointer.
    init(frozen hovered: String?, group: String?, point: CGPoint? = nil) {
        self.hovered = hovered
        hoveredGroup = hovered == nil ? nil : group
        self.point = point
        frozen = true
    }
    #endif

    /// The pointer moved over the surface, or left it (nil).
    func track(_ point: CGPoint?) {
        guard !frozen else { return }
        guard let point else {
            lastMove = nil
            leaving?.cancel()
            leaving = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self else { return }
                self.point = nil
                self.set(nil)
            }
            return
        }
        leaving?.cancel()
        leaving = nil
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastMove, now > last.time {
            let speed = hypot(point.x - last.point.x, point.y - last.point.y) / CGFloat(now - last.time)
            flicking = speed > Self.flickSpeed
        }
        lastMove = (point, now)
        self.point = point
        set(Self.hit(point, in: regions, holding: hovered))
    }

    /// The items' frames changed: the row under a still pointer may have too.
    func layout(_ regions: [String: HoverRegion]) {
        self.regions = regions
        #if DEBUG
        if !frozen { Self.probeRegions = regions }
        #endif
        guard !frozen, let point else { return }
        set(Self.hit(point, in: regions, holding: hovered))
    }

    /// The panel reopened: whatever was under the pointer when it closed is gone.
    func reset() {
        guard !frozen else { return }
        leaving?.cancel()
        lastMove = nil
        point = nil
        set(nil)
    }

    private func set(_ id: String?) {
        guard id != hovered else { return }
        hovered = id
        hoveredGroup = id.flatMap { regions[$0]?.group }
    }

    /// The item under the point: the smallest frame holding it; else, in a
    /// gap, the item already hovered if it reaches, else the nearest that does.
    static func hit(_ point: CGPoint, in regions: [String: HoverRegion], holding current: String?) -> String? {
        let enabled = regions.filter(\.value.enabled)
        if let inside = enabled.filter({ $0.value.rect.contains(point) })
            .min(by: { $0.value.rect.width * $0.value.rect.height < $1.value.rect.width * $1.value.rect.height }) {
            return inside.key
        }
        guard regions.values.allSatisfy({ !$0.rect.contains(point) }) else { return nil }
        let reach = enabled.filter { $0.value.rect.insetBy(dx: 0, dy: -gapReach).contains(point) }
        if let current, reach[current] != nil { return current }
        return reach.min { gap(point, $0.value.rect) < gap(point, $1.value.rect) }?.key
    }

    private static func gap(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        max(rect.minY - point.y, point.y - rect.maxY, 0)
    }

    #if DEBUG
    /// The live surfaces item frames, for the switch probes clicks.
    @ObservationIgnored nonisolated(unsafe) static var probeRegions: [String: HoverRegion] = [:]

    static func selfCheck() {
        let regions = [
            "a": HoverRegion(rect: CGRect(x: 0, y: 0, width: 100, height: 40), group: "g", enabled: true),
            "b": HoverRegion(rect: CGRect(x: 0, y: 45, width: 100, height: 40), group: "g", enabled: true),
            "off": HoverRegion(rect: CGRect(x: 0, y: 90, width: 100, height: 40), group: "g", enabled: false),
            "chip": HoverRegion(rect: CGRect(x: 10, y: 50, width: 20, height: 20), group: "p", enabled: true),
        ]
        assert(hit(CGPoint(x: 50, y: 20), in: regions, holding: nil) == "a", "inside a row")
        assert(hit(CGPoint(x: 15, y: 55), in: regions, holding: "b") == "chip", "the smaller frame wins")
        assert(hit(CGPoint(x: 50, y: 42), in: regions, holding: "a") == "a", "a gap keeps the hovered row")
        assert(hit(CGPoint(x: 50, y: 42), in: regions, holding: "b") == "b", "from either side")
        assert(hit(CGPoint(x: 50, y: 43.5), in: regions, holding: nil) == "b", "else the nearer row")
        assert(hit(CGPoint(x: 50, y: 100), in: regions, holding: "b") == nil, "a disabled row holds nothing")
        assert(hit(CGPoint(x: 50, y: 200), in: regions, holding: "b") == nil, "past every row, nothing")
    }
    #endif
}

/// An item's frame in its surface, and what hovering it means.
struct HoverRegion: Equatable {
    let rect: CGRect
    let group: String
    let enabled: Bool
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
    let group: String
    let enabled: Bool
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

extension View {
    /// Tracks the pointer and draws the lens for every item inside, and keeps
    /// them from the surface around this one.
    func hoverSurface(_ field: HoverField) -> some View {
        environment(\.hoverField, field)
            .backgroundPreferenceValue(HoverTargetsKey.self) { targets in
                GeometryReader { proxy in
                    HoverLens(field: field, targets: targets, proxy: proxy)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case let .active(point): field.track(point)
                case .ended: field.track(nil)
                }
            }
            .transformPreference(HoverTargetsKey.self) { $0 = [:] }
    }

    /// Publishes this item's frame to its surface. `lens: nil` lifts the item
    /// without moving the lens to it.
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
                [id: HoverTarget(anchor: $0, group: group, enabled: isEnabled, lens: lens, tint: tint)]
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
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: dimmed)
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
            .animation(.spring(response: 0.16, dampingFraction: 0.85), value: lifted)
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
    /// 6 pt above and below, for the 34 pt subscription rows.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        PressBody(id: id, group: group, lens: lens, dims: dims, hoverScale: 1.008, pressScale: 0.985,
                  isPressed: configuration.isPressed,
                  label: configuration.label
                    .padding(.horizontal, 10)
                    .padding(.top, compact ? 6 : 10)
                    .padding(.bottom, compact ? 6 : 11))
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
            .animation(.spring(response: 0.16, dampingFraction: 0.9), value: scale)
            .contentShape(Rectangle())
            .hoverItem(id, group: group, lens: lens)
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

/// The lens: a clear shape the size of the hovered item. Its body is a faint
/// sheen at the top fading to nothing; what shows is the rim, a catchlight
/// along the top edge and a reflection along the bottom, with a glint that
/// sits over the pointer on every frame. It moves between items on a short,
/// critically damped spring, shorter still on a flick, fades in from a hair
/// smaller, and fades out. With Reduce Motion it only appears and
/// disappears, and the glint stays centred.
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

    private var regions: [String: HoverRegion] {
        targets.mapValues { HoverRegion(rect: proxy[$0.anchor], group: $0.group, enabled: $0.enabled) }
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
        .onChange(of: regions, initial: true) { _, new in field.layout(new) }
        .onChange(of: placement, initial: true) { _, new in show(new, tint: target?.tint) }
        .onChange(of: target?.tint) { _, new in
            withAnimation(reduceMotion || field.frozen ? nil : .easeOut(duration: 0.12)) { tint = new }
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
            withAnimation(instant ? nil : .easeOut(duration: 0.12)) { visible = false }
            return
        }
        if visible && !instant {
            withAnimation(.spring(response: field.flicking ? 0.08 : 0.11, dampingFraction: 0.92)) {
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
        withAnimation(instant ? nil : .easeOut(duration: 0.10)) { visible = true }
    }
}
