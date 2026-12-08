// What the menu shows about the connection: delays, interruptions and traffic. Kept in memory only.
import Foundation
import Darwin

/// One delay measurement. Nil milliseconds: the probe got no answer.
struct DelaySample: Equatable {
    let time: Date
    let milliseconds: Double?
}

/// Display windows share one bounded day of in-memory observations.
enum HistoryPeriod: String, CaseIterable, Identifiable {
    case quarterHour = "15 min"
    case hour = "1 h"
    case sixHours = "6 h"
    case day = "24 h"

    var id: Self { self }

    /// The period as a reading names it, such as "Median · last 15 min": the time from this long ago to the latest
    /// display update.
    var span: String { "last \(rawValue)" }
    /// The same at the start of a label, such as "Last 15 min" beside Routine checks.
    var spanTitle: String { "Last \(rawValue)" }

    var seconds: TimeInterval {
        switch self {
        case .quarterHour: return 900
        case .hour: return 3600
        case .sixHours: return 21600
        case .day: return 86400
        }
    }
}

/// Matched requests to one DNS endpoint on two routes. Missing replies cannot establish overhead, and each
/// route keeps why it gave none.
struct RouteComparison: Equatable {
    let time: Date
    let destination: String
    let viaVPN: ProbeOutcome
    let direct: ProbeOutcome

    var extraMilliseconds: Double? {
        guard let viaVPN = viaVPN.milliseconds, let direct = direct.milliseconds else { return nil }
        return viaVPN - direct
    }

    /// Why the comparison is unavailable, one sentence per route that failed, such as "No answer from
    /// 143.248.1.177 through the tunnel within 5 s.". Empty when both routes answered.
    var failures: [String] {
        [(viaVPN, "through the tunnel"), (direct, "directly")].compactMap { outcome, route in
            outcome.failure?.sentence(asking: destination, route: route)
        }
    }
}

enum ObservedState: String {
    case connected
    case recovering
    case needsAttention
    case inactive
}

/// An observed controller state over wall-clock time. Gaps between intervals remain unobserved.
struct StateInterval {
    var start: Date
    var end: Date
    let state: ObservedState
}

struct RecoveryEvent {
    let startedAt: Date
    let completedAt: Date
    let seconds: TimeInterval
    let neededAttention: Bool
}

/// A time-window summary of one probe, never a comparison between different endpoints.
struct ProbeSummary {
    let latest: DelaySample?
    let samples: [DelaySample]
    let at: Date
    let period: HistoryPeriod

    init(_ history: [DelaySample], at: Date, period: HistoryPeriod = .hour) {
        self.period = period
        self.at = at
        latest = history.last { $0.time <= at }
        samples = history.filter { $0.time > at.addingTimeInterval(-period.seconds) && $0.time <= at }
    }

    var answered: Int { samples.compactMap(\.milliseconds).count }
    var median: Double? { Statistics.median(samples.compactMap(\.milliseconds)) }

    /// Ninety seconds allows the minute cadence plus the bounded probe round. Old results are not failures.
    var isFresh: Bool { latest.map { at.timeIntervalSince($0.time) <= 90 } ?? false }

    /// A response-delay guide for this check, not a rating of SSH, bandwidth or overall VPN quality.
    /// The usage guide owns the reference and explains the limits of these interactive-latency bands.
    var interpretation: String {
        guard let latest else { return "Not measured" }
        guard isFresh else { return "Out of date" }
        guard let milliseconds = latest.milliseconds else { return "Check failed" }
        if milliseconds < 100 { return "Low delay" }
        if milliseconds < 200 { return "Moderate delay" }
        return "High delay"
    }
}

/// Human-readable units shared by the menu and its details. Machine output keeps its stated base units.
enum ReadingFormat {
    static func delay(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite, milliseconds >= 0 else { return "Unavailable" }
        if milliseconds >= 999.5 { return String(format: "%.1f s", milliseconds / 1000) }
        if milliseconds < 1 { return String(format: "%.1f ms", milliseconds) }
        return "\(Int(milliseconds.rounded())) ms"
    }

