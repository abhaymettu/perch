import Foundation
import SwiftUI

/// One rate-limit window: the weekly account total, or a weekly window scoped
/// to a single model. The 5-hour session block is gone from both accounts
/// (since 2026-10-31), so it is neither parsed nor drawn.
struct UsageLimit: Identifiable, Equatable {
    let kind: String
    let percent: Int
    let severity: String
    let resetsAt: Date?
    let modelName: String?
    var customTitle: String? = nil

    var id: String { modelName.map { "\(kind):\($0)" } ?? kind }

    /// "Week" for the account total, "5-hour" for a session window,
    /// "Fable week" for a model's own window, or an explicit feed label.
    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if kind == "session" { return "5-hour" }
        return modelName.map { "\($0) week" } ?? "Week"
    }

    /// The meter fill. Brand colour while there is nothing to worry about.
    var color: Color {
        switch severity {
        case "critical": .alert
        case "warning":  .warn
        default:         .accent
        }
    }

    /// The percentage itself stays plain until it means something. Three orange
    /// numbers stacked up read as three warnings when none of them is one.
    var valueColor: Color {
        severity == "normal" ? .ink : color
    }

    /// Two units at most, "now", "14m", "2h 14m", "3d 5h", for the strip
    /// column and for the menu bar. A zero small unit is dropped, so a reset
    /// exactly two hours out reads "2h", not "2h 0m".
    func countdown(from now: Date = Date()) -> String {
        guard let resetsAt else { return "" }

        // Rounded, because the interval is read a hair after it is computed and
        // truncation would turn 2h1m into 2h0m.
        let minutes = Int(resetsAt.timeIntervalSince(now).rounded()) / 60
        func pair(_ big: Int, _ bigUnit: String, _ small: Int, _ smallUnit: String) -> String {
            small == 0 ? "\(big)\(bigUnit)" : "\(big)\(bigUnit) \(small)\(smallUnit)"
        }
        switch minutes {
        case ..<1:    return "now"
        case ..<60:   return "\(minutes)m"
        case ..<1440: return pair(minutes / 60, "h", minutes % 60, "m")
        default:      return pair(minutes / 1440, "d", minutes % 1440 / 60, "h")
        }
    }

    /// The window this number was observed in has rolled over, so the number
    /// describes a window that no longer exists. `now` comes from the view's
    /// clock: a card drawn a minute before a reset must flip when the reset
    /// passes, not when the next poll happens to redraw it.
    func hasReset(at now: Date = Date()) -> Bool {
        resetsAt.map { $0 <= now } ?? false
    }
}

/// One Claude account's own windows, as the perch-usage LaunchAgent last saw
/// them. Accounts have separate limits on separate clocks, so nothing here is
/// ever added up or averaged across accounts.
struct AccountUsage: Identifiable, Equatable {
    let id: String
    /// His own name for the account, from accounts.json ("Main account").
    let label: String?
    let email: String?
    /// The plan as perch-usage reports it ("Ultra"), shown as given.
    let plan: String?
    /// live | cached | unavailable | removed-needs-reauth
    let status: String
    let reason: String?
    let windows: [UsageLimit]
    let observedAt: Date?
    var provider: String? = nil

    /// Signed out on this Mac: the numbers are history, kept for reference.
    var isSignedOut: Bool { status == "removed-needs-reauth" }

    var isAntigravity: Bool { provider == "antigravity" || id == "antigravity" }

    /// The id is for data only; a registry without a label falls back to the email.
    var name: String { label ?? email ?? id }

    func window(_ kind: String) -> UsageLimit? { windows.first { $0.kind == kind } }

    /// Three missed polls.
    static let staleAfter: TimeInterval = 15 * 60

    /// Not read live within the last 15 minutes, so the numbers may have moved.
    /// Age only, not status: one poll 429'd by the shared usage endpoint marks the
    /// row cached while its numbers are still minutes old (acct2, 2026-10-27).
    func isStale(at now: Date) -> Bool {
        observedAt.map { now.timeIntervalSince($0) > Self.staleAfter } ?? true
    }
}

/// Reads Anthropic's OAuth usage endpoint, percent of limit per window, which
/// is the "am I about to be cut off" number. Dollars spent cannot answer that.
///
/// The token is read from the Keychain on every fetch and never written to disk
/// or logged.
@Observable
final class LimitsMonitor {

