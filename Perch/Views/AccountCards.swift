import SwiftUI

/// Every subscription in the feed's rank order, each on its own clocks;
/// nothing is summed across them. One to three get full cards, where a click
/// picks the menu bar's subscription. Four or more get 34 pt rows in a list
/// capped at 360 pt. A click selects the subscription and expands its details.
struct AccountCards: View {
    @State private var pressed: String?
    let monitor: LimitsMonitor
    let now: Date
    @State private var expanded: String?
    @State private var listHeight: CGFloat = 0

    static let compactFrom = 4
    static let listCap: CGFloat = 360

    init(monitor: LimitsMonitor, now: Date, expanded: String? = nil) {
        self.monitor = monitor
        self.now = now
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        if monitor.accounts.count < Self.compactFrom {
            VStack(spacing: 2) {
                ForEach(monitor.accounts) { account in
                    let drives = account.id == monitor.menuBarAccountID
                    Button { monitor.chooseMenuBarAccount(account.id) } label: {
                        AccountCard(account: account, drivesMenuBar: drives, now: now)
                    }
                    .buttonStyle(PanelRowButtonStyle(
                        pointerPressed: pressed == account.id, id: "account.\(account.id)", group: "accounts", lens: 10
                    ))
                    .overlay { pointer(for: account) }
                    .accessibilityAddTraits(drives ? .isSelected : [])
                    .accessibilityHint("Shows this subscription in the menu bar")
                }
            }
        } else {
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(monitor.accounts) { account in
                        let drives = account.id == monitor.menuBarAccountID
                        if expanded == account.id {
                            AccountCard(account: account, drivesMenuBar: drives, now: now,
                                        choose: { monitor.chooseMenuBarAccount(account.id) },
                                        collapse: { expanded = nil })
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.rowPress, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Button {
                                monitor.chooseMenuBarAccount(account.id)
                                expanded = account.id
                            } label: {
                                CompactRow(account: account, drivesMenuBar: drives, now: now)
                            }
                            .buttonStyle(PanelRowButtonStyle(
                                pointerPressed: pressed == account.id, id: "account.\(account.id)",
                                group: "accounts", lens: 10, compact: true
                            ))
                            .overlay { pointer(for: account, expand: true) }
                            .accessibilityHint("Shows this subscription in the menu bar and expands it")
                        }
                    }
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ListHeightKey.self, value: proxy.size.height)
                    }
                }
            }
            .scrollIndicators(.automatic)
            .frame(height: min(max(listHeight, 1), Self.listCap))
            .onPreferenceChange(ListHeightKey.self) { listHeight = $0 }
        }
    }

    private func pointer(for account: AccountUsage, expand: Bool = false) -> some View {
        AccountPointer(id: account.id, pressed: $pressed) {
            monitor.chooseMenuBarAccount(account.id)
            if expand { expanded = account.id }
        }
        .accessibilityHidden(true)
    }
}

// Own only mouse presses. The SwiftUI button still handles focus, keyboard
// and accessibility. Keep the same target through refresh and focus changes.
struct AccountPointer: NSViewRepresentable {
    let id: String
    @Binding var pressed: String?
    let select: () -> Void

    final class Target: NSView {
        var row: AccountPointer?
        private var down: TimeInterval?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let row else { return }
            down = event.timestamp
            row.pressed = row.id
        }

        func cancelPress() {
            down = nil
            row?.pressed = nil
        }

        func acceptsRelease(_ event: NSEvent) -> Bool {
            guard let down else { return false }
            return event.timestamp >= down
        }

        override func mouseUp(with event: NSEvent) {
            guard acceptsRelease(event), let row, row.pressed == row.id else { return }
            cancelPress()
            let point = convert(event.locationInWindow, from: nil)
            guard window?.isVisible == true, bounds.intersection(visibleRect).contains(point) else { return }
            row.select()
        }
    }

    func makeNSView(context: Context) -> Target {
        let target = Target()
        target.setAccessibilityElement(false)
        return target
    }

    func updateNSView(_ target: Target, context: Context) {
        target.row = self
    }
}