    static func bytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let displayed = formatter.string(fromByteCount: Int64(clamping: bytes))
        return bytes > UInt64(Int64.max) ? "> " + displayed : displayed
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded(.down)))
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        let hours = seconds / 3600
        return "\(hours) h \((seconds % 3600) / 60) min"
    }

    /// How long ago something happened, in its largest whole unit: "40 s", "12 min", "9 h", "3 days".
    static func age(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded(.down)))
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        if seconds < 86400 { return "\(seconds / 3600) h" }
        let days = seconds / 86400
        return days == 1 ? "1 day" : "\(days) days"
    }

    /// A short action deadline shows seconds so 1 min 59 s does not look like one minute.
    static func countdown(_ remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        if seconds < 60 { return "\(seconds) s" }
        return "\(seconds / 60) min \(seconds % 60) s"
    }

    /// Show local clock time for live readings and dates for milestones and other days.
    static func time(_ date: Date, relativeTo now: Date, seconds: Bool = false, includeDate: Bool = false,
                     calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let clock = seconds ? "HH:mm:ss" : "HH:mm"
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) {
            formatter.dateFormat = "MMM d, yyyy, " + clock
        } else if includeDate || !calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "MMM d, " + clock
        } else {
            formatter.dateFormat = clock
        }
        return formatter.string(from: date)
    }
}

/// The completed connection outcomes in a selected period.
struct ConnectionCounts: Equatable {
    let automaticRecoveries: Int
    let recoveriesAfterAction: Int
    let completedRenewals: Int
}

/// Bounded observations of connection recovery, renewal and route delay, plus current tunnel traffic.
/// The probes run once a minute while configured. Summaries cover at most one day with fixed entry caps.
struct Statistics {
    static let sampleLimit = 1440
    static let stateLimit = 4096
    static let retention: TimeInterval = 86400
    private(set) var kaist: [DelaySample] = []
    private(set) var internet: [DelaySample] = []
    /// When the current tunnel came up. Nil while not connected.
    private(set) var connectedSince: Date?
    let monitoringSince: Date
    private(set) var firstConnectedAt: Date?
    private(set) var scheduledRenewals = 0
    private(set) var requestedRenewals = 0
    private(set) var lastRenewalAt: Date?
    private var recoveryHistory: [RecoveryEvent] = []
    private var renewalHistory: [Date] = []
    private(set) var comparisons: [RouteComparison] = []
    private(set) var stateHistory: [StateInterval] = []
    /// Event ticks of the history bar (STA-6), oldest first, within the same day and entry limit as the states.
    private(set) var marks: [HistoryMark] = []
    private(set) var automaticRecoveries = 0
    private(set) var recoveriesNeedingAttention = 0
    private(set) var lastRecovery: RecoveryEvent?
    /// Times the tunnel was lost and came back today while a connection stayed requested.
    private(set) var interruptionsToday = 0
    /// Longest stretch today without a tunnel while requested and awake. Sleep does not count.
    private(set) var longestGapToday: TimeInterval = 0
    /// First observed time of this interruption. Unlike gapStart, this survives sleep.
    private var gapBeganAt: Date?
    private var gapStart: Date?
    private var gapAwakeSeconds: TimeInterval = 0
    private var gapAwakeSecondsToday: TimeInterval = 0
    private var gapNeededAttention = false
    /// A tunnel existed since the connection was requested, so losing it is an interruption.
    private var hadTunnel = false
    private var day: DateComponents?

    init(startedAt: Date = Date()) { monitoringSince = startedAt }

