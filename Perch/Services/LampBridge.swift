import Foundation

/// The desk lamp, through the local lamp bridge on this Mac (127.0.0.1:8499).
/// The bridge owns the radio and the readback: a command comes back VERIFIED
/// only when a fresh advertisement from the lamp matches it. Perch sends one
/// command at a time and shows only what the bridge reads back, never what it
/// asked for.
///
/// Foundation only, so `Scripts/test-lamp.sh` can compile it on its own
/// against a stand-in bridge.

/// A named colour. The name is the meaning; the swatch only hints at it.
enum LampPreset: String, CaseIterable, Sendable {
    case warm, cool, amber, coral, sky, violet

    var name: String {
        switch self {
        case .warm: "Warm"
        case .cool: "Cool"
        case .amber: "Amber"
        case .coral: "Coral"
        case .sky: "Sky"
        case .violet: "Violet"
        }
    }

    /// How the row says it: the whites say they are white.
    var longName: String {
        switch self {
        case .warm: "Warm white"
        case .cool: "Cool white"
        default: name
        }
    }

    func command(brightness: Int) -> LampCommand {
        switch self {
        case .warm: .white(temperature: 0, brightness: brightness)
        case .cool: .white(temperature: 100, brightness: brightness)
        case .amber: .hsv(hue: 35, saturation: 100, value: brightness)
        case .coral: .hsv(hue: 8, saturation: 75, value: brightness)
        case .sky: .hsv(hue: 200, saturation: 70, value: brightness)
        case .violet: .hsv(hue: 275, saturation: 65, value: brightness)
        }
    }

    /// sRGB. The colours are Okabe-Ito where one fits, and no two sit at the
    /// same lightness and hue side, so the swatches stay apart without colour
    /// vision too. The label is still what says which is which.
    var swatch: UInt32 {
        switch self {
        case .warm: 0xF2C879
        case .cool: 0xD6E6F5
        case .amber: 0xE69F00
        case .coral: 0xD55E00
        case .sky: 0x56B4E9
        case .violet: 0x7B4FB3
        }
    }
}

/// A colour at a brightness: what On brings back, and what a readback shows.
struct LampSetting: Equatable, Sendable {
    var preset: LampPreset
    /// Percent. Not below 5: under it the lamp's colours are too dim to read
    /// back as themselves.
    var brightness: Int {
        didSet { brightness = Self.clamp(brightness) }
    }

    init(preset: LampPreset, brightness: Int) {
        self.preset = preset
        self.brightness = Self.clamp(brightness)
    }

    static let range = 5...100
    /// Before anything was ever picked: warm white, full.
    static let first = LampSetting(preset: .warm, brightness: 100)

    static func clamp(_ value: Int) -> Int { min(max(value, range.lowerBound), range.upperBound) }

    var command: LampCommand { preset.command(brightness: brightness) }

    /// The setting a readback shows, or nil for a colour no preset names.
    /// White is rgb 0 with the warm and cool channels, whose sum is the
    /// brightness; a colour is the hue of its rgb, which the lamp scales by
    /// brightness without turning, so its brightest channel is the brightness.
    static func reading(rgb: [Int], ww: Int, cw: Int) -> LampSetting? {
        guard rgb.count == 3, let high = rgb.max(), let low = rgb.min() else { return nil }
        if high <= 3 {
            guard ww + cw > 0 else { return nil }
            return LampSetting(preset: cw > ww ? .cool : .warm, brightness: percent(ww + cw))
        }
        guard high - low >= 4 else { return nil }
        let hue = Self.hue(r: Double(rgb[0]), g: Double(rgb[1]), b: Double(rgb[2]))
        let colours = LampPreset.allCases.compactMap { preset -> (LampPreset, Double)? in
            guard case let .hsv(h, _, _) = preset.command(brightness: 100) else { return nil }
            let d = abs(hue - Double(h)).truncatingRemainder(dividingBy: 360)
            return (preset, min(d, 360 - d))
        }
        guard let nearest = colours.min(by: { $0.1 < $1.1 }), nearest.1 <= 20 else { return nil }
        return LampSetting(preset: nearest.0, brightness: percent(high))
    }

    private static func percent(_ channel: Int) -> Int { Int((Double(min(channel, 255)) * 100 / 255).rounded()) }

    private static func hue(r: Double, g: Double, b: Double) -> Double {
        let high = max(r, g, b), span = high - min(r, g, b)
        let h: Double = switch high {
        case r: ((g - b) / span).truncatingRemainder(dividingBy: 6)
        case g: (b - r) / span + 2
        default: (r - g) / span + 4
        }
        return (h * 60 + 360).truncatingRemainder(dividingBy: 360)
    }
}

/// What the bridge accepts. Plain `on` is never sent: it brings back whatever
/// the lamp last had, and On means the remembered setting.
enum LampCommand: Equatable, Sendable {
    case off
    case white(temperature: Int, brightness: Int)
    case hsv(hue: Int, saturation: Int, value: Int)

    var body: Data {
        let (cmd, args): (String, [Int]) = switch self {
        case .off: ("off", [])
        case let .white(t, b): ("white", [t, b])
        case let .hsv(h, s, v): ("hsv", [h, s, v])
        }
        return (try? JSONSerialization.data(withJSONObject: ["cmd": cmd, "args": args], options: [.sortedKeys])) ?? Data()
    }

