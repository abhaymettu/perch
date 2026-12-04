import Foundation
import SwiftUI

/// How full a window is, said three ways: a word, a glyph, and colour last, so
/// the state reads without colour. Under 70% used is normal, 70 to 89 is low,
/// 90 or more is dry.
enum Severity: String, Equatable {
    case normal, low, dry

    /// Banded on the exact figure, before any rounding, as the feed and the phone band.
    init(used: Double) { self = used >= 90 ? .dry : used >= 70 ? .low : .normal }
    init(used: Int) { self.init(used: Double(used)) }

    /// "low", "dry", or "limit" once the window is spent; nothing when normal.
    func word(used: Int) -> String? {
        self == .normal ? nil : used >= 100 ? "limit" : rawValue
    }

    /// Half ring for low, filled triangle for dry.
    var symbol: String? {
        switch self {
        case .normal: nil
        case .low:    "circle.lefthalf.filled"
        case .dry:    "triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .normal: .sevNormal
        case .low:    .sevLow
        case .dry:    .sevDry
        }
    }
}

/// One window of one subscription: its week, its 5-hour window, or a model's own week.
struct UsageLimit: Identifiable, Equatable {
    /// weekly_all | session | weekly_scoped
    let kind: String
    /// Percent used, 0 to 100.
    let percent: Int
    let resetsAt: Date?
    let modelName: String?
    /// The unrounded percent used, when the feed gave one; the band comes from it.
    var exact: Double? = nil
    /// Percent of the window spent per hour, as the reader last measured it.
    var burn: Double? = nil

    var id: String { modelName.map { "\(kind):\($0)" } ?? kind }

    var title: String {
        if kind == "session" { return "5-hour" }
        return modelName.map { "\($0) week" } ?? "Week"
    }

    var severity: Severity { Severity(used: exact ?? Double(percent)) }

    /// Two units at most, "now", "14m", "2h 14m", "3d 5h". A zero small unit
    /// is dropped, so a reset exactly two hours out reads "2h", not "2h 0m".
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

    /// The window this number was observed in has rolled over. `now` comes from
    /// the view's clock, so a card flips when the reset passes, not at the next poll.
    func hasReset(at now: Date = Date()) -> Bool {
        resetsAt.map { $0 <= now } ?? false
    }
}

/// Burn against the rate that would use the window exactly by its reset.
struct Pace: Equatable {
    let need: Double?
    let burn: Double?
    /// under | on | over
    let verdict: String?
}

/// One quota pool inside a subscription (Google AI Ultra has two), with the
/// routing policy in force for it.
struct Pool: Identifiable, Equatable {
    let id: String
    /// drain_first | default | overflow_only | standby
    let policy: String
    let why: String?
    let until: Date?
    /// The binding window's percent left.
    let left: Double?
    let resetsAt: Date?
    let pace: Pace?
    /// Every window of the pool (its 5-hour and its week), not only the binding one.
    var windows: [UsageLimit] = []

    var used: Int? { left.map { min(100, max(0, Int((100 - $0).rounded()))) } }

    /// DRAIN, SPARE or HOLD; the default policy shows nothing.
    var chip: String? {
        switch policy {
        case "drain_first":   "DRAIN"
        case "overflow_only": "SPARE"
        case "standby":       "HOLD"
        default:              nil
        }
    }

    /// "on pace", "ahead: 3.3%/h vs 0.7%/h needed", or "behind: will leave ~40%".
    func paceLine(at now: Date) -> String? {
        guard let pace, let verdict = pace.verdict else { return nil }
        switch verdict {
        case "on":
            return "on pace"
        case "over":
            guard let burn = pace.burn, let need = pace.need else { return nil }
            return String(format: "ahead: %.1f%%/h vs %.1f%%/h needed", burn, need)
        case "under":
            guard let left, let burn = pace.burn, let resetsAt else { return nil }
            let leave = max(0, left - burn * max(0, resetsAt.timeIntervalSince(now)) / 3600)
            return "behind: will leave ~\(Int(leave.rounded()))%"
        default:
            return nil
        }
    }
}