    /// Count a renewal once the replacement tunnel answers, regardless of who requested it.
    mutating func recordRenewal(trigger: RenewalTrigger, at time: Date) {
        switch trigger {
        case .scheduled: scheduledRenewals += 1
        case .requested: requestedRenewals += 1
        }
        renewalHistory.append(time)
        renewalHistory.removeAll { $0 <= time.addingTimeInterval(-Self.retention) }
        if renewalHistory.count > Self.stateLimit { renewalHistory.removeFirst(renewalHistory.count - Self.stateLimit) }
        lastRenewalAt = time
    }

    /// An account change starts a different connection, not recovery of the old account's tunnel.
    mutating func accountChanged() {
        clearGap()
        hadTunnel = false
        connectedSince = nil
    }

    mutating func noteIntervention() { if hadTunnel { gapNeededAttention = true } }

    func recoveries(in period: HistoryPeriod, at time: Date) -> [RecoveryEvent] {
        recoveryHistory.filter { $0.completedAt > time.addingTimeInterval(-period.seconds) && $0.completedAt <= time }
    }

    func renewalCount(in period: HistoryPeriod, at time: Date) -> Int {
        renewalHistory.filter { $0 > time.addingTimeInterval(-period.seconds) && $0 <= time }.count
    }

    func routeComparisons(in period: HistoryPeriod, at time: Date) -> [RouteComparison] {
        comparisons.filter { $0.time > time.addingTimeInterval(-period.seconds) && $0.time <= time }
    }

    mutating func recordComparison(_ value: RouteComparison) {
        comparisons.append(value)
        comparisons.removeAll { $0.time <= value.time.addingTimeInterval(-Self.retention) }
        if comparisons.count > Self.sampleLimit { comparisons.removeFirst(comparisons.count - Self.sampleLimit) }
    }

    /// Keep the marks of one transition. The oldest go first past a day or `stateLimit` entries.
    mutating func recordMarks(_ new: [HistoryMark], at time: Date) {
        guard !new.isEmpty else { return }
        marks += new
        marks.removeAll { $0.time <= time.addingTimeInterval(-Self.retention) }
        if marks.count > Self.stateLimit { marks.removeFirst(marks.count - Self.stateLimit) }
    }

    /// Clip the timeline to the selected window. Never fill a long period without controller observations.
    func intervals(at time: Date, period: HistoryPeriod = .hour) -> [StateInterval] {
        var values = stateHistory
        if let last = values.last, last.state == .inactive || time.timeIntervalSince(last.end) <= 90 {
            values[values.count - 1].end = max(last.end, time)
        }
        let start = time.addingTimeInterval(-period.seconds)
        return values.compactMap { interval in
            let beginning = max(start, interval.start)
            let end = min(time, interval.end)
            return end > beginning ? StateInterval(start: beginning, end: end, state: interval.state) : nil
        }
    }

    private mutating func recordState(_ state: ObservedState, at time: Date) {
        if let last = stateHistory.last {
            // A long scheduling gap is unknown unless the app already observed an intentional pause.
            let continuous = last.state == .inactive || time.timeIntervalSince(last.end) <= 90
            if time < last.end { stateHistory = [] }
            else if continuous {
                stateHistory[stateHistory.count - 1].end = time
                if last.state == state { pruneStates(at: time); return }
            }
        }
        stateHistory.append(StateInterval(start: time, end: time, state: state))
        pruneStates(at: time)
    }

    private mutating func pruneStates(at time: Date) {
        stateHistory.removeAll { $0.end <= time.addingTimeInterval(-Self.retention) }
        if stateHistory.count > Self.stateLimit { stateHistory.removeFirst(stateHistory.count - Self.stateLimit) }
    }

    private mutating func clearGap() {
        gapBeganAt = nil
        gapStart = nil
        gapAwakeSeconds = 0
        gapAwakeSecondsToday = 0
        gapNeededAttention = false
    }

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    mutating func recordKAIST(_ milliseconds: Double?, at time: Date) { append(&kaist, DelaySample(time: time, milliseconds: milliseconds)) }
    mutating func recordInternet(_ milliseconds: Double?, at time: Date) { append(&internet, DelaySample(time: time, milliseconds: milliseconds)) }

