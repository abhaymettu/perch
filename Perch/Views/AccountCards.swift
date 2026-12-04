import SwiftUI

/// Every subscription in the feed's rank order, every pool on its own row, every
/// figure in a column: the 5-hour window, the week, the Fable week, burn and the
/// time to dry, each with its reset under it, and the lanes the subscription
/// holds. Nothing opens, collapses or scrolls; one click on a subscription puts
/// it in the menu bar. Windows of different subscriptions are never summed.
struct AccountCards: View {
    let monitor: LimitsMonitor
    let now: Date

    var body: some View {
        VStack(spacing: 0) {
            TableHeader()
            ForEach(monitor.accounts) { account in
                let drives = account.id == monitor.menuBarAccountID
                if account.id != monitor.accounts.first?.id {
                    PerchHairline().padding(.horizontal, Column.inset).opacity(0.7)
                }
                Button { monitor.chooseMenuBarAccount(account.id) } label: {
                    // Up to five subscriptions, lane names wrap to two lines; past that one line each,
                    // count first, so nine still fit without a scroll.
                    SubscriptionBlock(account: account, drivesMenuBar: drives, now: now,
                                      footLines: monitor.accounts.count > 5 ? 1 : 2)
                }
                .buttonStyle(PanelRowButtonStyle(id: "account.\(account.id)", group: "accounts", lens: 10, compact: true))
                .accessibilityAddTraits(drives ? .isSelected : [])
                .accessibilityHint("Shows this subscription in the menu bar")
            }
        }
    }
}

// MARK: - Columns

/// One set of widths for the header and every row, so a figure reads down its column.
enum Column {
    static let pool: CGFloat = 124
    static let fiveHour: CGFloat = 54
    static let week: CGFloat = 66
    static let fable: CGFloat = 58
    static let burn: CGFloat = 42
    static let dry: CGFloat = 60
    static let gap: CGFloat = 6
    /// The row button's own inset on each side.
    static let inset: CGFloat = 10
    static var figures: CGFloat { fiveHour + week + fable + burn + dry + 4 * gap }
}

private struct TableHeader: View {
    var body: some View {
        HStack(spacing: Column.gap) {
            label("Subscription", Column.pool, .leading)
            label("5-hour", Column.fiveHour, .leading)
            label("Week", Column.week, .leading)
            label("Fable week", Column.fable, .leading)
            label("Burn", Column.burn, .trailing)
            label("Dry in", Column.dry, .trailing)
        }
        .padding(.horizontal, Column.inset)
        .padding(.top, 2)
        .padding(.bottom, 1)
        .accessibilityHidden(true)
    }

    private func label(_ text: String, _ width: CGFloat, _ alignment: Alignment) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Color.inkFaint)
            .lineLimit(1)
            .frame(width: width, alignment: alignment)
    }
}

// MARK: - A subscription

/// What a subscription says about itself beyond its numbers, most urgent first:
/// signed out, no reading, stale, then how full it is. Words and a glyph every time.
struct RowState: Equatable {
    let word: String
    let symbol: String
    let color: Color
    /// A stale reading that is also low or dry keeps its severity word and glyph; the staleness rides beside it.
    var stale = false

    static func of(_ account: AccountUsage, at now: Date) -> RowState? {
        if account.isSignedOut { return RowState(word: "signed out", symbol: "person.crop.circle.badge.xmark", color: .inkMuted) }
        if account.isUnmetered { return nil }
        if account.week == nil && account.otherPools.allSatisfy({ $0.used == nil }) && account.poolRows.allSatisfy({ $0.week == nil }) {
            return RowState(word: "no reading", symbol: "questionmark.circle", color: .inkMuted)
        }
        let stale = account.isStale(at: now)
        let severity = account.severity(at: now)
        if let symbol = severity.symbol {
            return RowState(word: severity.word(used: account.worstUsed(at: now)) ?? severity.rawValue, symbol: symbol,
                            color: severity.color, stale: stale)
        }
        return stale ? RowState(word: "stale", symbol: "clock", color: .inkMuted, stale: true) : nil
    }

    /// Staleness said beside a severity word ("dry" plus "stale"), never instead of it.
    var alsoStale: Bool { stale && word != "stale" }
}

private struct SubscriptionBlock: View {
    let account: AccountUsage
    let drivesMenuBar: Bool
    let now: Date
    var footLines = 2