/// One subscription, as the poller last mirrored it from its main reader (or
/// read it on this Mac when that reader was down). Windows of different subscriptions are never
/// added up or averaged.
struct AccountUsage: Identifiable, Equatable {
    let id: String
    let label: String?
    let email: String?
    let plan: String?
    /// live | cached | unavailable | removed-needs-reauth
    let status: String
    let reason: String?
    let windows: [UsageLimit]
    let observedAt: Date?
    /// The 2-character badge.
    var short: String = ""
    var rank: Int?
    /// ok | stale | unreadable | signed_out | unmetered; nil on a row without the feed's v2 block.
    var fleetStatus: String?
    /// The poller's main reader, or mac-fallback.
    var source: String?
    var headline: String?
    var pools: [Pool] = []
    /// When the poller last wrote state.json; nil in frozen previews.
    var feedAt: Date?
    /// The lanes running on this subscription, by name, as hearth last saw them.
    var laneNames: [String] = []
    /// How many, when only the count came through.
    var laneCount: Int?

    /// "3 lanes: a, b, c", "2 lanes", or "no lanes".
    var lanesLine: String {
        let count = laneNames.isEmpty ? laneCount ?? 0 : laneNames.count
        guard count > 0 else { return "no lanes" }
        let head = count == 1 ? "1 lane" : "\(count) lanes"
        return laneNames.isEmpty ? head : head + ": " + laneNames.joined(separator: ", ")
    }

    /// One row per pool, each with its own windows. A row from the Mac fallback,
    /// whose pools carry no windows, takes the subscription's own.
    var poolRows: [PoolRow] {
        if isUnmetered || isSignedOut { return [] }
        let now = Date()
        func fable(_ windows: [UsageLimit]) -> UsageLimit? { windows.first { $0.modelName == "Fable" } }
        func liveWeek(_ windows: [UsageLimit]) -> UsageLimit? {
            windows.filter { $0.kind == "weekly_all" }
                .max { ($0.hasReset(at: now) ? 0 : 1, $0.percent) < ($1.hasReset(at: now) ? 0 : 1, $1.percent) }
        }
        let anyWindowed = pools.contains { !$0.windows.isEmpty }
        if pools.isEmpty {
            return [PoolRow(id: "main", chip: nil, fiveHour: window("session"), week: week, fable: fable(windows), observedAt: observedAt)]
        }
        // Every pool gets its row. A pool with its own windows uses them; the headline of a row
        // whose pools carry none (the Mac fallback) takes the subscription's own; any other pool
        // shows its binding figure in the week column, as 2.4's pool line did.
        return pools.map { pool in
            if !pool.windows.isEmpty {
                return PoolRow(id: pool.id, chip: pool.chip, fiveHour: pool.windows.first { $0.kind == "session" },
                               week: liveWeek(pool.windows), fable: fable(pool.windows), observedAt: observedAt)
            }
            if !anyWindowed && pool.id == headlinePool?.id {
                return PoolRow(id: pool.id, chip: pool.chip, fiveHour: window("session"), week: week, fable: fable(windows),
                               observedAt: observedAt)
            }
            let binding = pool.left.map { left in
                UsageLimit(kind: "weekly_all", percent: min(100, max(0, Int((100 - left).rounded()))), resetsAt: pool.resetsAt,
                           modelName: nil, exact: 100 - left)
            }
            return PoolRow(id: pool.id, chip: pool.chip, fiveHour: nil, week: binding, fable: nil, observedAt: observedAt)
        }
    }

    /// Signed out: the numbers are history, kept for reference.
    var isSignedOut: Bool { status == "removed-needs-reauth" || fleetStatus == "signed_out" }

    /// A pool with no usage window (Devin): it is either active or not.
    var isUnmetered: Bool { fleetStatus == "unmetered" }

    var name: String { label ?? email ?? id }

    var badge: String { short.isEmpty ? String(id.prefix(2)).uppercased() : short }

    func window(_ kind: String) -> UsageLimit? { windows.first { $0.kind == kind } }

    var headlinePool: Pool? { pools.first { $0.id == headline } ?? pools.first }

    var otherPools: [Pool] { pools.filter { $0.id != headlinePool?.id } }