    /// The setting this command asks for; nil for off.
    var setting: LampSetting? {
        let brightness: Int = switch self {
        case .off: 0
        case let .white(_, b): b
        case let .hsv(_, _, v): v
        }
        return LampPreset.allCases.first { $0.command(brightness: brightness) == self }
            .map { LampSetting(preset: $0, brightness: brightness) }
    }
}

/// The lamp as the bridge last read it.
enum LampReading: Equatable, Sendable {
    /// Nil: a colour no preset names.
    case on(LampSetting?)
    case off
    /// The bridge is up but the lamp is not advertising: unplugged, switched
    /// off at the wall, or out of range.
    case noSignal
    /// Nothing answers on the port, the token is refused, or the bridge has
    /// no radio (its `lampctl serve` child is down or in dry run).
    case bridgeOffline

    var isOn: Bool { if case .on = self { true } else { false } }
    var canCommand: Bool { self == .off || isOn }

    /// `GET /api/lamp/state`: `{"serve": "up", "state": {"present": true,
    /// "power_on": true, "rgb": [r, g, b], "ww": 255, "cw": 0, ...}, ...}`.
    static func parse(_ data: Data) -> LampReading {
        guard let snapshot = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              snapshot["serve"] as? String == "up" else { return .bridgeOffline }
        guard let state = snapshot["state"] as? [String: Any],
              state["present"] as? Bool != false,
              let power = state["power_on"] as? Bool else { return .noSignal }
        guard power else { return .off }
        let rgb = (state["rgb"] as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? []
        let ww = (state["ww"] as? NSNumber)?.intValue ?? 0
        let cw = (state["cw"] as? NSNumber)?.intValue ?? 0
        return .on(LampSetting.reading(rgb: rgb, ww: ww, cw: cw))
    }
}

/// A command's answer, in the bridge's words.
struct LampOutcome: Equatable, Sendable {
    let status: String

    var verified: Bool { status == "VERIFIED" }

    /// The line the row shows when the lamp did not confirm. Nil when there
    /// is nothing to say: confirmed, or replaced by a newer command.
    var problem: String? {
        switch status {
        case "VERIFIED", "SUPERSEDED": nil
        case "UNVERIFIED": "Not confirmed by the lamp"
        case "TIMEOUT": "No answer from the lamp yet"
        case "OFFLINE": "Bridge offline"
        default: "The lamp did not respond"
        }
    }

    /// `POST /api/lamp`: `{"status": "VERIFIED", "verified": true, ...}`.
    static func parse(_ data: Data) -> LampOutcome {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return LampOutcome(status: body?["status"] as? String ?? "ERROR")
    }
}

/// Where the bridge is and how to prove Perch may use it. The token is the
/// bridge's own, rewritten each time it starts, so it is read per request and
/// never kept, logged or shown.
struct LampBridge: Sendable {
    let base: URL
    let tokenFile: URL

    static let defaultTokenPath = "~/.config/mac499-bridge/token"

    /// Nil when this Mac has no lamp bridge set up: no token file, no lamp row.
    /// `PERCH_LAMP_URL` and `PERCH_LAMP_TOKEN_FILE` point it at a stand-in.
    static func local(environment: [String: String] = ProcessInfo.processInfo.environment) -> LampBridge? {
        let path = NSString(string: environment["PERCH_LAMP_TOKEN_FILE"] ?? defaultTokenPath).expandingTildeInPath
        guard FileManager.default.isReadableFile(atPath: path),
              let base = URL(string: environment["PERCH_LAMP_URL"] ?? "http://127.0.0.1:8499"),
              isLoopback(base) else { return nil }
        return LampBridge(base: base, tokenFile: URL(fileURLWithPath: path))
    }

    /// The token only ever goes to this Mac.
    static func isLoopback(_ url: URL) -> Bool {
        url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host ?? "")
    }

    func reading() async -> LampReading {
        guard let request = request("api/lamp/state", timeout: 3),
              let (data, response) = try? await Self.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return .bridgeOffline }
        return LampReading.parse(data)
    }

    /// The bridge answers once the lamp has confirmed or it gives up, 15 s at
    /// most; the timeout leaves it room.
    func send(_ command: LampCommand) async -> LampOutcome {
        guard var request = request("api/lamp", timeout: 20) else { return LampOutcome(status: "OFFLINE") }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = command.body
        guard let (data, response) = try? await Self.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return LampOutcome(status: "OFFLINE") }
        return LampOutcome.parse(data)
    }

    /// No Origin header: the bridge reads a tokened request without one as a
    /// local program, not a web page.
    func request(_ path: String, timeout: TimeInterval) -> URLRequest? {
        guard Self.isLoopback(base),
              let token = try? String(contentsOf: tokenFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else { return nil }
        var request = URLRequest(url: base.appendingPathComponent(path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.setValue(token, forHTTPHeaderField: "X-Bridge-Token")
        return request
    }

    /// Ephemeral: no cookies, no cache, nothing on disk.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()
}