    var body: some View {
        let rows = account.poolRows
        let muted = account.status != "live" && !account.isUnmetered
        VStack(alignment: .leading, spacing: 2) {
            if rows.count > 1 {
                // A subscription with several pools: its name once, then each pool as an equal row.
                HStack(spacing: 6) {
                    identity(width: nil)
                    Spacer(minLength: 0)
                }
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: Column.gap) {
                        HStack(spacing: 4) {
                            Text(row.id)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.ink)
                            if let chip = row.chip { PolicyChip(text: chip) }
                        }
                        .padding(.leading, 15)
                        .frame(width: Column.pool, alignment: .leading)
                        Figures(row: row, now: now, muted: muted)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: Column.gap) {
                    identity(width: Column.pool)
                    if account.isSignedOut {
                        spanning("Signed out: its numbers are history")
                    } else if account.isUnmetered {
                        spanning("Active, no usage window")
                    } else if let row = rows.first, row.hasFigures {
                        Figures(row: row, now: now, muted: muted)
                    } else {
                        spanning(account.reason ?? "No numbers yet")
                    }
                }
            }
            Text(footline)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.inkMuted)
                .lineLimit(footLines)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 15)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(account.name)
        .accessibilityValue(accessibilityValue)
    }

    /// Mark, name and badge on the first line; the policy and the state in words under it.
    private func identity(width: CGFloat?) -> some View {
        let state = RowState.of(account, at: now)
        let single = account.poolRows.count <= 1
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                MenuBarMark(on: drivesMenuBar)
                Text(account.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(account.isSignedOut ? Color.inkMuted : Color.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Badge(text: account.badge)
                if !single, let state { StateWord(state: state, age: age) }
            }
            if single {
                HStack(spacing: 5) {
                    if let chip = account.headlinePool?.chip { PolicyChip(text: chip) }
                    if let state {
                        StateWord(state: state, age: age)
                    } else if account.isUnmetered {
                        Text("active").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Color.inkMuted)
                    }
                }
                .padding(.leading, 15)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private func spanning(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.inkMuted)
            .lineLimit(2)
            .frame(width: Column.figures, alignment: .leading)
            .padding(.top, 1)
    }

    /// Which subscription titles the menu bar, how long a policy holds, and the lanes it carries.
    private var footline: String {
        var parts: [String] = []
        if drivesMenuBar { parts.append("in menu bar") }
        if RowState.of(account, at: now)?.stale == true { parts.append("read \(age) ago") }
        if let pool = account.headlinePool, pool.chip != nil, let until = pool.until, until > now {
            parts.append("\(pool.chip!.lowercased()) until \(Self.until.string(from: until))")
        }
        parts.append(account.lanesLine)
        return parts.joined(separator: " · ")
    }

    private var age: String {
        guard let observedAt = account.observedAt else { return "never read" }
        let minutes = max(0, Int(now.timeIntervalSince(observedAt)) / 60)
        return switch minutes {
        case ..<60:   "\(minutes)m"
        case ..<1440: "\(minutes / 60)h"
        default:      "\(minutes / 1440)d"
        }
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if let state = RowState.of(account, at: now) { parts.append(state.alsoStale ? "\(state.word), stale" : state.word) }
        if let chip = account.headlinePool?.chip { parts.append(chip.lowercased()) }
        if let reason = account.reason, !account.poolRows.contains(where: \.hasFigures) { parts.append(reason) }
        if account.isUnmetered { parts.append("active, no usage window") }
        for row in account.poolRows where row.hasFigures {
            let name = account.poolRows.count > 1 ? "\(row.id): " : ""
            let windows = [row.fiveHour, row.week, row.fable].compactMap { $0 }
                .map { "\($0.title) \($0.hasReset(at: now) ? "reset" : "\($0.percent) percent" + ($0.exactReset.map { ", \($0.lowercased())" } ?? ""))" }
            let burn = row.burn.map { String(format: ", burn %.1f percent per hour", $0) } ?? ""
            let chip = account.poolRows.count > 1 ? row.chip.map { ", \($0.lowercased())" } ?? "" : ""
            parts.append(name + windows.joined(separator: ", ") + burn + ", " + row.dry(at: now).spoken + chip)
        }
        parts.append(footline)
        return parts.joined(separator: "; ")
    }

    static let until: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE h:mm a"
        return formatter
    }()
}