    var week: UsageLimit? { window("weekly_all") }

    /// The worst of the week (unless it has reset) and every other pool: the one
    /// figure the row's word and its glyph both come from.
    func worstUsed(at now: Date) -> Int { min(100, max(0, Int(worstExact(at: now).rounded()))) }

    func severity(at now: Date) -> Severity { Severity(used: worstExact(at: now)) }

    private func worstExact(at now: Date) -> Double {
        ([week].compactMap { $0 }.filter { !$0.hasReset(at: now) }.map { $0.exact ?? Double($0.percent) }
         + otherPools.compactMap { $0.left.map { 100 - $0 } }).max() ?? 0
    }

    /// Three missed polls.
    static let staleAfter: TimeInterval = 15 * 60

    /// The feed's word for the row: its writer ages each reading against that
    /// reader's own limit (a Claude login within minutes, a cached reading within
    /// hours). The poller going silent for three polls turns every row stale. A
    /// row without the feed's status falls back to its own 15-minute age. An
    /// unmetered pool has no reading to age.
    func isStale(at now: Date) -> Bool {
        if isUnmetered { return false }
        if let feedAt, now.timeIntervalSince(feedAt) > Self.staleAfter { return true }
        guard let fleetStatus else { return observedAt.map { now.timeIntervalSince($0) > Self.staleAfter } ?? true }
        return fleetStatus == "stale" || fleetStatus == "unreadable"   // unreadable keeps only old figures
    }
}

/// One pool's columns: its 5-hour window, its week, its model week, its burn.
struct PoolRow: Identifiable, Equatable {
    let id: String
    let chip: String?
    let fiveHour: UsageLimit?
    let week: UsageLimit?
    let fable: UsageLimit?
    let observedAt: Date?

    /// The week's own burn. A pool's pace is measured on its binding window, which may be the
    /// 5-hour one, so it never stands in for the week's.
    var burn: Double? { week?.burn }

    var hasFigures: Bool { fiveHour != nil || week != nil || fable != nil }

    func dry(at now: Date) -> Dry {
        Dry.of([fiveHour, week, fable].compactMap { $0 }, observedAt: observedAt, at: now)
    }
}

/// Follows ~/.local/state/perch-usage/state.json, which the perch-usage poller
/// writes every 300 s from one reading of every subscription. Perch
/// makes no network call and reads no credential.
@Observable
final class LimitsMonitor {

    /// Every subscription, in the feed's rank order, and which one the poller
    /// names the default.
    private(set) var accounts: [AccountUsage] = []
    private(set) var account: String?
    /// The poller's main reader, or mac-fallback while that reading is missing or stale.
    private(set) var source: String?

    /// The subscription the menu bar title follows, as chosen in the panel.
    /// nil follows the poller's default.
    private(set) var menuBarAccount: String? = UserDefaults.standard.string(forKey: LimitsMonitor.menuBarAccountKey)
    private static let menuBarAccountKey = "menuBarAccount"
    @ObservationIgnored private var accountsStamp: Date?

    init() {
        #if DEBUG
        // The switch probe runs the real app on a golden fixture, never the live feed.
        if let name = ProcessInfo.processInfo.environment["PERCH_FIXTURE"] {
            let feed = Self.fixture(name)
            (accounts, account, source) = (feed.accounts, feed.account, feed.source)
            fixed = true
            return
        }
        #endif
        reloadAccountsIfChanged()
    }

    @ObservationIgnored private var fixed = false

    #if DEBUG
    /// Seeded and inert, for the preview harness and the launch check.
    init(frozen accounts: [AccountUsage], account: String? = nil, menuBarAccount: String? = nil,
         source: String? = "remote") {
        self.accounts = accounts
        self.account = account
        self.menuBarAccount = menuBarAccount
        self.source = source
    }
    #endif

    // MARK: - Menu bar

    /// Awake while the chosen subscription has a live reading.
    var owlAwake: Bool { selectedAccount?.status == "live" }