    private(set) var limits: [UsageLimit] = []
    private(set) var model: String?
    private(set) var error: String?

    /// Set when a fetch failed but earlier numbers are still on screen. The
    /// panel keeps showing them rather than blanking out.
    private(set) var isStale = false

    /// Every account perch-usage polls, signed-in first, and which of them the
    /// menu bar numbers belong to. Empty when its state file is missing.
    private(set) var accounts: [AccountUsage] = []
    private(set) var account: String?

    /// The account the menu bar title follows, as chosen in the panel.
    /// nil follows perch-usage's default account.
    private(set) var menuBarAccount: String? = UserDefaults.standard.string(forKey: LimitsMonitor.menuBarAccountKey)
    private static let menuBarAccountKey = "menuBarAccount"
    @ObservationIgnored private var accountsStamp: Date?

    /// The endpoint drops persistently-429ing callers into a punitive bucket.
    /// 180s is the documented-safe floor; countdowns tick off `resetsAt`
    /// locally, so a slower poll costs nothing on screen.
    private static let interval: TimeInterval = 180
    private static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    private var timer: Timer?
    private var userAgent: String?

    init() {
        reloadAccountsIfChanged()
        Task { await refresh() }

        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
    }

    deinit { timer?.invalidate() }

    #if DEBUG
    /// Seeded and inert, for the preview harness. Real data is `normal` almost
    /// all the time, so warning and critical would otherwise ship unrendered.
    init(frozen limits: [UsageLimit], model: String? = "opus-5", error: String? = nil, stale: Bool = false,
         accounts: [AccountUsage] = [], account: String? = nil, menuBarAccount: String? = nil) {
        self.accounts = accounts
        self.account = account
        self.menuBarAccount = menuBarAccount
        self.limits = limits
        self.isStale = stale
        self.model = model
        self.error = error
    }
    #endif

    // MARK: - Fetch

    func refresh() async {
        do {
            let parsed = try Self.parse(await fetch())
            let settingsModel = Self.configuredModel()
            Self.publish(parsed)
            await MainActor.run {
                self.limits = parsed
                self.model = settingsModel
                self.error = nil
                self.isStale = false
            }
        } catch {
            let reason = (error as? UsageError)?.hint ?? "Usage API unreachable"
            await MainActor.run {
                self.error = reason
                self.isStale = !self.limits.isEmpty
            }
        }
    }

    enum UsageError: Error {
        case keychain, expired, http(Int)

        var hint: String {
            switch self {
            case .keychain:    "Keychain access denied"
            case .expired:     "Session expired, run /login"
            case .http(let c): "Usage API returned \(c)"
            }
        }
    }

    private func fetch() async throws -> Data {
        var request = URLRequest(url: Self.url, timeoutInterval: 20)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        // A generic User-Agent lands this endpoint in a punitive rate-limit
        // bucket that returns persistent 429s.
        request.setValue("claude-code/\(await version())", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw UsageError.http(status) }
        return data
    }

    /// Shells out to `security` rather than calling `SecItemCopyMatching`: the
    /// Keychain ACL on this item is granted to that binary already, and Perch's
    /// own signature changes on every rebuild.
    private func token() async throws -> String {
        guard let output = await Shell.run(
            "/usr/bin/security",
            arguments: ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        ),
        let data = output.data(using: .utf8),
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let oauth = root["claudeAiOauth"] as? [String: Any],
        let accessToken = oauth["accessToken"] as? String else { throw UsageError.keychain }

        // expiresAt is milliseconds since the epoch, not seconds.
        let expiresAt = (oauth["expiresAt"] as? Double ?? 0) / 1000
        guard expiresAt > Date().timeIntervalSince1970 else { throw UsageError.expired }

        return accessToken
    }

    private func version() async -> String {
        if let userAgent { return userAgent }

        let paths = [
            ("~/.local/bin/claude" as NSString).expandingTildeInPath,
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude"
        ]
        var found: String?
        if let executable = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            found = await Shell.run(executable, arguments: ["--version"])?
                .split(separator: " ").first.map(String.init)
        }

