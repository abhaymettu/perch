import Foundation

/// The lamp switch's state. Read from the bridge every 2 s while the panel is
/// open and never while it is closed, so a closed Perch costs nothing.
///
/// On brings back the remembered setting: the last colour and brightness the
/// lamp was seen at or asked for, kept across launches, warm white at full
/// brightness before there is one. Power is only ever what the bridge reads.
@Observable
final class Lamp {
    /// What the bridge last read back. Nil until the first read.
    private(set) var reading: LampReading?
    /// The command on its way, shown on the switch while it runs.
    private(set) var pending: LampCommand?
    /// Why the last command did not take, until the next one starts.
    private(set) var problem: String?
    /// What On brings back, and what the colours and brightness show while
    /// the lamp is off.
    private(set) var remembered: LampSetting
    /// False on a Mac with no lamp bridge: the row is not shown.
    private(set) var isAvailable: Bool

    /// The latest command asked for while another ran. Only the latest is
    /// kept: a drag or a run of clicks costs the bridge one command after the
    /// one in flight, never a backlog.
    private var queued: LampCommand?
    private var bridge: LampBridge?
    private var watch: Task<Void, Never>?
    private let defaults: UserDefaults?

    init(defaults: UserDefaults = .standard) {
        let bridge = LampBridge.local()
        self.bridge = bridge
        self.defaults = defaults
        isAvailable = bridge != nil
        remembered = Self.load(from: defaults)
    }

    #if DEBUG
    /// For the preview harness: a fixed state, no reads, no commands, no
    /// defaults. A nil reading is a Mac without the bridge.
    init(frozen reading: LampReading?, remembered: LampSetting = .first) {
        defaults = nil
        self.reading = reading
        self.remembered = remembered
        isAvailable = reading != nil
    }
    #endif

    private var frozen: Bool { defaults == nil }

    /// What the switch shows: where it is going, else where it is.
    var displayedOn: Bool {
        if let pending { return pending != .off }
        return reading?.isOn ?? false
    }

    /// The setting the row, the swatch and the slider show: on its way, else
    /// on the lamp, else what On would bring back. Nil only for a colour the
    /// lamp shows that no preset names.
    var displayedSetting: LampSetting? {
        if let setting = pending?.setting { return setting }
        if case let .on(setting) = reading { return setting }
        return remembered
    }

    var canCommand: Bool { reading?.canCommand == true }

    // MARK: - Reading