    /// Alert: the chosen subscription is missing, stale, or dry. A signed-out or
    /// unmetered choice is a known state, not a failure.
    var owlAlert: Bool {
        guard !accounts.isEmpty else { return false }
        guard let picked = selectedAccount else { return true }
        if picked.isSignedOut || picked.isUnmetered { return false }
        return picked.isStale(at: Date()) || picked.severity(at: Date()) == .dry
    }

    /// nil while there is no current week to show.
    func menuBarReading(at now: Date = Date()) -> MenuBarReading? {
        guard let picked = selectedAccount, !picked.isSignedOut, let week = picked.week, !week.hasReset(at: now)
        else { return nil }
        return MenuBarReading(account: menuBarAccountID, percent: week.percent, severity: week.severity.rawValue)
    }

    var menuBarTitle: String { menuBarTitle(at: Date()) }

    /// The chosen subscription's week, percent used, with its state in words when
    /// it is not normal ("93% dry"). A signed-out or stale choice says so. A
    /// choice missing from the feed follows the first row, and the panel's mark
    /// moves with it.
    func menuBarTitle(at now: Date) -> String {
        guard !accounts.isEmpty else { return "Usage …" }
        guard let picked = selectedAccount else { return "Usage …" }
        if picked.isSignedOut { return "Signed out" }
        if picked.isUnmetered { return "Active" }
        guard let week = picked.week else { return "Usage unavailable" }

        let stale = picked.isStale(at: now) ? " · stale" : ""
        if week.hasReset(at: now) { return "Reset" + stale }
        let word = week.severity.word(used: week.percent).map { " " + $0 } ?? ""
        return "\(week.percent)%" + word + stale
    }

    // MARK: - Accounts

    private static let accountsPath = ("~/.local/state/perch-usage/state.json" as NSString).expandingTildeInPath

    static func readAccounts() -> Feed {
        FileManager.default.contents(atPath: accountsPath).map { parseAccounts($0) } ?? Feed()
    }