private struct ListHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// What a row says about itself beyond its numbers, most urgent first: signed
/// out, no reading, stale, then how full it is. Words and a glyph every time.
private struct RowState {
    let word: String
    let symbol: String
    let color: Color
    /// A stale reading that is also low or dry keeps its severity word and glyph; the staleness rides beside it.
    var stale = false

    static func of(_ account: AccountUsage, at now: Date) -> RowState? {
        if account.isSignedOut { return RowState(word: "signed out", symbol: "person.crop.circle.badge.xmark", color: .inkMuted) }
        if account.isUnmetered { return nil }
        if account.week == nil && account.otherPools.allSatisfy({ $0.used == nil }) {
            return RowState(word: "no reading", symbol: "questionmark.circle", color: .inkMuted)
        }
        let stale = account.isStale(at: now)
        let severity = account.severity(at: now)
        if let symbol = severity.symbol {
            return RowState(word: severity.word(used: account.worstUsed(at: now)) ?? severity.rawValue, symbol: symbol, color: severity.color,
                            stale: stale)
        }
        return stale ? RowState(word: "stale", symbol: "clock", color: .inkMuted, stale: true) : nil
    }

    /// Staleness said beside a severity word ("dry" plus "stale"), never instead of it.
    var alsoStale: Bool { stale && word != "stale" }
}

/// The 2-character badge.
private struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.inkMuted)
            .frame(width: 24, height: 15)
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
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
            .tracking(0.6)
            .foregroundStyle(Color.inkMuted)
            .padding(.horizontal, 3)
    }
}

/// The 34 pt row: mark 10, badge 24, label (flex), glyph 12, percent 36,
/// reset 42, trailing slot 38, with 6 pt gaps (4 after the glyph). The slot
/// holds the state word when there is one, else the policy chip.
private struct CompactRow: View {
    let account: AccountUsage
    let drivesMenuBar: Bool
    let now: Date

    var body: some View {
        let state = RowState.of(account, at: now)
        let week = account.week.flatMap { $0.hasReset(at: now) ? nil : $0 }

        HStack(spacing: 6) {
            MenuBarMark(on: drivesMenuBar).frame(width: 10)
            Badge(text: account.badge)
            Text(account.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(account.isSignedOut ? Color.inkMuted : Color.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Group {
                    if let state {
                        Image(systemName: state.symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(state.color)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 12)

                if let word = state?.word, word == "no reading" || word == "signed out" {
                    Text(word)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .frame(width: 36 + 6 + 42, alignment: .leading)
                } else if account.isUnmetered {
                    Text("active")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .frame(width: 36 + 6 + 42, alignment: .leading)
                } else {
                    HStack(spacing: 6) {
                        Text(week.map { "\($0.percent)%" } ?? (account.week == nil ? "" : "reset"))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(account.status == "live" ? Color.ink : Color.inkMuted)
                            .frame(width: 36, alignment: .trailing)
                        Text(state?.alsoStale == true ? "stale" : week?.countdown(from: now) ?? "")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.inkMuted)
                            .lineLimit(1)
                            .frame(width: 42, alignment: .leading)
                    }
                }
            }

            Group {
                if let state, state.word != "no reading", state.word != "signed out" {
                    Text(state.word)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.ink)
                        .minimumScaleFactor(0.8)
                } else if let chip = account.headlinePool?.chip {
                    PolicyChip(text: chip)
                }
            }
            .lineLimit(1)
            .frame(width: 38, alignment: .trailing)
        }
        .frame(height: 34 - 12)  // the row button pads 6 above and below
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(account.name)
        .accessibilityValue(accessibilityValue(state: state, week: week))
    }

    private func accessibilityValue(state: RowState?, week: UsageLimit?) -> String {
        var parts: [String] = []
        if account.isUnmetered { parts.append("active") }
        if let week { parts.append("\(week.percent) percent used, resets in \(week.countdown(from: now))") }
        if let state { parts.append(state.word) }
        if state?.alsoStale == true { parts.append("stale") }
        if let chip = account.headlinePool?.chip { parts.append(chip.lowercased()) }
        if drivesMenuBar { parts.append("in menu bar") }
        return parts.joined(separator: ", ")
    }
}

/// The full card: header, the week's meter, the 5-hour window, each model's
/// week, every other pool, pace, and the policy in force with its reason.
private struct AccountCard: View {
    let account: AccountUsage
    let drivesMenuBar: Bool
    let now: Date
    /// Set when the card is an expanded compact row.
    var choose: (() -> Void)?
    var collapse: (() -> Void)?