    /// The panel opened. The bridge's config is looked for again, so setting
    /// one up needs no relaunch.
    @MainActor
    func startWatching() {
        guard !frozen else { return }
        bridge = LampBridge.local()
        isAvailable = bridge != nil
        watch?.cancel()
        guard isAvailable else { reading = nil; return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @MainActor
    func stopWatching() {
        watch?.cancel()
        watch = nil
    }

    /// Skipped while a command runs: its own readback is the one that counts.
    @MainActor
    private func refresh() async {
        guard let bridge, pending == nil else { return }
        let now = await bridge.reading()
        guard pending == nil else { return }
        if now != reading { reading = now }
        adoptReading()
    }

    /// A lamp seen on at a named setting, set here or anywhere else, is what
    /// On brings back next time.
    private func adoptReading() {
        guard case let .on(setting?) = reading, setting != remembered else { return }
        remember(setting)
    }

    // MARK: - Commands

    @MainActor
    func setOn(_ on: Bool) async {
        if !on { queued = nil }
        await send(on ? remembered.command : .off)
    }

    /// A colour, at the remembered brightness. It turns the lamp on too: the
    /// lamp does that by itself.
    @MainActor
    func pick(_ preset: LampPreset) async {
        guard canCommand else { return }
        var setting = remembered
        setting.preset = preset
        remember(setting)
        await send(setting.command)
    }

    /// The slider let go. Brightness means light, so it turns the lamp on too.
    @MainActor
    func setBrightness(_ percent: Int) async {
        guard canCommand else { return }
        var setting = remembered
        setting.brightness = percent
        remember(setting)
        await send(setting.command)
    }

    /// Only while the lamp is there to hear it: no signal, no command. While
    /// one runs, the newest waits in its place and goes next.
    @MainActor
    private func send(_ command: LampCommand) async {
        guard !frozen, let bridge, canCommand else { return }
        guard pending == nil else {
            queued = command
            return
        }
        var next: LampCommand? = command
        while let command = next {
            pending = command
            problem = nil
            let outcome = await bridge.send(command)
            reading = await bridge.reading()
            problem = outcome.problem
            next = queued
            queued = nil
        }
        pending = nil
        adoptReading()
    }

    // MARK: - Memory

    private static let presetKey = "lampPreset"
    private static let brightnessKey = "lampBrightness"

    private func remember(_ setting: LampSetting) {
        remembered = setting
        defaults?.set(setting.preset.rawValue, forKey: Self.presetKey)
        defaults?.set(setting.brightness, forKey: Self.brightnessKey)
    }

    private static func load(from defaults: UserDefaults) -> LampSetting {
        guard let preset = defaults.string(forKey: presetKey).flatMap(LampPreset.init(rawValue:)) else { return .first }
        let brightness = defaults.object(forKey: brightnessKey) as? Int ?? LampSetting.first.brightness
        return LampSetting(preset: preset, brightness: brightness)
    }

    #if DEBUG
    /// The bridge's answers as Perch reads them, every preset at several
    /// brightnesses as the lamp reads it back, and the remembered setting.
    @MainActor
    static func selfCheck() {
        func state(_ json: String) -> LampReading { LampReading.parse(Data(json.utf8)) }
        let warm = #"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":255,"cw":0,"mode":97}}"#
        assert(state(warm) == .on(.first), "full warm white")
        // The hover tick takes the lamp's colour except where it would vanish:
        // exactly the two whites, on the light panel.
        assert(LampPreset.allCases.filter { LampRow.luminance($0.swatch) > 0.55 } == [.warm, .cool], "pale presets")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":127,"cw":0}}"#)
               == .on(LampSetting(preset: .warm, brightness: 50)), "half warm white")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":0,"cw":255}}"#)
               == .on(LampSetting(preset: .cool, brightness: 100)), "cool white")
        // The 2026-10-12 20:11 readback of hsv 30 100 40.
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[102,51,0],"ww":0,"cw":0}}"#)
               == .on(LampSetting(preset: .amber, brightness: 40)), "hsv 30 100 40 reads as Amber 40%")
        // The 2026-12-02 22:17 readbacks of Sky 70%, Amber 40% and Warm 30%.
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[54,137,178],"ww":0,"cw":0}}"#)
               == .on(LampSetting(preset: .sky, brightness: 70)), "real Sky 70% readback")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[102,60,0],"ww":0,"cw":0}}"#)
               == .on(LampSetting(preset: .amber, brightness: 40)), "real Amber 40% readback")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":76,"cw":0}}"#)
               == .on(LampSetting(preset: .warm, brightness: 30)), "real Warm 30% readback")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,255,0],"ww":0,"cw":0}}"#) == .on(nil), "green has no preset")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":false,"rgb":[0,0,0],"ww":255,"cw":0}}"#) == .off, "off")
        assert(state(#"{"serve":"up","state":{"present":false},"age_ms":null}"#) == .noSignal, "lamp not advertising")
        assert(state(#"{"serve":"up","state":null}"#) == .noSignal, "bridge started, nothing heard yet")
        assert(state(#"{"serve":"down","state":{"present":true,"power_on":true}}"#) == .bridgeOffline, "no radio")
        assert(state(#"{"serve":"dry-run","state":null}"#) == .bridgeOffline, "dry run sends nothing")
        assert(state("not json") == .bridgeOffline, "garbage")

        for preset in LampPreset.allCases {
            for brightness in [LampSetting.range.lowerBound, 30, 73, 100] {
                let setting = LampSetting(preset: preset, brightness: brightness)
                let rgb: [Int], ww: Int, cw: Int
                switch setting.command {
                case let .hsv(h, s, v): (rgb, ww, cw) = (hsvToRGB(h, s, v), 0, 0)
                case let .white(t, b): (rgb, ww, cw) = ([0, 0, 0], 255 * b * (100 - t) / 10000, 255 * b * t / 10000)
                case .off: continue
                }
                let back = LampSetting.reading(rgb: rgb, ww: ww, cw: cw)
                assert(back?.preset == preset, "\(preset) at \(brightness)% reads back as itself, got \(String(describing: back))")
                assert(abs((back?.brightness ?? -9) - brightness) <= 1, "\(preset) at \(brightness)% keeps its brightness")
                assert(setting.command.setting == setting, "\(preset) at \(brightness)% command maps back")
            }
        }
        assert(LampSetting(preset: .sky, brightness: 0).brightness == 5 && LampSetting(preset: .sky, brightness: 140).brightness == 100)
        assert(String(data: LampSetting.first.command.body, encoding: .utf8) == #"{"args":[0,100],"cmd":"white"}"#)
        assert(String(data: LampCommand.off.body, encoding: .utf8) == #"{"args":[],"cmd":"off"}"#)

        // Memory: warm white, full, until something is remembered; then that, across launches.
        let suite = "com.abhaymettu.perch.lamp-selfcheck"
        let scratch = UserDefaults(suiteName: suite)!
        scratch.removePersistentDomain(forName: suite)
        let fresh = Lamp(defaults: scratch)
        assert(fresh.remembered == .first && fresh.remembered.command == .white(temperature: 0, brightness: 100), "first use is warm white, full")
        fresh.remember(LampSetting(preset: .violet, brightness: 35))
        let relaunched = Lamp(defaults: scratch)
        assert(relaunched.remembered == LampSetting(preset: .violet, brightness: 35), "remembered across launches")
        assert(relaunched.remembered.command == .hsv(hue: 275, saturation: 65, value: 35), "On brings it back")
        scratch.removePersistentDomain(forName: suite)

        assert(LampOutcome.parse(Data(#"{"status":"VERIFIED","verified":true}"#.utf8)).problem == nil)
        assert(LampOutcome.parse(Data(#"{"status":"UNVERIFIED","verified":false}"#.utf8)).problem == "Not confirmed by the lamp")
        assert(LampOutcome.parse(Data("{}".utf8)).problem == "The lamp did not respond")

        assert(LampBridge.local(environment: ["PERCH_LAMP_TOKEN_FILE": "/nonexistent/token"]) == nil, "no config, no row")
        assert(!LampBridge.isLoopback(URL(string: "http://example.com:8499")!), "token stays on this Mac")
        assert(!LampBridge.isLoopback(URL(string: "https://127.0.0.1:8499")!), "the bridge is plain http on loopback")
    }

    /// The lamp's own HSV to RGB, the advertisement already scaled by V.
    private static func hsvToRGB(_ h: Int, _ s: Int, _ v: Int) -> [Int] {
        let v = Double(v) / 100 * 255, s = Double(s) / 100
        let c = v * s, x = c * (1 - abs((Double(h) / 60).truncatingRemainder(dividingBy: 2) - 1)), m = v - c
        let (r, g, b): (Double, Double, Double) = switch h / 60 {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return [r, g, b].map { Int(($0 + m).rounded()) }
    }
    #endif
}
