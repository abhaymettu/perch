import Foundation

/// The lamp switch's state. Read from the bridge every 2 s while the panel is
/// open and never while it is closed, so a closed Perch costs the lamp nothing.
/// On means warm white unless a colour was picked since Perch started.
@Observable
final class Lamp {
    /// What the bridge last read back. Nil until the first read.
    private(set) var reading: LampReading?
    /// The command on its way, shown on the switch while it runs.
    private(set) var pending: LampCommand?
    /// Why the last command did not take, until the next one starts.
    private(set) var problem: String?
    /// The colour picked this session, which On brings back.
    private(set) var picked: LampPreset?
    /// False on a Mac with no lamp bridge: the row is not shown.
    private(set) var isAvailable: Bool

    private var bridge: LampBridge?
    private var watch: Task<Void, Never>?
    private let frozen: Bool

    init() {
        let bridge = LampBridge.local()
        frozen = false
        self.bridge = bridge
        isAvailable = bridge != nil
    }

    #if DEBUG
    /// For the preview harness: a fixed state, no reads, no commands. A nil
    /// reading is a Mac without the bridge.
    init(frozen reading: LampReading?) {
        frozen = true
        self.reading = reading
        isAvailable = reading != nil
    }
    #endif

    /// What the switch shows: where it is going, else where it is.
    var displayedOn: Bool {
        if let pending { return pending != .off }
        return reading?.isOn ?? false
    }

    /// The colour the chip shows: on its way, else on the lamp, else what On
    /// would bring back.
    var displayedPreset: LampPreset? {
        if let preset = pending?.preset { return preset }
        if case let .on(preset) = reading { return preset }
        return picked ?? .warm
    }

    /// What turning on sends.
    var onCommand: LampCommand { (picked ?? .warm).command }

    var canCommand: Bool { pending == nil && reading?.canCommand == true }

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
        if pending == nil, now != reading { reading = now }
    }

    // MARK: - Commands

    @MainActor
    func setOn(_ on: Bool) async {
        await send(on ? onCommand : .off)
    }

    /// A colour also turns the lamp on; the lamp does that by itself.
    @MainActor
    func pick(_ preset: LampPreset) async {
        guard canCommand else { return }
        picked = preset
        await send(preset.command)
    }

    /// Only while the lamp is there to hear it: no signal, no command.
    @MainActor
    private func send(_ command: LampCommand) async {
        guard !frozen, let bridge, canCommand else { return }
        pending = command
        problem = nil
        let outcome = await bridge.send(command)
        reading = await bridge.reading()
        pending = nil
        problem = outcome.problem
    }

    #if DEBUG
    /// The bridge's answers as Perch reads them, the presets as the lamp
    /// reads them back, and the warm default.
    static func selfCheck() {
        func state(_ json: String) -> LampReading { LampReading.parse(Data(json.utf8)) }
        let warm = #"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":255,"cw":0,"mode":97}}"#
        assert(state(warm) == .on(.warm), "full warm white")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":127,"cw":0}}"#) == .on(.warm), "half warm white")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,0,0],"ww":0,"cw":255}}"#) == .on(.cool), "cool white")
        // The 2026-10-12 20:11 readback of hsv 30 100 40.
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[102,51,0],"ww":0,"cw":0}}"#) == .on(.amber), "hsv 30 reads as Amber")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":true,"rgb":[0,255,0],"ww":0,"cw":0}}"#) == .on(nil), "green has no preset")
        assert(state(#"{"serve":"up","state":{"present":true,"power_on":false,"rgb":[0,0,0],"ww":255,"cw":0}}"#) == .off, "off")
        assert(state(#"{"serve":"up","state":{"present":false},"age_ms":null}"#) == .noSignal, "lamp not advertising")
        assert(state(#"{"serve":"up","state":null}"#) == .noSignal, "bridge started, nothing heard yet")
        assert(state(#"{"serve":"down","state":{"present":true,"power_on":true}}"#) == .bridgeOffline, "no radio")
        assert(state(#"{"serve":"dry-run","state":null}"#) == .bridgeOffline, "dry run sends nothing")
        assert(state("not json") == .bridgeOffline, "garbage")

        for preset in LampPreset.allCases {
            let rgb: [Int], ww: Int, cw: Int
            switch preset.command {
            case let .hsv(h, s, v): (rgb, ww, cw) = (hsvToRGB(h, s, v), 0, 0)
            case let .white(t, b): (rgb, ww, cw) = ([0, 0, 0], 255 * b * (100 - t) / 10000, 255 * b * t / 10000)
            case .off: continue
            }
            assert(LampPreset.matching(rgb: rgb, ww: ww, cw: cw) == preset, "\(preset) reads back as itself")
            assert(preset.command.preset == preset, "\(preset) command maps back")
        }

        let off = Lamp(frozen: .off)
        assert(off.onCommand == .white(temperature: 0, brightness: 100), "on is warm white, full")
        assert(off.displayedPreset == .warm && !off.displayedOn, "off shows the warm chip")
        assert(String(data: LampCommand.white(temperature: 0, brightness: 100).body, encoding: .utf8) == #"{"args":[0,100],"cmd":"white"}"#)
        assert(String(data: LampCommand.off.body, encoding: .utf8) == #"{"args":[],"cmd":"off"}"#)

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
