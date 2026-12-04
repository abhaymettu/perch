#if DEBUG
import SwiftUI

/// A frozen row of states. `PERCH_UI_PREVIEW=1` renders one window with each
/// scenario as a column: the menu bar item on a dark and a light bar, then the
/// popup, so a design round is one screenshot. No poll, no network.
struct PreviewScenario {
    let name: String
    var accounts: [AccountUsage] = []
    var account: String?
    var menuBarAccount: String?
    var source = "remote"
    var noSleep = false
    var sendTo: [String] = []
    var sentTo: SendResult?
    /// Nil: a Mac without the lamp bridge, so no lamp row.
    var lamp: LampReading?
    var lampPaletteOpen = false
    /// A panel item under a still pointer, the group it softens, and where
    /// the pointer rests in the panel.
    var hover: String?
    var hoverGroup = "utility"
    var hoverPoint: CGPoint?
    var paletteHover: LampPreset?

    var targets: MessageTargets {
        let names = ProcessInfo.processInfo.environment["PERCH_TARGET_NAMES"]?.split(separator: ",").map(String.init) ?? sendTo
        return MessageTargets(frozen: names.map { MessageTarget(name: $0, command: ["/usr/bin/true"]) },
                              selected: names.last, lastResult: sentTo)
    }

    /// The README hero's two targets, generic: what anyone might send to.
    static var heroTargets: MessageTargets {
        PreviewScenario(name: "hero", sendTo: ["Phone", "Agent"]).targets
    }
}

extension PreviewScenario {

    /// N = 1, 3, 4 (and one row expanded), a spent pool, 7, and the poller's
    /// fallback: the feed's golden fixtures as the poller maps them, made current.
    static let all: [PreviewScenario] = [fixture("N1", lamp: .on(LampSetting(preset: .sky, brightness: 70)), lampPaletteOpen: true),
                                         fixture("N3", lamp: .off), fixture("N4", sendTo: ["Phone", "Agent"], lamp: .on(.first)),
                                         n4OnPool, spentPool, fixture("N7", noSleep: true, lamp: .noSignal), offline]

    static func fixture(_ name: String, noSleep: Bool = false, sendTo: [String] = [], lamp: LampReading? = nil,
                        lampPaletteOpen: Bool = false) -> PreviewScenario {
        let feed = LimitsMonitor.fixture(name)
        return PreviewScenario(name: "N = \(feed.accounts.count)", accounts: feed.accounts, account: feed.account,
                               noSleep: noSleep, sendTo: sendTo, lamp: lamp, lampPaletteOpen: lampPaletteOpen)
    }

    /// `PERCH_UI_PREVIEW=hover`: the lens on a switch row, on the lamp row
    /// rimmed in an on lamp's colour, on a colour, and on a subscription.
    static let hovers: [PreviewScenario] = {
        let one = LimitsMonitor.fixture("N1").accounts, three = LimitsMonitor.fixture("N3")
        return [
            PreviewScenario(name: "hover no sleep", accounts: one, lamp: .off, hover: "noSleep",
                            hoverPoint: CGPoint(x: 210, y: 150)),
            PreviewScenario(name: "hover lamp, amber on", accounts: one,
                            lamp: .on(LampSetting(preset: .amber, brightness: 80)), hover: "lamp", hoverPoint: CGPoint(x: 90, y: 200)),
            PreviewScenario(name: "hover colour", accounts: one, lamp: .on(LampSetting(preset: .sky, brightness: 70)),
                            lampPaletteOpen: true, paletteHover: .coral),
            PreviewScenario(name: "hover account", accounts: three.accounts, account: three.account, lamp: .off,
                            hover: "account.\(three.accounts[0].id)", hoverGroup: "accounts", hoverPoint: CGPoint(x: 240, y: 140)),
        ]
    }()

    /// A two-pool subscription opened in place, with the menu bar on it.
    static var n4OnPool: PreviewScenario {
        var scenario = fixture("N4")
        let open = scenario.accounts.first { $0.pools.count > 1 }?.id
        scenario = PreviewScenario(name: "N = 4, menu bar on a pool", accounts: scenario.accounts, account: scenario.account,
                                   menuBarAccount: open)
        return scenario
    }

