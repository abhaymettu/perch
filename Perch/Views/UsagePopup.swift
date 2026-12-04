import SwiftUI

/// The whole panel: every subscription in rank order, the No Sleep switch, the
/// Send to switch when message targets are set up, then a footer with
/// freshness and the app's few settings. Nothing else is scanned or shown.
struct UsagePopup: View {
    static let panelWidth: CGFloat = 316
    static let minHeight: CGFloat = 96

    let monitor: LimitsMonitor
    let noSleep: NoSleep
    let targets: MessageTargets
    /// The preview harness opens one compact row expanded.
    var expanded: String?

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
                        AccountCards(monitor: monitor, now: context.date, expanded: expanded)
                    }
                }
                .padding(6)

                if noSleep.isOn != nil {
                    PerchHairline()
                    NoSleepRow(noSleep: noSleep)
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
            noSleep.refresh()
            targets.reload()
        }
        .onChange(of: launchAtLogin) { _, enabled in
            do { try LoginItem.setEnabled(enabled) } catch { launchAtLogin = LoginItem.isEnabled }
        }
    }

    static let radius: CGFloat = 12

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
                    .foregroundStyle(Color.inkMuted)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Settings and Quit")
            .accessibilityLabel("Settings")
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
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

private struct UsagePopupHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
