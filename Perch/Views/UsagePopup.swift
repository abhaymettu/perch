import SwiftUI

/// The whole panel: every subscription in rank order, the No Sleep switch, the
/// lamp switch when this Mac has the lamp bridge, the Send to switch when
/// message targets are set up, then a footer with freshness and the app's few
/// settings. Nothing else is scanned or shown.
struct UsagePopup: View {
    static let panelWidth: CGFloat = 470
    static let minHeight: CGFloat = 96

    let monitor: LimitsMonitor
    let noSleep: NoSleep
    let lamp: Lamp
    let targets: MessageTargets
    /// The preview harness opens the lamp's colours; the app starts them closed.
    var lampPaletteOpen = false
    /// One hover for the whole panel; the harness passes a frozen one.
    @State var hover = HoverField()
    var lampPaletteHover: HoverField?

    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var height: CGFloat = minHeight

    var body: some View {
        // The file changes every 300 s, but a window can roll over between
        // polls, and ages have to keep counting.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(spacing: 0) {
                Group {
                    if monitor.accounts.isEmpty {
                        placeholder
                    } else {
                        AccountCards(monitor: monitor, now: context.date)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)

                if noSleep.isOn != nil {
                    PerchHairline()
                    NoSleepRow(noSleep: noSleep)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }

                // Only on a Mac with the lamp bridge set up: no token, no row.
                if lamp.isAvailable {
                    PerchHairline()
                    LampRow(lamp: lamp, paletteOpen: lampPaletteOpen, paletteHover: lampPaletteHover ?? HoverField())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }

                // Only for someone who set targets up: no file, no row.
                if !targets.targets.isEmpty || targets.problem.map({ !$0.hasPrefix("No targets") }) == true {
                    PerchHairline()
                    SendToRow(targets: targets)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }

                PerchHairline()
                footer(now: context.date)
            }
            .hoverSurface(hover)
        }
        .frame(width: Self.panelWidth)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: UsagePopupHeightKey.self, value: proxy.size.height)
            }
        }
        .foregroundStyle(Color.ink)
        .tint(Color.ink)
        .background { PerchPanelShell() }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(Color.panelStroke, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onPreferenceChange(UsagePopupHeightKey.self) { value in
            guard value > 0 else { return }
            let rounded = value.rounded(.up)
            guard rounded != height else { return }
            height = rounded
            NotificationCenter.default.post(
                name: .perchPanelLayoutChanged, object: nil, userInfo: ["height": rounded]
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .perchPanelWillOpen)) { _ in
            launchAtLogin = LoginItem.isEnabled
            hover.reset()
            noSleep.refresh()
            targets.reload()
        }
        .onChange(of: launchAtLogin) { _, enabled in
            do { try LoginItem.setEnabled(enabled) } catch { launchAtLogin = LoginItem.isEnabled }
        }
    }

    static let radius: CGFloat = 12

    #if DEBUG
    /// The tallest panel a laptop's menu bar can hang without scrolling.
    static let heightCap: CGFloat = 860

    /// Every golden fixture, up to nine subscriptions, with every switch row
    /// showing, fits under the cap: every pool reads without a click or a scroll.
    @MainActor static func layoutCheck() {
        for name in ["N1", "N2", "N3", "N4", "N6", "N7", "N9", "ag-dry", "stale"] {
            let feed = LimitsMonitor.fixture(name)
            // Every subscription carries enough lanes to wrap its footline to the two lines it may take.
            let lanes = (1...8).map { "lane-name-\($0)-long" }
            let accounts = feed.accounts.map { var a = $0; a.laneNames = lanes; return a }
            let monitor = LimitsMonitor(frozen: accounts, account: feed.account)
            let popup = UsagePopup(monitor: monitor, noSleep: NoSleep(frozen: false), lamp: Lamp(frozen: .off),
                                   targets: MessageTargets(frozen: [MessageTarget(name: "A", command: ["/usr/bin/true"]),
                                                                    MessageTarget(name: "B", command: ["/usr/bin/true"])],
                                                           selected: "A", lastResult: nil))
            let host = NSHostingView(rootView: popup.fixedSize(horizontal: false, vertical: true))
            let size = host.fittingSize
            assert(size.height <= heightCap, "\(name): panel \(Int(size.height)) pt tall, over \(Int(heightCap))")
            assert(abs(size.width - panelWidth) < 1, "\(name): panel \(Int(size.width)) pt wide")
        }
    }
    #endif

    /// Never a 0%: until the poller has written there is no number to show.
    private var placeholder: some View {
        Text("Reading usage…")
            .font(.system(size: 12))
            .foregroundStyle(Color.inkMuted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 16)
    }

    private func footer(now: Date) -> some View {
        HStack(spacing: 8) {
            Text(freshness(now: now))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color.inkFaint)
                .lineLimit(1)

            Spacer(minLength: 0)

            SettingsMenu(launchAtLogin: $launchAtLogin)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 34)
    }

    /// When the newest reading landed, and where from. Per-subscription
    /// staleness is said on the row itself; this line is the panel's heartbeat.
    private func freshness(now: Date) -> String {
        let newest = monitor.accounts.filter { !$0.isSignedOut }.compactMap(\.observedAt).max()
        guard let newest else { return monitor.accounts.isEmpty ? "" : "No readings yet" }
        let minutes = max(0, Int(now.timeIntervalSince(newest)) / 60)
        let age = switch minutes {
        case ..<1:    "Updated just now"
        case ..<60:   "Updated \(minutes)m ago"
        case ..<1440: "Updated \(minutes / 60)h ago"
        default:      "Updated \(minutes / 1440)d ago"
        }
        return monitor.source == "mac-fallback" ? age + " · from this Mac" : age
    }
}

/// The footer's settings: the icon brightens and grows a touch under the
/// pointer. It takes no lens; the lens marks rows.
private struct SettingsMenu: View {
    @Binding var launchAtLogin: Bool
    @Environment(\.hoverField) private var field
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = field?.hovered == "settings"
        Menu {
            Toggle("Start at Login", isOn: $launchAtLogin)
            Button("Open Usage Page") {
                if let url = URL(string: "https://claude.ai/settings/usage") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("Quit Perch") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13))
                .foregroundStyle(hovered ? Color.ink : Color.inkMuted)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.9), value: hovered)
        .frame(width: 26, height: 24)
        .contentShape(Rectangle())
        .hoverItem("settings", group: "footer", lens: nil)
        .accessibilityLabel("Settings and Quit")
    }
}

private struct UsagePopupHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