/// The state word with its glyph: "▲ dry", "◐ low", "stale 20m".
private struct StateWord: View {
    let state: RowState
    let age: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: state.symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(state.color)
            Text(state.alsoStale ? "\(state.word) · stale" : state.word)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - The figures of one pool

private struct Figures: View {
    let row: PoolRow
    let now: Date
    let muted: Bool

    var body: some View {
        let dry = row.dry(at: now)
        HStack(alignment: .top, spacing: Column.gap) {
            WindowCell(limit: row.fiveHour, now: now, muted: muted, width: Column.fiveHour, idleWord: "idle")
            WindowCell(limit: row.week, now: now, muted: muted, width: Column.week, idleWord: "n/a")
            WindowCell(limit: row.fable, now: now, muted: muted, width: Column.fable, idleWord: "n/a")
            Text(row.burn.map { String(format: $0 >= 10 ? "%.0f%%/h" : "%.1f%%/h", $0) } ?? "n/a")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(row.burn == nil ? Color.inkFaint : Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: Column.burn, alignment: .trailing)
            DryCell(dry: dry, muted: muted)
                .frame(width: Column.dry, alignment: .trailing)
        }
    }
}

/// Percent and its glyph, the meter, and when the window resets.
private struct WindowCell: View {
    let limit: UsageLimit?
    let now: Date
    let muted: Bool
    let width: CGFloat
    let idleWord: String