    var body: some View {
        let muted = account.status != "live"

        VStack(alignment: .leading, spacing: 0) {
            header

            // A signed-out subscription collapses to its header: its numbers are history.
            if !account.isSignedOut {
                if account.isUnmetered {
                    Text("Active, no usage window")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkMuted)
                        .padding(.top, 6)
                }
                if let week = account.week {
                    WeekBlock(limit: week, now: now, muted: muted,
                              pool: account.pools.count > 1 ? account.headlinePool?.id : nil)
                        .padding(.top, 9)
                }
                if let session = account.window("session") {
                    SessionLine(limit: session, now: now, muted: muted)
                        .padding(.top, 8)
                }
                ForEach(account.windows.filter { $0.modelName != nil }) { model in
                    ModelLine(limit: model, now: now, muted: muted)
                        .padding(.top, 6)
                }
                ForEach(account.otherPools) { pool in
                    PoolLine(pool: pool, now: now, muted: muted)
                        .padding(.top, 6)
                }
                if account.windows.isEmpty && !account.isUnmetered && account.otherPools.isEmpty {
                    Text(account.reason ?? "No numbers yet")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(2)
                        .padding(.top, 6)
                }
                if let pace = account.headlinePool?.paceLine(at: now) {
                    footnote(symbol: "speedometer", pace)
                        .padding(.top, 7)
                }
                if let policy = policyText {
                    footnote(symbol: "arrow.triangle.branch", policy)
                        .padding(.top, 4)
                }
            }

            if let choose {
                HStack {
                    Button(drivesMenuBar ? "In menu bar" : "Show in menu bar", action: choose)
                        .disabled(drivesMenuBar)
                    Spacer()
                    if let collapse {
                        Button("Less", action: collapse)
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.inkMuted)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            MenuBarMark(on: drivesMenuBar)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }

            Badge(text: account.badge)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }

            Text(account.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(account.isSignedOut ? Color.inkMuted : Color.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)

            if let plan = account.plan {
                Text(plan.capitalized)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let state = RowState.of(account, at: now) {
                HStack(spacing: 4) {
                    Image(systemName: state.symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(state.color)
                        .accessibilityHidden(true)
                    Text(state.word == "stale" ? "stale · \(age)" : state.alsoStale ? "\(state.word) · stale \(age)" : state.word)
                        .foregroundStyle(Color.ink)
                }
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
            } else if let chip = account.headlinePool?.chip {
                PolicyChip(text: chip)
            } else if drivesMenuBar && choose == nil {
                Text("In menu bar")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.inkFaint)
                    .fixedSize()
            }
        }
    }

    /// "DRAIN until Fri 5:00 PM: spend this one first". The default policy says nothing.
    private var policyText: String? {
        guard let pool = account.headlinePool, let chip = pool.chip else { return nil }
        var text = chip
        if let until = pool.until { text += " until " + Self.until.string(from: until) }
        if let why = pool.why, !why.isEmpty { text += ": " + why }
        return text
    }

    private func footnote(symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(Color.inkFaint)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Color.inkMuted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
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

    static let until: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE h:mm a"
        return formatter
    }()
}

/// Filled when this subscription titles the menu bar, an empty ring otherwise:
/// shape carries the meaning, so it reads without colour.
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

/// The week at a glance: percent used, when it resets, and the meter.
struct WeekBlock: View {
    let limit: UsageLimit
    let now: Date
    var muted = false
    /// The pool the meter belongs to, named on a row with several ("of 3p week used").
    var pool: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let passed = limit.hasReset(at: now)

        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if passed {
                    Text("Week reset")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                } else {
                    Text("\(limit.percent)")
                        .font(.system(size: 22, weight: .semibold))
                        .tracking(-0.5)
                        .monospacedDigit()
                        .foregroundStyle(muted ? Color.inkMuted : Color.ink)
                        .contentTransition(.numericText(value: Double(limit.percent)))
                    Text("%")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .padding(.leading, 1)
                    Text(limit.percent >= 100 ? "  limit reached" : pool.map { "  of \($0) week used" } ?? "  of week used")
                        .font(.system(size: 11, weight: limit.percent >= 100 ? .medium : .regular))
                        .foregroundStyle(limit.percent >= 100 && !muted ? Color.ink : Color.inkMuted)
                }