    /// The pinned row, else the poller's default; when the feed has neither (a row
    /// disabled at the source), the first row by rank. The pin is kept, so the row
    /// takes the menu bar back when it returns.
    var menuBarAccountID: String? {
        let wanted = menuBarAccount ?? account
        return accounts.contains { $0.id == wanted } ? wanted : accounts.first?.id
    }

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
        guard !fixed else { return }
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Self.accountsPath))?[.modificationDate] as? Date
        guard stamp != accountsStamp else { return }
        let read = Self.readAccounts()
        guard stamp == nil || !read.accounts.isEmpty else { return }
        accountsStamp = stamp
        (account, source) = (read.account, read.source)
        accounts = read.accounts.map { var row = $0; row.feedAt = stamp; return row }
    }

    struct Feed {
        var account: String?
        var source: String?
        var accounts: [AccountUsage] = []
    }

    /// Missing or malformed pieces drop out rather than failing the file: an
    /// unavailable subscription has no windows at all, and that is a state to
    /// show. Rows keep the feed's rank order. `shift` moves every date, so the
    /// fixed-clock fixtures read as current.
    static func parseAccounts(_ data: Data, shift: TimeInterval = 0) -> Feed {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["accounts"] as? [String: [String: Any]] else { return Feed() }

        func when(_ value: Any?) -> Date? { date(value)?.addingTimeInterval(shift) }
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        func window(_ kind: String, _ value: Any?, model: String? = nil) -> UsageLimit? {
            guard let value = value as? [String: Any], let used = number(value["usage_percent"]) else { return nil }
            return UsageLimit(kind: kind, percent: min(max(Int(used.rounded()), 0), 100),
                              resetsAt: when(value["resets_at"]), modelName: model, exact: used)
        }

        // hearth's names first; a count alone when only that came through; else this Mac's manifest.
        func laneNames(_ entry: [String: Any]) -> [String] {
            if let names = entry["hearth_lane_names"] as? [String], !names.isEmpty { return names }
            if ((entry["hearth_lanes"] as? NSNumber)?.intValue ?? 0) > 0 { return [] }
            return entry["lanes"] as? [String] ?? []
        }

        let accounts = raw.map { id, entry -> AccountUsage in
            let v2 = entry["v2"] as? [String: Any] ?? [:]
            let models = (entry["models"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }
                .compactMap { window("weekly_scoped", $0.value, model: $0.key.capitalized) }
            let pools = (v2["pools"] as? [[String: Any]] ?? []).map { p -> Pool in
                let binding = p["binding"] as? [String: Any]
                let pace = p["pace"] as? [String: Any]
                return Pool(id: p["pool"] as? String ?? "main", policy: p["policy"] as? String ?? "default",
                            why: p["policy_why"] as? String, until: when(p["policy_until"]),
                            left: number(binding?["left"]), resetsAt: when(binding?["resets_at"]),
                            pace: pace.map { Pace(need: number($0["need_per_hour"]), burn: number($0["burn_per_hour"]),
                                                  verdict: $0["verdict"] as? String) },
                            windows: (p["windows"] as? [[String: Any]] ?? []).compactMap { w in
                                guard let left = number(w["left"]) else { return nil }
                                let id = w["id"] as? String ?? ""
                                let model = id.hasPrefix("model:") ? String(id.dropFirst(6)).capitalized : nil
                                let kind = model != nil ? "weekly_scoped" : w["kind"] as? String == "5h" ? "session" : "weekly_all"
                                return UsageLimit(kind: kind, percent: min(max(Int((100 - left).rounded()), 0), 100),
                                                  resetsAt: when(w["resets_at"]), modelName: model, exact: 100 - left,
                                                  burn: number(w["burn_per_hour"]))
                            })
            }
            return AccountUsage(
                id: id,
                label: entry["label"] as? String,
                email: entry["email"] as? String,
                plan: (entry["plan"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                status: entry["status"] as? String ?? "unavailable",
                reason: entry["reason"] as? String,
                windows: [window("weekly_all", entry["weekly"]), window("session", entry["session"])].compactMap { $0 }
                    + models,
                observedAt: when(entry["observed_at"]),
                short: v2["short"] as? String ?? "",
                rank: (v2["rank"] as? NSNumber)?.intValue,
                fleetStatus: v2["status"] as? String,
                source: entry["source"] as? String,
                headline: v2["headline"] as? String,
                pools: pools,
                laneNames: laneNames(entry),
                laneCount: (entry["hearth_lanes"] as? NSNumber)?.intValue
            )
        }
        return Feed(account: root["account"] as? String, source: root["source"] as? String,
                    accounts: accounts.sorted { ($0.rank ?? .max, $0.id) < ($1.rank ?? .max, $1.id) })
    }

    /// The writer emits timestamps with and without fractional seconds.
    private static func date(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        return ISO8601DateFormatter.usage.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }

    #if DEBUG
    /// The feed's golden fixtures, as the poller maps them, made current.
    static func fixture(_ name: String, now: Date = Date()) -> Feed {
        parseAccounts(Data((Fixtures.states[name] ?? "").utf8), shift: now.timeIntervalSince1970 - Fixtures.clock)
    }

    /// Pins the rules that decide what the menu bar and the cards say.
    static func selfCheck() {
        // Every golden fixture: N rows, in rank order, each with its badge.
        for (name, n) in [("N1", 1), ("N2", 2), ("N3", 3), ("N4", 4), ("N6", 6), ("N7", 7), ("N9", 9)] {
            let feed = fixture(name)
            assert(feed.accounts.count == n, "\(name): \(feed.accounts.count) rows")
            let ranks = feed.accounts.compactMap(\.rank)
            assert(ranks.count == n && ranks == ranks.sorted(), "\(name): ranks \(ranks)")
            assert(feed.accounts.allSatisfy { $0.short.count == 2 && !$0.pools.isEmpty }, "\(name): badge or pools missing")
            assert(feed.source != "mac-fallback" && feed.accounts.filter { $0.fleetStatus == "ok" }.allSatisfy { !$0.isStale(at: Date()) },
                   "\(name): a fresh row reads stale")
        }

        // The table: every pool is a row, whatever carries windows; Fable by name; dry in from the burn.
        do {
            var ag = fixture("N4").accounts.first { $0.pools.count > 1 }!
            assert(ag.poolRows.count == ag.pools.count, "a row per pool")
            ag.pools[1].windows = []
            let rows = ag.poolRows
            assert(rows.count == 2 && rows[1].week?.percent == ag.pools[1].used, "a windowless pool keeps its row and its figure")
            let t0 = Date()
            let week = UsageLimit(kind: "weekly_all", percent: 95, resetsAt: t0.addingTimeInterval(26 * 3600), modelName: nil,
                                  exact: 95, burn: 1.0)
            if case let .at(date, window, _) = Dry.of([week], observedAt: t0, at: t0) {
                assert(abs(date.timeIntervalSince(t0) - 5 * 3600) < 1 && window == "Week", "5 left at 1%/h is 5h")
            } else { assertionFailure("95% at 1%/h dries before a 26h reset") }
            let lasting = UsageLimit(kind: "weekly_all", percent: 95, resetsAt: t0.addingTimeInterval(3 * 3600), modelName: nil,
                                     exact: 95, burn: 1.0)
            assert(Dry.of([lasting], observedAt: t0, at: t0) == .lasts, "a reset before the dry date lasts")
            let spent = UsageLimit(kind: "weekly_all", percent: 100, resetsAt: t0.addingTimeInterval(3 * 3600), modelName: nil,
                                   exact: 100, burn: 1.0)
            assert(Dry.of([lasting, spent], observedAt: t0, at: t0) == .spent(window: "Week"), "spent beats lasting")
            var idle = week; idle.burn = 0
            assert(Dry.of([idle], observedAt: t0, at: t0) == .idle && Dry.of([], observedAt: t0, at: t0) == .unknown)
            let unmeasured = UsageLimit(kind: "weekly_scoped", percent: 95, resetsAt: nil, modelName: "Fable", exact: 95)
            assert(Dry.of([lasting, unmeasured], observedAt: t0, at: t0) == .unknown, "a window without burn never lasts")
            assert(Dry.duration(4 * 3600 + 35 * 60) == "4h 35m" && Dry.duration(20) == "now" && Dry.duration(26 * 3600) == "1d 2h")
        }

        // An unmetered pool says Active, never "Usage unavailable" or a percent.
        let today = fixture("N4")
        let unmetered = today.accounts.first { $0.isUnmetered }!
        assert(unmetered.week == nil && !unmetered.isStale(at: Date()))
        let pinned = LimitsMonitor(frozen: today.accounts, account: today.account, menuBarAccount: unmetered.id)
        assert(pinned.menuBarTitle == "Active" && !pinned.owlAlert, "got '\(pinned.menuBarTitle)'")

        // A two-pool row: the headline pool's week leads, the other pool rides along with its own policy.
        let twoPool = today.accounts.first { $0.pools.count > 1 }!
        assert(twoPool.otherPools.count == 1 && twoPool.otherPools[0].chip == "SPARE" && twoPool.week != nil)
        assert(twoPool.otherPools[0].windows.map(\.title) == ["5-hour", "Week"], "the other pool's windows: \(twoPool.otherPools[0].windows.map(\.title))")

        // The word and the glyph come from one reading: a week already reset never says limit beside a low ring.
        let resetWeek = AccountUsage(id: "x", label: nil, email: nil, plan: nil, status: "live", reason: nil,
            windows: [UsageLimit(kind: "weekly_all", percent: 100, resetsAt: Date().addingTimeInterval(-60), modelName: nil)],
            observedAt: Date(), fleetStatus: "ok", headline: "main",
            pools: [Pool(id: "main", policy: "default", why: nil, until: nil, left: 0, resetsAt: nil, pace: nil),
                    Pool(id: "spare", policy: "default", why: nil, until: nil, left: 25, resetsAt: nil, pace: nil)])
        assert(resetWeek.worstUsed(at: Date()) == 75 && resetWeek.severity(at: Date()) == .low)

        // Staleness is the feed's word, per row: a cached reading an hour old is ok under its reader's 6 h limit,
        // and a spent pool still says so when another pool heads the row.
        let dryFeed = fixture("ag-dry")
        let spent = dryFeed.accounts.first { $0.pools.count > 1 }!
        assert(spent.fleetStatus == "ok" && !spent.isStale(at: Date()), "an ok row an hour old reads stale")
        assert(spent.headline != spent.pools.first?.id && spent.severity(at: Date()) == .dry)
        let onSpent = LimitsMonitor(frozen: dryFeed.accounts, account: dryFeed.account, menuBarAccount: spent.id)
        assert(!onSpent.menuBarTitle.contains("stale") && onSpent.owlAlert, "got '\(onSpent.menuBarTitle)'")
        // A row the writer could not read (past its grace) keeps old figures: they read stale, never current.
        var unread = spent
        unread.fleetStatus = "unreadable"
        assert(unread.isStale(at: Date()), "an unreadable row's old figure reads as current")
        // A poller that stopped writing for three polls turns every metered row stale.
        var silent = spent
        silent.feedAt = Date().addingTimeInterval(-16 * 60)
        assert(silent.isStale(at: Date()))

        // The default login disabled, or a pinned row gone: the menu bar follows the first row, never "not found".
        for (def, pin) in [("gone", nil), (today.account, "gone")] as [(String?, String?)] {
            let m = LimitsMonitor(frozen: today.accounts, account: def, menuBarAccount: pin)
            assert(m.selectedAccount?.id == today.accounts.first?.id && m.menuBarAccountID == today.accounts.first?.id,
                   "default \(def ?? "nil"), pin \(pin ?? "nil"): \(m.menuBarTitle)")
        }

        // A stale reading is said, not hidden.
        let stale = fixture("stale")
        assert(stale.accounts.filter { $0.week != nil }.allSatisfy { $0.isStale(at: Date()) && $0.status == "cached" })

        // Severity: the bands, the words and the glyphs.
        assert([0, 69, 70, 89, 90, 100].map { Severity(used: $0) } == [.normal, .normal, .low, .low, .dry, .dry])
        // Banded before rounding, as the feed and the phone band: 89.6 used is low, though it reads 90%.
        let edge = Data(#"{"accounts":{"a":{"weekly":{"usage_percent":89.6},"v2":{"headline":"main","pools":[{"pool":"main","binding":{"left":10.4}},{"pool":"side","binding":{"left":10.4}}]}}}}"#.utf8)
        let edgeRow = LimitsMonitor.parseAccounts(edge).accounts[0]
        assert(edgeRow.week?.percent == 90 && edgeRow.week?.severity == .low && edgeRow.severity(at: Date()) == .low,
               "89.6 used must band low")
        assert(Severity.dry.word(used: 100) == "limit" && Severity.dry.word(used: 93) == "dry"
               && Severity.low.word(used: 75) == "low" && Severity.normal.word(used: 10) == nil)
        assert(Severity.normal.symbol == nil && Severity.low.symbol != nil && Severity.dry.symbol != nil)

        // Both units, and the zero one dropped.
        let cases: [(TimeInterval, String)] = [
            (30, "now"), (840, "14m"), (8040, "2h 14m"), (7200, "2h"),
            (277_200, "3d 5h"), (259_200, "3d"),
        ]
        for (seconds, expected) in cases {
            let limit = UsageLimit(kind: "weekly_all", percent: 1, resetsAt: Date().addingTimeInterval(seconds), modelName: nil)
            assert(limit.countdown() == expected, "\(seconds)s gave '\(limit.countdown())', want '\(expected)'")
        }

        // Injected clock: a window that reset a minute ago is passed, not "1m".
        let reset = ISO8601DateFormatter().date(from: "2026-10-09T15:39:00Z")!
        let expiring = UsageLimit(kind: "weekly_all", percent: 4, resetsAt: reset, modelName: nil)
        assert(!expiring.hasReset(at: reset.addingTimeInterval(-60)) && expiring.countdown(from: reset.addingTimeInterval(-60)) == "1m")
        assert(expiring.hasReset(at: reset), "a reset at exactly now is passed")

        // Pace lines.
        let resets = Date().addingTimeInterval(10 * 3600)
        func pool(_ verdict: String, burn: Double) -> Pool {
            Pool(id: "main", policy: "default", why: nil, until: nil, left: 50, resetsAt: resets,
                 pace: Pace(need: 5, burn: burn, verdict: verdict))
        }
        assert(pool("on", burn: 5).paceLine(at: Date()) == "on pace")
        assert(pool("over", burn: 9).paceLine(at: Date()) == "ahead: 9.0%/h vs 5.0%/h needed")
        assert(pool("under", burn: 1).paceLine(at: Date()) == "behind: will leave ~40%")

        // Rows from a hand-written state.json: rank order, both timestamp shapes,
        // Fable kept, a null session dropped, plan as given, garbage empty.
        let state = """
        {"account":"acct2","source":"mac-fallback","accounts":{
          "acct1":{"status":"removed-needs-reauth","plan":"Ultra","session":null,"v2":{"short":"A1","rank":2,"status":"signed_out"},
                   "weekly":{"usage_percent":99,"resets_at":"2026-10-09T15:39:00+00:00"},"observed_at":"2026-10-09T15:05:48+00:00"},
          "acct2":{"status":"live","plan":"Ultra","label":"Second account","v2":{"short":"A2","rank":1,"status":"ok"},
                   "weekly":{"usage_percent":93.4,"resets_at":"2026-10-12T02:00:00+00:00"},"models":{"fable":{"usage_percent":1,"resets_at":null}},
                   "observed_at":"2026-10-09T15:40:51.3+00:00"}}}
        """
        let feed = parseAccounts(Data(state.utf8))
        assert(feed.account == "acct2" && feed.source == "mac-fallback" && feed.accounts.map(\.id) == ["acct2", "acct1"])
        assert(feed.accounts.allSatisfy { $0.observedAt != nil }, "observed_at failed to decode")
        assert(feed.accounts[0].windows.map(\.title) == ["Week", "Fable week"], "got \(feed.accounts[0].windows.map(\.title))")
        assert(feed.accounts[1].isSignedOut)
        assert(parseAccounts(Data("garbage".utf8)).accounts.isEmpty)

        // Title and card from one row, the state in words. A poller silent for three polls says stale beside the word.
        let at = ISO8601DateFormatter().date(from: "2026-10-09T15:42:00Z")!
        let rows = LimitsMonitor(frozen: feed.accounts.map { var r = $0; r.feedAt = at; return r }, account: "acct2")
        assert(rows.menuBarTitle(at: at) == "93% dry", "got '\(rows.menuBarTitle(at: at))'")
        assert(rows.menuBarTitle(at: at.addingTimeInterval(16 * 60)) == "93% dry · stale")
        assert(rows.owlAlert, "a dry, stale choice alarms")
        let main = LimitsMonitor(frozen: feed.accounts, account: "acct2", menuBarAccount: "acct1")
        assert(main.menuBarTitle(at: at) == "Signed out" && !main.owlAwake && !main.owlAlert)
        let gone = LimitsMonitor(frozen: feed.accounts, account: "acct2", menuBarAccount: "acct9")
        assert(gone.menuBarAccountID == "acct2" && gone.menuBarTitle(at: at) == "93% dry", "a missing pick follows the first row")
        assert(LimitsMonitor(frozen: []).menuBarTitle == "Usage …")

        // The owl's cue: the picked account's own week, and nothing once it is signed out.
        assert(main.menuBarReading(at: at) == nil)
        assert(rows.menuBarReading(at: at) == MenuBarReading(account: "acct2", percent: 93, severity: "dry"))
        let (calm, warm) = (MenuBarReading(account: "a", percent: 40, severity: "normal"),
                            MenuBarReading(account: "a", percent: 71, severity: "low"))
        assert(OwlRepertoire.reaction(from: calm, to: calm) == nil)
        assert(OwlRepertoire.reaction(from: calm, to: warm)?.name == "double take")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "a", percent: 72, severity: "low"))?.name == "notice the number")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "a", percent: 0, severity: "normal"))?.name == "cheer")
        assert(OwlRepertoire.reaction(from: warm, to: MenuBarReading(account: "b", percent: 0, severity: "normal")) == nil,
               "another account's number is not this one's week rolling over")
    }
    #endif
}

extension ISO8601DateFormatter {
    static let usage: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