    /// One pool spent, so the spare pool heads its row; that row read an hour ago and still current. Opened, with the menu bar on it.
    static var spentPool: PreviewScenario {
        let feed = LimitsMonitor.fixture("ag-dry")
        let open = feed.accounts.first { $0.pools.count > 1 }?.id
        return PreviewScenario(name: "N = 4, pool spent", accounts: feed.accounts, account: feed.account,
                               menuBarAccount: open)
    }

    /// `PERCH_UI_PREVIEW=live PERCH_STATE_FILE=<state.json>`: a feed file as written, for a still of real numbers.
    static var live: PreviewScenario {
        let path = ProcessInfo.processInfo.environment["PERCH_STATE_FILE"] ?? ""
        let feed = FileManager.default.contents(atPath: path).map { LimitsMonitor.parseAccounts($0) } ?? LimitsMonitor.Feed()
        return PreviewScenario(name: "live", accounts: feed.accounts, account: feed.account,
                               menuBarAccount: ProcessInfo.processInfo.environment["PERCH_MENU_BAR"],
                               sendTo: ["Instinct", "Driver"])
    }

    /// The main reading went stale: the poller fell back to this Mac.
    static var offline: PreviewScenario {
        let feed = LimitsMonitor.fixture("stale")
        return PreviewScenario(name: "fallback", accounts: feed.accounts, account: feed.account, source: "mac-fallback",
                               lamp: .bridgeOffline)
    }

    /// The README hero: today's four subscriptions; `hot` puts the menu bar on the fullest one.
    static func hero(hot: Bool) -> PreviewScenario {
        let feed = LimitsMonitor.fixture("N4")
        let fullest = feed.accounts.max { ($0.week?.percent ?? -1) < ($1.week?.percent ?? -1) }?.id
        return PreviewScenario(name: "hero", accounts: feed.accounts, account: feed.account,
                               menuBarAccount: hot ? fullest : nil, sendTo: ["Phone", "Agent"])
    }

    var monitor: LimitsMonitor {
        LimitsMonitor(frozen: accounts, account: account, menuBarAccount: menuBarAccount, source: source)
    }
}

// MARK: - Window

enum PreviewHarness {

    static var isEnabled: Bool { !(ProcessInfo.processInfo.environment["PERCH_UI_PREVIEW"] ?? "").isEmpty }

    private static var window: NSWindow?

    /// `PERCH_APPEARANCE=light` renders the light panel; dark otherwise.
    private static var isLight: Bool { ProcessInfo.processInfo.environment["PERCH_APPEARANCE"] == "light" }

    /// The status item as the real one draws it: the owl image, then the title in
    /// the button's 11pt medium monospaced-digit font, on a bar-coloured strip.
    private struct BarItem: View {
        let monitor: LimitsMonitor
        let noSleep: Bool
        let dark: Bool

        var body: some View {
            HStack(spacing: 3) {
                Image(nsImage: MenuBarIcon.render(pose: OwlStance(awake: monitor.owlAwake, alert: monitor.owlAlert).pose,
                                                  isDarkMenuBar: dark))
                Text(monitor.menuBarTitle)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                if noSleep {
                    NoSleepCup()
                }
            }
            .foregroundStyle(dark ? Color.white : Color.black)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(dark ? Color(hex: 0x1B1B1F) : Color(hex: 0xE9E9EC))
        }
    }