        let resolved = found ?? "2.1.0"
        userAgent = resolved
        return resolved
    }

    // MARK: - Parsing

    /// The payload also carries a dozen null-valued codename windows
    /// (`nimbus_quill`, `tangelo`, …). `limits` is the normalised view of all
    /// of them and the only thing worth decoding.
    static func parse(_ data: Data) throws -> [UsageLimit] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["limits"] as? [[String: Any]] else { throw UsageError.http(0) }

        return raw.compactMap { entry -> UsageLimit? in
            guard let kind = entry["kind"] as? String,
                  let percent = entry["percent"] as? Int else { return nil }

            // Weekly windows only: the 5-hour session block no longer applies.
            // A scoped weekly window at 0% is a model nobody is using.
            guard kind.hasPrefix("weekly"), kind != "weekly_scoped" || percent > 0 else { return nil }

            let model = (entry["scope"] as? [String: Any])?["model"] as? [String: Any]

            return UsageLimit(
                kind: kind,
                percent: min(max(percent, 0), 100),
                severity: entry["severity"] as? String ?? "normal",
                resetsAt: (entry["resets_at"] as? String).flatMap(ISO8601DateFormatter.usage.date(from:)),
                modelName: model?["display_name"] as? String
            )
        }
    }

    // MARK: - Widget feed

    /// Mirrors each successful fetch into Scriptable's iCloud folder, where the
    /// companion iOS widget (`Widget/Perch Usage.js`) reads it. Percentages and
    /// reset times only, never the token. A no-op unless Scriptable's folder
    /// already exists.
    private static let scriptableDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents")

    private static func publish(_ limits: [UsageLimit]) {
        guard FileManager.default.fileExists(atPath: scriptableDirectory.path) else { return }

        let payload: [String: Any] = [
            "fetchedAt": Date().timeIntervalSince1970,
            "limits": limits.map { limit -> [String: Any] in
                [
                    "kind": limit.kind,
                    "percent": limit.percent,
                    "severity": limit.severity,
                    "resetsAt": limit.resetsAt.map(\.timeIntervalSince1970) ?? NSNull() as Any,
                    "model": limit.modelName ?? NSNull() as Any
                ]
            }
        ]

        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: scriptableDirectory.appending(path: "perch-usage.json"), options: .atomic)
        }
    }

    private static func configuredModel() -> String? {
        let path = ("~/.claude/settings.json" as NSString).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: path),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return root["model"] as? String
    }

    // MARK: - Menu bar

    /// The window the menu bar carries: the weekly account total.
    var headline: UsageLimit? {
        limits.first { $0.kind == "weekly_all" }
    }

    /// Awake while there is a live reading to watch; dozing before the first
    /// fetch and while the chosen account is signed out.
    var owlAwake: Bool {
        isMultiAccount ? selectedAccount?.status == "live" : !limits.isEmpty
    }

    /// Red owl: any window critical, or the numbers shown are failing to refresh.
    /// A signed-out account is a known state the user chose to watch, not a failure.
    var owlAlert: Bool {
        guard isMultiAccount else { return error != nil || limits.contains { $0.severity == "critical" } }
        guard let picked = selectedAccount else { return true }
        return (!picked.isSignedOut && picked.isStale(at: Date())) || picked.windows.contains { $0.severity == "critical" }
    }

    /// nil while there is no current week to show: no reading yet, a
    /// signed-out account, or a window that has already rolled over.
    func menuBarReading(at now: Date = Date()) -> MenuBarReading? {
        let week = isMultiAccount ? selectedAccount.flatMap { $0.isSignedOut ? nil : $0.window("weekly_all") } : headline
        guard let week, !week.hasReset(at: now) else { return nil }
        return MenuBarReading(account: isMultiAccount ? menuBarAccountID : nil, percent: week.percent, severity: week.severity)
    }

    var menuBarTitle: String { menuBarTitle(at: Date()) }

    /// With several accounts the title and that account's card read the same
    /// state.json row, so they can never disagree. The title is numbers only,
    /// whichever account is picked: which one it is shows in the panel, as the
    /// filled ring. A chosen account that is missing, signed
    /// out or stale says so: never another account's numbers in its place.
    func menuBarTitle(at now: Date) -> String {
        guard isMultiAccount else { return fetchedTitle }
        guard let picked = selectedAccount else { return "Account not found" }
        if picked.isSignedOut { return "Signed out" }
        guard let week = picked.window("weekly_all") else { return "Usage unavailable" }

        let part = week.hasReset(at: now) ? "Reset" : "\(week.percent)%"
        return part + (picked.isStale(at: now) ? " · stale" : "")
    }

    /// "44%": the week's percent used, never remaining, beside the owl the way
    /// the battery item shows its charge. With no successful fetch
    /// yet it says so rather than guessing 0. "stale" is appended when the
    /// last fetch failed.
    private var fetchedTitle: String {
        guard let headline else { return error == nil ? "Usage …" : "Usage unavailable" }
        return "\(headline.percent)%" + (isStale ? " · stale" : "")
    }

    // MARK: - Accounts

    /// Written every 300 s by the perch-usage LaunchAgent, which polls each
    /// account with that account's own keychain item. Perch only reads it: no
    /// extra token, no extra call against the endpoint's rate limit.
    private static let accountsPath = ("~/.local/state/perch-usage/state.json" as NSString).expandingTildeInPath

    static func readAccounts() -> (account: String?, accounts: [AccountUsage]) {
        FileManager.default.contents(atPath: accountsPath).map(parseAccounts) ?? (nil, [])
    }

    /// Cards and the panel's picker take over once there is more than one account.
    var isMultiAccount: Bool { accounts.count > 1 }

    var menuBarAccountID: String? { menuBarAccount ?? account }

    var selectedAccount: AccountUsage? { accounts.first { $0.id == menuBarAccountID } }

    func chooseMenuBarAccount(_ id: String) {
        guard id != menuBarAccountID else { return }
        menuBarAccount = id
        UserDefaults.standard.set(id, forKey: Self.menuBarAccountKey)
        NotificationCenter.default.post(name: .perchMenuBarAccountChanged, object: nil)
    }

    /// Called every second: a stat, and a read only when the poller has written.
    /// A file that will not parse is skipped without recording its stamp, so it
    /// is read again next second rather than blanking the cards.
    func reloadAccountsIfChanged() {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Self.accountsPath))?[.modificationDate] as? Date
        guard stamp != accountsStamp else { return }
        let read = Self.readAccounts()
        guard stamp == nil || !read.accounts.isEmpty else { return }
        accountsStamp = stamp
        (account, accounts) = read
    }

    /// Missing or malformed pieces drop out rather than failing the file: an
    /// unavailable account has no windows at all, and that is a state to show.
    static func parseAccounts(_ data: Data) -> (account: String?, accounts: [AccountUsage]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["accounts"] as? [String: [String: Any]] else { return (nil, []) }

        func window(_ kind: String, _ value: Any?, model: String? = nil) -> UsageLimit? {
            guard let value = value as? [String: Any],
                  let number = value["usage_percent"] as? NSNumber else { return nil }
            let percent = Int(number.doubleValue.rounded())
            return UsageLimit(kind: kind, percent: min(max(percent, 0), 100),
                              severity: value["severity"] as? String ?? "normal",
                              resetsAt: date(value["resets_at"]), modelName: model,
                              customTitle: value["label"] as? String)
        }

        let modelOrder = ["fable", "claude_gpt", "claude_gpt_5h"]
        let accounts = raw.map { id, entry in
            let provider = entry["provider"] as? String
            let isAntigravity = provider == "antigravity" || id == "antigravity"
            let sessionWindow = isAntigravity ? window("session", entry["session"]) : nil
            let rawModels = (entry["models"] as? [String: Any]) ?? [:]
            let orderedKeys = modelOrder.filter { rawModels[$0] != nil }
                + rawModels.keys.filter { !modelOrder.contains($0) }.sorted()
            let modelWindows = orderedKeys.compactMap { key -> UsageLimit? in
                if isAntigravity && key == "gemini_5h" && sessionWindow != nil { return nil }
                let display = key == "fable" ? "Fable" : key
                guard let limit = window("weekly_scoped", rawModels[key], model: display) else { return nil }
                if isAntigravity && (key == "claude_gpt" || key == "claude_gpt_5h") && limit.percent == 0 {
                    return nil
                }
                return limit
            }
            return AccountUsage(
                id: id,
                label: entry["label"] as? String,
                email: entry["email"] as? String,
                plan: (entry["plan"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                status: entry["status"] as? String ?? "unavailable",
                reason: entry["reason"] as? String,
                windows: [window("weekly_all", entry["weekly"]), sessionWindow].compactMap { $0 } + modelWindows,
                observedAt: date(entry["observed_at"]),
                provider: provider
            )
        }
        // Signed-in accounts first, Claude accounts (acct*) before other providers, then by id.
        return (root["account"] as? String,
                accounts.sorted {
                    ($0.isSignedOut ? 1 : 0, $0.id.hasPrefix("acct") ? 0 : 1, $0.id)
                        < ($1.isSignedOut ? 1 : 0, $1.id.hasPrefix("acct") ? 0 : 1, $1.id)
                })
    }

    /// The writer emits timestamps both with and without fractional seconds.
    private static func date(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        return ISO8601DateFormatter.usage.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }

    #if DEBUG
    /// Pins the headline window and the scoped-window filter, the two rules that
    /// decide what the menu bar says.
    static func selfCheck() {
        let payload = """
        {"limits":[
          {"kind":"session","percent":4,"severity":"normal","resets_at":"2026-08-31T09:00:00.000000+00:00","scope":null},
          {"kind":"weekly_all","percent":44,"severity":"normal","resets_at":"2026-08-31T09:00:00.000000+00:00","scope":null},
          {"kind":"weekly_scoped","percent":41,"severity":"normal","resets_at":null,"scope":{"model":{"display_name":"Fable"}}},
          {"kind":"weekly_scoped","percent":0,"severity":"normal","resets_at":null,"scope":{"model":{"display_name":"Opus"}}}
        ]}
        """
        let parsed = try! parse(Data(payload.utf8))
        assert(parsed.map(\.kind) == ["weekly_all", "weekly_scoped"], "session or 0% scoped window kept: \(parsed.map(\.kind))")
        assert(parsed[0].resetsAt != nil, "fractional-second resets_at failed to decode")
        assert(parsed[1].title == "Fable week", "got \(parsed[1].title)")

        // Frozen, not live: a live monitor's init reads the Keychain and calls
        // the endpoint before the timer can be stopped.
        let monitor = LimitsMonitor(frozen: [])

        monitor.limits = parsed
        assert(monitor.menuBarTitle == "44%", "got '\(monitor.menuBarTitle)'")

        monitor.limits = [parsed[1]]
        assert(monitor.menuBarTitle == "Usage …" || monitor.menuBarTitle == "Usage unavailable",
               "no week window must not read as 0%: '\(monitor.menuBarTitle)'")

        monitor.limits = []
        assert(monitor.menuBarTitle == "Usage …" || monitor.menuBarTitle == "Usage unavailable",
               "empty limits must not read as 0%: '\(monitor.menuBarTitle)'")

        // Both units, and the zero one dropped.
        let cases: [(TimeInterval, String)] = [
            (30, "now"), (840, "14m"), (8040, "2h 14m"), (7200, "2h"),
            (277_200, "3d 5h"), (259_200, "3d"),
        ]
        for (seconds, expected) in cases {
            let limit = UsageLimit(kind: "weekly_all", percent: 1, severity: "normal",
                                   resetsAt: Date().addingTimeInterval(seconds), modelName: nil)
            assert(limit.countdown() == expected, "\(seconds)s gave '\(limit.countdown())', want '\(expected)'")
        }

        // Injected clock: a window that reset a minute ago is passed, not "1m".
        let reset = ISO8601DateFormatter().date(from: "2026-10-09T15:39:00Z")!
        let expiring = UsageLimit(kind: "weekly_all", percent: 4, severity: "normal", resetsAt: reset, modelName: nil)
        assert(!expiring.hasReset(at: reset.addingTimeInterval(-60)) && expiring.countdown(from: reset.addingTimeInterval(-60)) == "1m")
        assert(expiring.hasReset(at: reset), "a reset at exactly now is passed")
        assert(expiring.hasReset(at: reset.addingTimeInterval(60)))

        // Accounts: signed-in first, both timestamp shapes, Fable kept, the
        // feed's null session dropped, plan as given, garbage empty.
        let state = """
        {"account":"acct2","accounts":{
          "acct1":{"status":"removed-needs-reauth","plan":"Ultra","session":null,
                   "weekly":{"usage_percent":99,"resets_at":"2026-10-09T15:39:00+00:00"},"observed_at":"2026-10-09T15:05:48+00:00"},
          "acct2":{"status":"live","plan":"Ultra","session":{"usage_percent":8,"resets_at":"2026-10-09T19:59:00+00:00"},
                   "weekly":{"usage_percent":2,"resets_at":"2026-10-12T02:00:00+00:00"},"models":{"fable":{"usage_percent":1,"resets_at":null}},
                   "observed_at":"2026-10-09T15:40:51.3+00:00"}}}
        """
        let (owner, accounts) = parseAccounts(Data(state.utf8))
        assert(owner == "acct2" && accounts.map(\.id) == ["acct2", "acct1"], "got \(accounts.map(\.id))")
        assert(accounts.allSatisfy { $0.observedAt != nil }, "observed_at failed to decode")
        assert(accounts[0].windows.map(\.title) == ["Week", "Fable week"], "got \(accounts[0].windows.map(\.title))")
        assert(accounts.allSatisfy { $0.plan == "Ultra" })
        assert(accounts[1].isSignedOut && accounts[1].windows.count == 1)
        assert(accounts[1].windows[0].hasReset(at: reset.addingTimeInterval(60)))
        assert(parseAccounts(Data("garbage".utf8)).accounts.isEmpty)

        // Title and card from one row; the chosen account is never swapped for another.
        let at = ISO8601DateFormatter().date(from: "2026-10-09T15:42:00Z")!
        let labelled = parseAccounts(Data(state.replacingOccurrences(of: "\"acct1\":{", with: "\"acct1\":{\"label\":\"Main account\",")
            .replacingOccurrences(of: "\"acct2\":{", with: "\"acct2\":{\"label\":\"Second account\",").utf8))
        let rows = LimitsMonitor(frozen: parsed, accounts: labelled.accounts, account: "acct2")
        assert(rows.menuBarTitle(at: at) == "2%", "got '\(rows.menuBarTitle(at: at))'")
        // The fixture's 15:40Z reading is long past 15 minutes on the real clock.
        assert(rows.selectedAccount?.name == "Second account" && rows.owlAlert, "a stale live row alarms")
        assert(rows.menuBarTitle(at: at.addingTimeInterval(16 * 60)) == "2% · stale")
        let main = LimitsMonitor(frozen: [], accounts: labelled.accounts, account: "acct2", menuBarAccount: "acct1")
        assert(main.menuBarTitle(at: at) == "Signed out", "got '\(main.menuBarTitle(at: at))'")
        assert(!main.owlAwake && !main.owlAlert, "a signed-out choice dozes, it does not alarm")
        let gone = LimitsMonitor(frozen: parsed, accounts: labelled.accounts, account: "acct2", menuBarAccount: "acct9")
        assert(gone.menuBarTitle(at: at) == "Account not found" && gone.owlAlert)

        // Binding: a picked live account shows its own numbers, never the default's.
        let both = parseAccounts(Data(state.replacingOccurrences(of: "\"removed-needs-reauth\"", with: "\"live\"")
            .replacingOccurrences(of: "\"observed_at\":\"2026-10-09T15:05:48+00:00\"", with: "\"observed_at\":\"2026-10-09T15:40:51+00:00\"").utf8))
        let early = reset.addingTimeInterval(-120)
        let picked1 = LimitsMonitor(frozen: parsed, accounts: both.accounts, account: "acct2", menuBarAccount: "acct1")
        let picked2 = LimitsMonitor(frozen: parsed, accounts: both.accounts, account: "acct2", menuBarAccount: "acct2")
        assert(picked1.menuBarTitle(at: early) == "99%", "got '\(picked1.menuBarTitle(at: early))'")
        assert(picked1.menuBarTitle(at: reset.addingTimeInterval(60)) == "Reset")
        assert(picked2.menuBarTitle(at: early) == "2%", "got '\(picked2.menuBarTitle(at: early))'")

        // The owl's cue: the picked account's own week, and nothing once it is signed out.
        assert(picked1.menuBarReading(at: reset.addingTimeInterval(60)) == nil, "a week past its reset is not a reading")
        assert(main.menuBarReading(at: at) == nil)
        assert(rows.menuBarReading(at: at) == MenuBarReading(account: "acct2", percent: 2, severity: "normal"))
        let (calm, warm) = (MenuBarReading(account: "a", percent: 40, severity: "normal"),
                            MenuBarReading(account: "a", percent: 41, severity: "warning"))
        assert(OwlRepertoire.reaction(from: calm, to: calm) == nil)
        assert(OwlRepertoire.reaction(from: calm, to: warm)?.name == "double take")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "a", percent: 42, severity: "warning"))?.name == "notice the number")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "a", percent: 0, severity: "normal"))?.name == "cheer")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "b", percent: 0, severity: "normal")) == nil,
               "another account's number is not this one's week rolling over")

        // One missed poll is not stale: a cached row 5 minutes old reads fresh, 16 minutes old does not.
        let cached = parseAccounts(Data(state.replacingOccurrences(of: "\"status\":\"live\"", with: "\"status\":\"cached\"").utf8))
        let missed = LimitsMonitor(frozen: parsed, accounts: cached.accounts, account: "acct2", menuBarAccount: "acct2")
        let observed = ISO8601DateFormatter.usage.date(from: "2026-10-09T15:40:51.3+00:00")!
        assert(missed.selectedAccount?.status == "cached")
        assert(missed.menuBarTitle(at: observed.addingTimeInterval(5 * 60)) == "2%")
        assert(missed.menuBarTitle(at: observed.addingTimeInterval(16 * 60)) == "2% · stale")

        // Antigravity provider row: sorts after Claude accounts, exposes Weekly + 5-hour session,
        // rounds floats, drops duplicate/0% 3P noise, and surfaces 3P only when used.
        let agState = """
        {"account":"acct2","accounts":{
          "antigravity":{"provider":"antigravity","label":"Antigravity","plan":"AI Ultra","status":"live",
            "weekly":{"usage_percent":1.6,"resets_at":"2026-10-16T20:00:00+00:00"},
            "session":{"label":"5-hour","usage_percent":3.2,"resets_at":"2026-10-09T20:00:00+00:00"},
            "models":{
              "claude_gpt":{"label":"Claude & GPT week","usage_percent":0,"resets_at":null}
            },
            "observed_at":"2026-10-09T15:40:51+00:00"},
          "acct2":{"label":"Second account","plan":"Ultra","status":"live",
            "weekly":{"usage_percent":2,"resets_at":"2026-10-12T02:00:00+00:00"},
            "observed_at":"2026-10-09T15:40:51+00:00"}}}
        """
        let agParsed = parseAccounts(Data(agState.utf8))
        assert(agParsed.accounts.map(\.id) == ["acct2", "antigravity"], "got \(agParsed.accounts.map(\.id))")
        let ag = agParsed.accounts[1]
        assert(ag.isAntigravity && ag.plan == "AI Ultra")
        assert(ag.windows.map(\.title) == ["Week", "5-hour"], "got \(ag.windows.map(\.title))")
        assert(ag.windows.map(\.kind) == ["weekly_all", "session"], "got \(ag.windows.map(\.kind))")
        assert(ag.windows.map(\.percent) == [2, 3], "got \(ag.windows.map(\.percent))")
        let agMonitor = LimitsMonitor(frozen: parsed, accounts: agParsed.accounts, account: "acct2", menuBarAccount: "antigravity")
        assert(agMonitor.menuBarTitle(at: at) == "2%", "got '\(agMonitor.menuBarTitle(at: at))'")

        // A second antigravity subscription is its own row after the first, and can drive the menu bar.
        let ag2State = agState.replacingOccurrences(of: "\"acct2\":{\"label\"", with: """
          "antigravity2":{"provider":"antigravity","label":"Antigravity 2","plan":"AI Ultra","status":"live",
            "weekly":{"usage_percent":7,"resets_at":"2026-10-16T20:00:00+00:00"},
            "observed_at":"2026-10-09T15:40:51+00:00"},
          "acct2":{"label"
        """)
        let ag2Parsed = parseAccounts(Data(ag2State.utf8))
        assert(ag2Parsed.accounts.map(\.id) == ["acct2", "antigravity", "antigravity2"], "got \(ag2Parsed.accounts.map(\.id))")
        assert(ag2Parsed.accounts[2].isAntigravity && ag2Parsed.accounts[2].name == "Antigravity 2")
        let ag2Monitor = LimitsMonitor(frozen: parsed, accounts: ag2Parsed.accounts, account: "acct2", menuBarAccount: "antigravity2")
        assert(ag2Monitor.menuBarTitle(at: at) == "7%", "got '\(ag2Monitor.menuBarTitle(at: at))'")

        let agActive3P = parseAccounts(Data(agState.replacingOccurrences(of: "\"usage_percent\":0", with: "\"usage_percent\":6").utf8))
        assert(agActive3P.accounts[1].windows.map(\.title) == ["Week", "5-hour", "Claude & GPT week"],
               "got \(agActive3P.accounts[1].windows.map(\.title))")
    }
    #endif
}

extension ISO8601DateFormatter {
    // resets_at carries fractional seconds; the default formatter rejects them.
    static let usage: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