    private func append(_ samples: inout [DelaySample], _ sample: DelaySample) {
        samples.removeAll { $0.time <= sample.time.addingTimeInterval(-Self.retention) }
        samples.append(sample)
        if samples.count > Self.sampleLimit { samples.removeFirst(samples.count - Self.sampleLimit) }
    }

    /// Called on every controller state change. A tunnel that comes back after being lost counts as one
    /// interruption, including reconnection after wake. A renewal without a problem
    /// remains visible on the timeline without counting as an interruption or recovery.
    mutating func update(connected: Bool, requested: Bool, awake: Bool, needsAttention: Bool = false,
                         recordsRecovery: Bool = true, at time: Date) {
        recordState(!requested || !awake ? .inactive : connected ? .connected : needsAttention ? .needsAttention : .recovering, at: time)
        let midnight = Calendar.current.startOfDay(for: time)
        let today = Calendar.current.dateComponents([.year, .month, .day], from: time)
        if today != day {
            day = today
            interruptionsToday = 0
            longestGapToday = 0
            gapAwakeSecondsToday = 0
        }
        if needsAttention && hadTunnel { gapNeededAttention = true }
        if connected {
            if firstConnectedAt == nil { firstConnectedAt = time }
            if recordsRecovery, let gapBeganAt, gapStart != nil || gapAwakeSeconds > 0 {
                let active = gapStart.map { max(0, time.timeIntervalSince($0)) } ?? 0
                let activeToday = gapStart.map { max(0, time.timeIntervalSince(max($0, midnight))) } ?? 0
                interruptionsToday += 1
                longestGapToday = max(longestGapToday, gapAwakeSecondsToday + activeToday)
                let recovery = RecoveryEvent(startedAt: gapBeganAt, completedAt: time,
                                             seconds: gapAwakeSeconds + active, neededAttention: gapNeededAttention)
                lastRecovery = recovery
                recoveryHistory.append(recovery)
                recoveryHistory.removeAll { $0.completedAt <= time.addingTimeInterval(-Self.retention) }
                if recoveryHistory.count > Self.stateLimit { recoveryHistory.removeFirst(recoveryHistory.count - Self.stateLimit) }
                if gapNeededAttention { recoveriesNeedingAttention += 1 } else { automaticRecoveries += 1 }
            }
            clearGap()
            if connectedSince == nil { connectedSince = time }
            hadTunnel = true
            return
        }
        connectedSince = nil
        guard requested else { clearGap(); hadTunnel = false; return }
        // Sleep pauses a gap: the time asleep is not an outage the person would notice.
        if !awake {
            if let gapStart {
                gapAwakeSeconds += max(0, time.timeIntervalSince(gapStart))
                gapAwakeSecondsToday += max(0, time.timeIntervalSince(max(gapStart, midnight)))
                if recordsRecovery { longestGapToday = max(longestGapToday, gapAwakeSecondsToday) }
            }
            gapStart = nil
            return
        }
        if gapStart == nil && hadTunnel {
            gapStart = time
            if gapBeganAt == nil { gapBeganAt = time }
        }
        if recordsRecovery, let gapStart {
            longestGapToday = max(longestGapToday, gapAwakeSecondsToday + max(0, time.timeIntervalSince(max(gapStart, midnight))))
        }
    }

    /// Bytes received and sent through an interface since it was created. A new tunnel starts at zero.
    /// The interface MIB gives 64-bit counters. The routing-socket list truncates them to 32 bits here.
    static func traffic(interface: String) -> (received: UInt64, sent: UInt64)? {
        let index = if_nametoindex(interface)
        guard index != 0 else { return nil }
        var request: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        var data = ifmibdata()
        var length = MemoryLayout<ifmibdata>.size
        guard sysctl(&request, 6, &data, &length, nil, 0) == 0 else { return nil }
        return (data.ifmd_data.ifi_ibytes, data.ifmd_data.ifi_obytes)
    }
}