    /// The bar's No Sleep cup as `MenuBarController.titleWithCup` draws it.
    private struct NoSleepCup: View {
        var body: some View {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 10, weight: .semibold))
                .padding(.leading, 1)
        }
    }

    /// Lays the scenarios out in one row, and with `PERCH_UI_SHOT` set writes
    /// that window to a PNG and quits.
    @MainActor static func present() {
        if ProcessInfo.processInfo.environment["PERCH_UI_PREVIEW"] == "hero" { return presentHero() }
        let gap: CGFloat = 26
        let set = ProcessInfo.processInfo.environment["PERCH_UI_PREVIEW"]
        let scenarios = set == "hover" ? PreviewScenario.hovers : set == "live" ? [PreviewScenario.live] : PreviewScenario.all
        let width = (UsagePopup.panelWidth + gap) * CGFloat(scenarios.count) + gap
        let height: CGFloat = set == "live" ? 640 : 1000

        let content = HStack(alignment: .top, spacing: gap) {
                ForEach(scenarios, id: \.name) { scenario in
                    let monitor = scenario.monitor
                    VStack(spacing: 7) {
                        BarItem(monitor: monitor, noSleep: scenario.noSleep, dark: true)
                        BarItem(monitor: monitor, noSleep: scenario.noSleep, dark: false)
                        UsagePopup(monitor: monitor, noSleep: NoSleep(frozen: scenario.noSleep), lamp: Lamp(frozen: scenario.lamp),
                                   targets: scenario.targets,
                                   lampPaletteOpen: scenario.lampPaletteOpen,
                                   hover: HoverField(frozen: scenario.hover, group: scenario.hoverGroup,
                                                     point: scenario.hoverPoint),
                                   lampPaletteHover: HoverField(frozen: scenario.paletteHover?.rawValue, group: "palette"))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(scenario.name.uppercased())
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .tracking(1.4)
                            .foregroundStyle(Color.inkFaint)
                    }
                    .frame(width: UsagePopup.panelWidth, alignment: .top)
                }
        }
        .padding(gap)
        .frame(width: width, height: height, alignment: .topLeading)
        // A flat desktop tone per appearance: the panel's material is
        // translucent and over pure black every surface reads darker than it ships.
        .background(Self.isLight ? Color(hex: 0xD9DBE0) : Color(hex: 0x3A3A42))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Perch UI preview"
        window.appearance = NSAppearance(named: Self.isLight ? .aqua : .darkAqua)
        window.contentView = NSHostingView(rootView: content)
        Self.window = window
        // A shot is drawn from the window's own backing store, so it never needs
        // to be on screen: no ordering in, no activation, nothing fronted.
        if ProcessInfo.processInfo.environment["PERCH_UI_SHOT"] == nil {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        if let path = ProcessInfo.processInfo.environment["PERCH_UI_SHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                write(window, to: path)
                NSApp.terminate(nil)
            }
        }
    }

    /// The README's picture: the popover hanging from a staged menu bar over a
    /// wallpaper, so no real account, email or number is in it.
    /// `PERCH_HERO=hot` stages a spent week on the menu bar account instead.
    @MainActor private static func presentHero() {
        let monitor = PreviewScenario.hero(hot: ProcessInfo.processInfo.environment["PERCH_HERO"] == "hot").monitor
        let dark = !isLight
        let size = CGSize(width: 520, height: 560)
        // The real popover opens at the status item's left edge.
        let panelLeading: CGFloat = 112

        let content = ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: dark
                    ? [Color(hex: 0x14213D), Color(hex: 0x2E1F47), Color(hex: 0x0B1220)]
                    : [Color(hex: 0xB9D3F0), Color(hex: 0xE6D6F2), Color(hex: 0xF7E6D4)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    HStack(spacing: 3) {
                        Image(nsImage: MenuBarIcon.render(pose: OwlStance(awake: true, alert: monitor.owlAlert).pose, isDarkMenuBar: dark))
                        Text(monitor.menuBarTitle)
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                        NoSleepCup()
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 22)
                    .background(Color.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Spacer()
                    Image(systemName: "wifi")
                    Image(systemName: "battery.75percent")
                    Text("Tue Nov 3  9:41")
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.ink)
                .padding(.leading, panelLeading)
                .padding(.trailing, 16)
                .frame(height: 30)
                .background(Color.primary.opacity(0.06))

                UsagePopup(monitor: monitor, noSleep: NoSleep(frozen: true), lamp: Lamp(frozen: nil),
                           targets: PreviewScenario.heroTargets)
                    .frame(width: UsagePopup.panelWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(dark ? 0.45 : 0.18), radius: 22, y: 12)
                    .padding(.leading, panelLeading)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: content)
        Self.window = window
        if let path = ProcessInfo.processInfo.environment["PERCH_UI_SHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                write(window, to: path)
                NSApp.terminate(nil)
            }
        } else {
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Renders the window's own backing store to a PNG, which needs no Screen
    /// Recording grant. Every failure shows up as a missing file.
    /// `PERCH_SHOT_SCALE=3` renders at 3x instead of the screen's scale.
    private static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView,
              var rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }

        if let scale = ProcessInfo.processInfo.environment["PERCH_SHOT_SCALE"].flatMap(Double.init),
           let scaled = NSBitmapImageRep(
               bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale),
               pixelsHigh: Int(view.bounds.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            scaled.size = view.bounds.size
            rep = scaled
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: path))
    }
}
#endif