                Spacer(minLength: 8)

                Text(resetText(passed: passed))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkMuted)
                    .lineLimit(1)
            }

            UsageMeter(fraction: passed ? 0 : Double(limit.percent) / 100,
                       severity: muted ? nil : limit.severity, height: 5)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: limit.percent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Week")
        .accessibilityHint(limit.exactReset ?? "")
        .accessibilityValue(passed ? "reset" : "\(limit.percent) percent used, \(resetText(passed: false))")
    }

    private func resetText(passed: Bool) -> String {
        if passed { return "next reading soon" }
        let countdown = limit.countdown(from: now)
        return countdown.isEmpty ? "" : "resets in \(countdown)"
    }

    static let exact: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "'Resets' EEE MMM d, h:mm a"
        return formatter
    }()
}

/// One quiet line with a short meter: a label, the meter, the percent, and a
/// trailing note (a countdown or a policy chip).
private struct MeterLine: View {
    let title: String
    let percent: Int?
    let note: String
    let passed: Bool
    let muted: Bool
    /// The unrounded figure the band comes from, when there is one.
    var exact: Double? = nil

    var body: some View {
        let severity = passed || muted ? nil : (exact ?? percent.map(Double.init)).map(Severity.init(used:))
        let word = severity.flatMap { s in percent.flatMap { s.word(used: $0) } }
        let shown = [note, word ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.inkMuted)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let symbol = severity?.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(severity?.color ?? Color.inkMuted)
                    .accessibilityHidden(true)
            }

            if !shown.isEmpty {
                Text(shown)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Color.inkFaint)
                    .lineLimit(1)
            }

            UsageMeter(fraction: passed ? 0 : Double(percent ?? 0) / 100,
                       severity: severity, height: 3)
                .frame(width: 64)

            Text(passed ? "reset" : percent.map { "\($0)%" } ?? "n/a")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(muted ? Color.inkMuted : Color.ink)
                .frame(width: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(passed ? "reset" : percent.map { "\($0) percent used" + (word.map { ", \($0)" } ?? "") } ?? "no reading")
    }
}

/// The 5-hour window.
private struct SessionLine: View {
    let limit: UsageLimit
    let now: Date
    let muted: Bool

    var body: some View {
        let passed = limit.hasReset(at: now)
        MeterLine(title: limit.title, percent: limit.percent, note: passed ? "" : limit.countdown(from: now),
                  passed: passed, muted: muted, exact: limit.exact)
            .accessibilityHint(limit.exactReset ?? "")
    }
}

/// A model's own week.
struct ModelLine: View {
    let limit: UsageLimit
    let now: Date
    var muted = false

    var body: some View {
        let passed = limit.hasReset(at: now)
        MeterLine(title: limit.title, percent: limit.percent, note: "", passed: passed, muted: muted, exact: limit.exact)
            .accessibilityHint(limit.exactReset ?? "")
    }
}

/// Another pool of the same subscription, with its own policy.
private struct PoolLine: View {
    let pool: Pool
    let now: Date
    let muted: Bool

    var body: some View {
        if pool.windows.isEmpty {
            let passed = pool.resetsAt.map { $0 <= now } ?? false
            MeterLine(title: "\(pool.id) pool", percent: pool.used, note: pool.chip ?? "", passed: passed, muted: muted,
                      exact: pool.left.map { 100 - $0 })
        } else {
            // Every window of the pool, its policy chip on the first.
            ForEach(Array(pool.windows.enumerated()), id: \.offset) { i, window in
                let passed = window.hasReset(at: now)
                MeterLine(title: "\(pool.id) \(window.title.lowercased())", percent: window.percent,
                          note: i == 0 ? pool.chip ?? "" : "", passed: passed, muted: muted, exact: window.exact)
                    .accessibilityHint(window.exactReset ?? "")
            }
        }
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

extension UsageLimit {
    /// When the window resets, to the minute, for VoiceOver.
    var exactReset: String? { resetsAt.map { WeekBlock.exact.string(from: $0) } }
}
