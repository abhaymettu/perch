import SwiftUI

// Compile as its own executable. The fixture never registers a menu item,
// opens an active window or instantiates any live service.
@main
struct AccountSwitch {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        guard Bundle.main.bundleIdentifier == nil, !NSApp.isActive else { exit(2) }
        defer { UserDefaults.standard.removePersistentDomain(forName: testDomain) }
        let ids = ["acct1", "antigravity", "antigravity2", "codex"]
        let marks = ["CL", "AG", "A2", "CX"]
        let now = Date()
        func rows(_ pct: Int) -> [AccountUsage] {
            ids.map { id in
                let limit = UsageLimit(kind: "weekly_all", percent: pct,
                                       resetsAt: now.addingTimeInterval(3600), modelName: nil)
                return AccountUsage(id: id, label: id, email: nil, plan: nil, status: "live",
                                    reason: nil, windows: [limit], observedAt: now)
            }
        }
        let monitor = LimitsMonitor(frozen: rows(0), menuBarAccount: ids[3])
        let button = NSStatusBarButton(frame: NSRect(x: 0, y: 0, width: 110, height: 24))
        button.imagePosition = .imageLeading
        let owl = OwlDirector(button: button)
        let host = NSHostingController(rootView: AccountCards(monitor: monitor, now: now)
            .frame(width: 316, height: 600, alignment: .top))
        host.sizingOptions = []
        let frame = NSRect(x: -20000, y: -20000, width: 316, height: 600)
        let panel = ClickThroughPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        guard !panel.canBecomeKey else { exit(2) }
        panel.contentViewController = host
        panel.setFrame(frame, display: false)
        host.view.layoutSubtreeIfNeeded()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.orderBack(nil)
        defer { panel.orderOut(nil) }

        func targets(_ view: NSView) -> [AccountPointer.Target] {
            if let target = view as? AccountPointer.Target { return [target] }
            return view.subviews.flatMap(targets)
        }
        func draw() {
            owl.setAccountMark(monitor.menuBarMark)
            button.title = monitor.menuBarTitle
        }
        let token = NotificationCenter.default.addObserver(
            forName: .perchMenuBarAccountChanged, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { draw() } }
        defer { NotificationCenter.default.removeObserver(token) }
        draw()
        var icons = [Int: Data]()
        func check(_ index: Int, _ pct: Int) {
            guard panel.isVisible, !panel.isKeyWindow, !NSApp.isActive,
                  testDefaults.string(forKey: "menuBarAccount") == ids[index],
                  button.title == "\(pct)%", button.image?.accessibilityDescription == marks[index],
                  let pixels = button.image?.tiffRepresentation,
                  !icons.contains(where: { $0.key != index && $0.value == pixels })
            else { print("FAIL wrong preference, icon, title or panel state at", index); exit(1) }
            icons[index] = pixels
        }

        for (step, index) in [1, 2, 0, 3, 2, 1, 0, 3].enumerated() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.20))
            guard let view = targets(host.view).first(where: { $0.row?.id == ids[index] }) else {
                print("FAIL missing target", index)
                exit(1)
            }
            let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            func send(_ kind: NSEvent.EventType) {
                let e = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: step + 1, clickCount: 1 + step % 2,
                    pressure: kind == .leftMouseDown ? 1 : 0)!
                guard !NSApp.isActive, !panel.isKeyWindow else { exit(2) }
                if kind == .leftMouseDown {
                    guard panel.contentView?.hitTest(point) === view, view.acceptsFirstMouse(for: e) else {
                        print("FAIL missed first hit", index)
                        exit(1)
                    }
                }
                panel.sendEvent(e)
            }
            let before = monitor.menuBarAccountID
            send(.leftMouseDown)
            if step == 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.55)) }
            guard monitor.menuBarAccountID == before else { print("FAIL early commit"); exit(1) }
            send(.leftMouseUp)
            check(index, step < 4 ? 0 : 7)
            if step == 3 {
                panel.orderOut(nil)
                monitor.accounts = rows(7)
                draw()
                panel.orderBack(nil)
                check(index, 7)
            }
        }
        print("PASS one release, four distinct status images, equal zero, refresh to 7%, reopen")
    }
}