    var body: some View {
        let passed = limit?.hasReset(at: now) ?? false
        let severity: Severity? = (limit == nil || passed || muted) ? nil : limit!.severity
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                if let limit, !passed {
                    Text("\(limit.percent)%")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(muted ? Color.inkMuted : Color.ink)
                    if let symbol = severity?.symbol {
                        Image(systemName: (limit.exact ?? Double(limit.percent)) >= 100 ? "square.fill" : symbol)
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(severity?.color ?? Color.inkMuted)
                    }
                } else {
                    Text(passed ? "reset" : limit == nil ? idleWord : "")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.inkFaint)
                }
            }
            .frame(height: 13)
            // A window the pool does not have draws no track: nothing to fill.
            UsageMeter(fraction: passed ? 0 : Double(limit?.percent ?? 0) / 100, severity: severity, height: 4)
                .frame(width: width - 6)
                .opacity(limit == nil ? 0 : 1)
            Text(limit.flatMap { passed ? nil : $0.resetClock(from: now) } ?? " ")
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(Color.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// The answer to "how long have I got": the heaviest figure in the row when a
/// window runs dry before it resets.
private struct DryCell: View {
    let dry: Dry
    let muted: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 3) {
                if let symbol = dry.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(muted ? Color.inkMuted : dry.color)
                }
                Text(dry.text)
                    .font(.system(size: 12, weight: dry.urgent ? .bold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(dry.urgent && !muted ? Color.ink : Color.inkMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(height: 15)
            if let window = dry.window {
                Text(window)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.inkMuted)
            }
        }
    }
}

// MARK: - Pieces

/// The 2-character badge.
private struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.inkMuted)
            .frame(width: 22, height: 14)
            .overlay {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(Color.inkFaint.opacity(0.6), lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

/// A policy chip: DRAIN, SPARE or HOLD.
private struct PolicyChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(Color.inkMuted)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(Color.meterTrack, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .fixedSize()
    }
}

/// Filled when this subscription titles the menu bar, an empty ring otherwise;
/// the footline says "in menu bar" in words, so it reads without colour.
private struct MenuBarMark: View {
    let on: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.inkFaint.opacity(on ? 0 : 0.7), lineWidth: 1)
            if on {
                Circle().fill(Color.markAccent)
                Circle().fill(Color.panelBase).frame(width: 3, height: 3)
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

struct UsageMeter: View {
    let fraction: Double
    /// nil draws the muted fill of a reading that is not live.
    let severity: Severity?
    let height: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = max(fraction > 0 ? height : 0, proxy.size.width * CGFloat(min(1, max(0, fraction))))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.meterTrack)
                Capsule()
                    .fill(severity?.color ?? Color.inkFaint.opacity(0.6))
                    .overlay {
                        if severity == .dry {
                            Capsule().strokeBorder(Color.sevDryOutline, lineWidth: 1)
                        }
                    }
                    .frame(width: width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Dry in

/// When a pool runs out: spent now, dry before a window resets, lasts to every
/// reset, or not being spent at all.
enum Dry: Equatable {
    case spent(window: String)
    case at(Date, window: String, from: Date)
    case lasts
    case idle
    case unknown

    var text: String {
        switch self {
        case .spent:                  "spent"
        case let .at(date, _, now):   Self.duration(date.timeIntervalSince(now))
        case .lasts:                  "lasts"
        case .idle:                   "no burn"
        case .unknown:                "n/a"
        }
    }

    /// The window that runs out, when it is not the week.
    var window: String? {
        switch self {
        case let .spent(window), let .at(_, window, _): window == "Week" ? nil : window.lowercased()
        default: nil
        }
    }

    var urgent: Bool {
        switch self {
        case .spent, .at: true
        default: false
        }
    }

    /// A filled square for spent, a triangle for running dry before its reset.
    var symbol: String? {
        switch self {
        case .spent: "square.fill"
        case .at:    "triangle.fill"
        default:     nil
        }
    }

    var color: Color { urgent ? .sevDry : .inkMuted }

    var spoken: String {
        switch self {
        case let .spent(window):          "\(window) spent"
        case let .at(date, window, now):  "\(window) dry in \(Self.duration(date.timeIntervalSince(now)))"
        case .lasts:                      "lasts to reset"
        case .idle:                       "no burn"
        case .unknown:                    "no burn rate"
        }
    }

    /// "40m", "4h 35m", "2d 3h".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds.rounded()) / 60)
        switch minutes {
        case ..<1:    return "now"
        case ..<60:   return "\(minutes)m"
        case ..<1440: return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
        default:      return minutes % 1440 / 60 == 0 ? "\(minutes / 1440)d" : "\(minutes / 1440)d \(minutes % 1440 / 60)h"
        }
    }

    /// Spent beats running dry beats lasting. A window dries at its burn from
    /// the moment it was read; one that would last to its reset does not count.
    static func of(_ windows: [UsageLimit], observedAt: Date?, at now: Date) -> Dry {
        let open = windows.filter { !$0.hasReset(at: now) }
        if let spent = open.first(where: { ($0.exact ?? Double($0.percent)) >= 100 }) { return .spent(window: spent.title) }
        let read = observedAt ?? now
        let drying = open.compactMap { w -> (Date, String)? in
            guard let burn = w.burn, burn > 0 else { return nil }
            let left = 100 - (w.exact ?? Double(w.percent))
            let date = read.addingTimeInterval(left / burn * 3600)
            if let reset = w.resetsAt, date >= reset { return nil }
            return (max(date, now), w.title)
        }
        if let first = drying.min(by: { $0.0 < $1.0 }) { return .at(first.0, window: first.1, from: now) }
        // "lasts" and "no burn" are claims about every window shown: one without a burn reading makes it unknown.
        if open.isEmpty || open.contains(where: { $0.burn == nil }) { return .unknown }
        return open.contains { ($0.burn ?? 0) > 0 } ? .lasts : .idle
    }
}

extension UsageLimit {
    /// When the window resets, to the minute, for VoiceOver.
    var exactReset: String? { resetsAt.map { UsageLimit.exactFormat.string(from: $0) } }

    /// "8:40 PM" today, "Sat 8 PM" within the week, "Dec 14" past it.
    func resetClock(from now: Date) -> String? {
        guard let resetsAt else { return nil }
        let calendar = Calendar.current
        let onHour = calendar.component(.minute, from: resetsAt) == 0
        let formatter: DateFormatter
        if calendar.isDate(resetsAt, inSameDayAs: now) {
            formatter = onHour ? Self.clock[0] : Self.clock[1]
        } else if resetsAt.timeIntervalSince(now) < 6 * 86400 {
            formatter = onHour ? Self.clock[2] : Self.clock[3]
        } else {
            formatter = Self.clock[4]
        }
        return formatter.string(from: resetsAt)
    }

    private static let clock: [DateFormatter] = ["h a", "h:mm a", "EEE h a", "EEE h:mm a", "MMM d"].map { format in
        let formatter = DateFormatter()
        formatter.dateFormat = format
        return formatter
    }

    static let exactFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "'Resets' EEE MMM d, h:mm a"
        return formatter
    }()
}
