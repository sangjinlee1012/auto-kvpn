// Verify meaningful observations, bounded history and display units without contacting a network.
import Foundation
import Testing
@testable import KVPNCore

struct StatisticsTests {
    @Test func timestampsKeepSecondsAcrossMidnightAndDateMilestones() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let timestamp = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 23, minute: 55, second: 12)))
        let tomorrow = timestamp.addingTimeInterval(600)
        #expect(ReadingFormat.time(timestamp, relativeTo: timestamp, calendar: calendar) == "23:55")
        #expect(ReadingFormat.time(timestamp, relativeTo: timestamp, includeDate: true, calendar: calendar).hasSuffix(", 23:55"))
        #expect(ReadingFormat.time(timestamp, relativeTo: tomorrow, seconds: true, calendar: calendar).hasSuffix(", 23:55:12"))
        let nextYear = try #require(calendar.date(byAdding: .year, value: 1, to: timestamp))
        #expect(ReadingFormat.time(timestamp, relativeTo: nextYear, calendar: calendar).contains("2026"))
    }

    let time = Date(timeIntervalSince1970: 1_700_000_000)
    /// Checks STA-5.
    @Test func historyInspectionMapsThePointerAndPreservesUnknownSpans() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, needsAttention: true, at: time.addingTimeInterval(60))
        let end = time.addingTimeInterval(120)
        #expect(HistoryPoint.time(at: 0.5, endingAt: end, period: .hour) == end.addingTimeInterval(-1800))
        #expect(HistoryPoint.time(at: -1, endingAt: end, period: .hour) == end.addingTimeInterval(-3600))
        #expect(HistoryPoint.time(at: 2, endingAt: end, period: .hour) == end)
        #expect(HistoryPoint(time: time.addingTimeInterval(-1), statistics: stats, at: end, period: .hour).state == nil)
        #expect(HistoryPoint(time: time.addingTimeInterval(30), statistics: stats, at: end, period: .hour).state == .connected)
        let selected = time.addingTimeInterval(60)
        #expect(HistoryPoint(time: selected, statistics: stats, at: end, period: .hour).state == .needsAttention)
        #expect(HistoryPoint(time: selected, statistics: stats, at: end.addingTimeInterval(5), period: .hour).time == selected)
        #expect(HistoryPoint(time: end, statistics: stats, at: end, period: .hour).state == .needsAttention)
    }

    @Test func aLostTunnelThatComesBackIsOneInterruptionAndSleepIsNotAGap() {
        var statistics = Statistics()
        statistics.update(connected: false, requested: true, awake: true, at: time)
        statistics.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(20))
        #expect(statistics.interruptionsToday == 0)
        statistics.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(100))
        statistics.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(130))
        #expect(statistics.interruptionsToday == 1)
        #expect(statistics.longestGapToday == 30)
        // An hour asleep, then twenty seconds to reconnect after wake.
        statistics.update(connected: false, requested: true, awake: false, at: time.addingTimeInterval(200))
        statistics.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(3800))
        statistics.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(3820))
        #expect(statistics.interruptionsToday == 2)
        #expect(statistics.longestGapToday == 30)
    }

    @Test func delaySamplesKeepTheLastDay() {
        var statistics = Statistics()
        for minute in 0..<1500 { statistics.recordKAIST(Double(minute), at: time.addingTimeInterval(Double(minute) * 60)) }
        #expect(statistics.kaist.count == Statistics.sampleLimit)
        #expect(statistics.kaist.first?.milliseconds == 60)
    }

    @Test func oldDelaySamplesExpireAfterALongSleep() {
        var statistics = Statistics()
        statistics.recordKAIST(12, at: time)
        statistics.recordKAIST(15, at: time.addingTimeInterval(90000))
        #expect(statistics.kaist.count == 1)
        #expect(statistics.kaist.first?.milliseconds == 15)
    }

    @Test func aGapAcrossMidnightCountsOnlyTodaysDuration() {
        let midnight = Calendar.current.startOfDay(for: time)
        var statistics = Statistics()
        statistics.update(connected: true, requested: true, awake: true, at: midnight.addingTimeInterval(-120))
        statistics.update(connected: false, requested: true, awake: true, at: midnight.addingTimeInterval(-60))
        statistics.update(connected: true, requested: true, awake: true, at: midnight.addingTimeInterval(20))
        #expect(statistics.interruptionsToday == 1)
        #expect(statistics.longestGapToday == 20)
    }

    @Test func summariesExcludeOldAndFutureChecksAndDistinguishFailureFromSlowReplies() {
        let history = [DelaySample(time: time.addingTimeInterval(-4000), milliseconds: 900),
                       DelaySample(time: time.addingTimeInterval(-180), milliseconds: 10),
                       DelaySample(time: time.addingTimeInterval(-120), milliseconds: nil),
                       DelaySample(time: time.addingTimeInterval(-60), milliseconds: 30),
                       DelaySample(time: time, milliseconds: 200),
                       DelaySample(time: time.addingTimeInterval(30), milliseconds: 1)]
        let summary = ProbeSummary(history, at: time)
        #expect(summary.samples.count == 4)
        #expect(summary.answered == 3)
        #expect(summary.median == 30)
        #expect(summary.interpretation == "High delay")
        #expect(ProbeSummary(history, at: time.addingTimeInterval(200)).interpretation == "Out of date")
        #expect(ProbeSummary([DelaySample(time: time, milliseconds: nil)], at: time).interpretation == "Check failed")
        #expect(ProbeSummary([], at: time).median == nil)
    }

    /// Checks STA-7.
    @Test func recoverySeparatesAutomaticWorkFromAttentionAndExcludesSleep() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(10))
        stats.update(connected: false, requested: true, awake: false, at: time.addingTimeInterval(20))
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(3620))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(3635))
        #expect(stats.automaticRecoveries == 1)
        #expect(stats.lastRecovery?.seconds == 25)
        stats.update(connected: false, requested: true, awake: true, needsAttention: true, at: time.addingTimeInterval(3640))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(3660))
        #expect(stats.automaticRecoveries == 1)
        #expect(stats.recoveriesNeedingAttention == 1)
        #expect(stats.lastRecovery?.neededAttention == true)
        stats.update(connected: false, requested: false, awake: true, at: time.addingTimeInterval(3670))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(3700))
        #expect(stats.automaticRecoveries == 1)
    }

    /// Checks PRG-3.
    @Test func manualRetryDoesNotBecomeAnAutomaticRecovery() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(10))
        stats.noteIntervention()
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(20))
        #expect(stats.recoveriesNeedingAttention == 1)
        #expect(stats.automaticRecoveries == 0)
    }

    /// Checks PRG-8.
    @Test func timelinePreservesUnknownTimeAndIsBoundedToRecentObservations() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(10))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(300))
        let intervals = stats.intervals(at: time.addingTimeInterval(310))
        #expect(intervals.count == 2)
        #expect(intervals[0].end == time.addingTimeInterval(10))
        #expect(intervals[1].start == time.addingTimeInterval(300))
        for second in 0..<5000 {
            stats.update(connected: second.isMultiple(of: 2), requested: true, awake: true, at: time.addingTimeInterval(400 + Double(second)))
        }
        #expect(stats.stateHistory.count <= Statistics.stateLimit)
        #expect(stats.intervals(at: time.addingTimeInterval(100000)).isEmpty)
    }

    /// Checks STA-5.
    @Test func selectedPeriodsFilterEventsChecksAndComparisonsTogether() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(30))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(60))
        stats.recordKAIST(30, at: time.addingTimeInterval(60))
        stats.recordComparison(RouteComparison(time: time.addingTimeInterval(60), destination: "192.0.2.53", viaVPN: .success(30), direct: .success(10)))
        let end = time.addingTimeInterval(3600)
        #expect(stats.recoveries(in: .quarterHour, at: end).isEmpty)
        #expect(stats.recoveries(in: .hour, at: end).count == 1)
        #expect(ProbeSummary(stats.kaist, at: end, period: .quarterHour).samples.isEmpty)
        #expect(ProbeSummary(stats.kaist, at: end, period: .hour).samples.count == 1)
        #expect(stats.routeComparisons(in: .quarterHour, at: end).isEmpty)
        #expect(stats.routeComparisons(in: .hour, at: end).first?.extraMilliseconds == 20)
        #expect(stats.recoveries(in: .sixHours, at: end.addingTimeInterval(3600)).count == 1)
        #expect(stats.recoveries(in: .day, at: end.addingTimeInterval(80000)).count == 1)
        #expect(stats.recoveries(in: .day, at: end.addingTimeInterval(90000)).isEmpty)
    }

    @Test func displayUnitsScaleWithoutChangingMachineUnits() {
        #expect(ReadingFormat.delay(30) == "30 ms")
        #expect(ReadingFormat.delay(1500) == "1.5 s")
        #expect(ReadingFormat.duration(36065) == "10 h 1 min")
        #expect(ReadingFormat.bytes(1500000).contains("MB"))
        #expect(ReadingFormat.bytes(602).contains("602"))
        #expect(ReadingFormat.bytes(UInt64.max).hasPrefix("> "))
    }

    // MARK: Event ticks (STA-6)

    /// A tick sits at its time's fraction of the drawn width. Ticks closer than the spacing merge, so the same
    /// marks merge on a narrow bar and separate on a wide one, and a click near a tick finds it.
    /// Checks STA-6.
    @Test func ticksArePlacedByTimeAndNearbyTicksMergeByDrawnWidth() throws {
        let end = time.addingTimeInterval(3600)
        let marks = [HistoryMark(time: time.addingTimeInterval(900), kind: .action(.connect)),
                     HistoryMark(time: time.addingTimeInterval(910), kind: .signInStarted(renewal: false)),
                     HistoryMark(time: time.addingTimeInterval(1800), kind: .problem(.serverUnreachable)),
                     // Outside the period: not drawn.
                     HistoryMark(time: time.addingTimeInterval(-10), kind: .action(.end(.stopTrying)))]
        // 360 points for an hour: 10 s a point, so marks 10 s apart are 1 point apart and merge.
        let narrow = HistoryTick.ticks(marks, endingAt: end, period: .hour, width: 360)
        #expect(narrow.map(\.marks.count) == [2, 1])
        #expect(narrow[0].x == 90.5)
        #expect(narrow[1].x == 180)
        // Different kinds merged into one tick show their count instead of one kind's symbol.
        #expect(narrow[0].symbol == "2.circle")
        #expect(narrow[1].symbol == "exclamationmark.triangle")
        // 3,600 points: the two marks are 10 points apart and stay separate.
        let wide = HistoryTick.ticks(marks, endingAt: end, period: .hour, width: 3600)
        #expect(wide.map(\.x) == [900, 910, 1800])
        // A click within half the spacing finds the tick, and a click between ticks finds none.
        #expect(HistoryTick.tick(at: 93, in: narrow)?.marks == Array(marks[0...1]))
        #expect(HistoryTick.tick(at: 130, in: narrow) == nil)
    }

    /// Each kind of mark has its own sign, whose symbol the bar draws and whose title the symbol key shows, so the
    /// key names every symbol a tick can carry and the ticks keep their meaning without color.
    /// Checks STA-6.
    @Test func theSymbolKeyNamesEveryKindOfMark() {
        let kinds: [HistoryMark.Kind] = [.action(.retry("Retry Now")), .signInStarted(renewal: false),
                                         .renewal(.scheduled, completedAfter: 58, neededAction: false), .problem(.kaistSilent)]
        let signs = kinds.map { HistoryMark(time: time, kind: $0).sign }
        #expect(signs == HistoryMark.Sign.allCases)
        #expect(Set(HistoryMark.Sign.allCases.map(\.symbol)).count == HistoryMark.Sign.allCases.count)
        #expect(HistoryMark.Sign.allCases.map(\.title) == ["You acted", "Sign-in", "Renewal", "Problem"])
    }

    /// A clicked or hovered tick lists its events, newest first with their times, and counts the rest.
    /// Checks STA-6.
    @Test func aClickedTickShowsWhatHappenedAndWhen() {
        let renewal = HistoryMark(time: time, kind: .renewal(.scheduled, completedAfter: 58, neededAction: false))
        #expect(renewal.title == "Renewal at expiry · completed in 58 s")
        #expect(HistoryMark(time: time, kind: .renewal(.requested, completedAfter: nil, neededAction: true)).title
                == "Requested renewal · ended without a new tunnel")
        #expect(HistoryMark(time: time, kind: .renewal(.scheduled, completedAfter: 75, neededAction: true)).title
                == "Renewal at expiry · completed in 1 min after your action")
        #expect(HistoryMark(time: time, kind: .problem(.serverUnreachable)).title == "Problem · KVPN server did not answer")
        let marks = (0..<5).map { HistoryMark(time: time.addingTimeInterval(Double($0)), kind: .action(.retry("Retry Now"))) } + [renewal]
        let tick = HistoryTick(x: 0, marks: marks.sorted { $0.time < $1.time })
        let lines = HistoryInspection.lines(for: tick, relativeTo: time)
        #expect(lines.count == HistoryInspection.eventLines)
        #expect(lines[0] == ReadingFormat.time(time.addingTimeInterval(4), relativeTo: time, seconds: true) + " · You chose Retry Now")
        #expect(lines.last == "and 4 more")
        // The count line is the way to all of them: every event, then the line that folds them again.
        let all = HistoryInspection.lines(for: tick, relativeTo: time, all: true)
        #expect(all.count == marks.count + 1 && all.last == HistoryInspection.fold)
        #expect(Array(all.prefix(2)) == Array(lines.prefix(2)))
        // A mark that already lists everything has nothing to fold.
        let few = HistoryTick(x: 0, marks: Array(marks.prefix(3)))
        #expect(HistoryInspection.lines(for: few, relativeTo: time, all: true) == HistoryInspection.lines(for: few, relativeTo: time))
    }

    /// Pointing at a place on the bar shows exactly what clicking there selects: the state at that time, then the
    /// events of a tick there. Leaving the bar shows the selection again, and a selection elsewhere does not change
    /// what the pointer shows.
    /// Checks STA-5 and STA-6.
    @Test func pointingPreviewsWhatAClickSelects() {
        let end = time.addingTimeInterval(3600)
        var stats = Statistics(startedAt: time)
        for minute in stride(from: 0.0, through: 60, by: 0.5) {
            stats.update(connected: minute < 20 || minute >= 25, requested: true, awake: true, at: time.addingTimeInterval(minute * 60))
        }
        let lone = time.addingTimeInterval(15 * 60)
        let merged = (0..<3).map { time.addingTimeInterval(45 * 60 + Double($0)) }
        stats.recordMarks([HistoryMark(time: lone, kind: .action(.connect))]
            + merged.map { HistoryMark(time: $0, kind: .action(.retry("Retry Now"))) }, at: end)
        let width = 360.0
        let clock = { (date: Date) in ReadingFormat.time(date, relativeTo: end, seconds: true) }
        func lines(pointer: Double?, selected: Date?) -> [String] {
            HistoryInspection.lines(pointerX: pointer, selectedTime: selected, statistics: stats, at: end, period: .hour,
                                    width: width, summary: ["Recorded since 02:46"])
        }
        let ticks = HistoryTick.ticks(stats.marks, endingAt: end, period: .hour, width: width)
        // 15, 22.5 and 45 minutes into the hour: a lone mark, a recovering stretch without one, and a merged mark.
        for x in [90.0, 135, 270] {
            let clicked = HistoryInspection.time(atX: x, width: width, ticks: ticks, endingAt: end, period: .hour)
            #expect(lines(pointer: x, selected: nil) == lines(pointer: nil, selected: clicked))
            #expect(lines(pointer: x, selected: lone) == lines(pointer: nil, selected: clicked))
        }
        #expect(lines(pointer: 270, selected: nil) == ["State at \(clock(merged[2])): Connected",
            "\(clock(merged[2])) · You chose Retry Now", "\(clock(merged[1])) · You chose Retry Now",
            "\(clock(merged[0])) · You chose Retry Now"])
        #expect(lines(pointer: 135, selected: nil) == ["State at \(clock(time.addingTimeInterval(22.5 * 60))): Recovering"])
        #expect(lines(pointer: nil, selected: lone) == ["State at \(clock(lone)): Connected", "\(clock(lone)) · You chose Connect"])
        #expect(lines(pointer: nil, selected: nil) == [HistoryInspection.hint, "Recorded since 02:46"])
    }

    /// Marks are kept within the history's day and its entry limit, oldest dropped first.
    /// Checks STA-6.
    @Test func marksStayWithinTheHistoryLimits() {
        var stats = Statistics(startedAt: time)
        stats.recordMarks([HistoryMark(time: time, kind: .action(.connect))], at: time)
        let later = time.addingTimeInterval(Statistics.retention + 1)
        let many = (0..<(Statistics.stateLimit + 4)).map {
            HistoryMark(time: later.addingTimeInterval(Double($0)), kind: .action(.retry("Retry Now")))
        }
        stats.recordMarks(many, at: later.addingTimeInterval(Double(many.count)))
        #expect(stats.marks.count == Statistics.stateLimit)
        #expect(stats.marks.first == many[4])
        #expect(stats.marks.last == many.last)
    }

    /// Ticks come from transitions: an accepted control, a sign-in start, a renewal's outcome and the start of
    /// a problem, each once. A control the machine ignores, and a problem that continues, add nothing.
    /// Checks STA-6.
    @Test func marksAreDerivedFromEachTransition() throws {
        var bench = MachineBench()
        var marks: [HistoryMark] = []
        func send(_ event: Event) -> [Effect] {
            let before = bench.machine
            let effects = bench.send(event)
            marks += HistoryMark.marks(for: event, from: before, to: bench.machine, at: bench.now)
            return effects
        }
        let expiry = bench.now.addingTimeInterval(36_000)
        var status = HelperStatus.connected(startedAt: bench.now, expiresAt: expiry)
        for case .sendHelper(let id, .status) in send(.refresh) { _ = send(.helperReplied(id, .status(status))) }
        _ = send(.passwordRead(.read))
        #expect(marks.isEmpty)
        // Retry Now does nothing while connected, so it is no event.
        _ = send(.retryNow)
        #expect(marks.isEmpty)

        bench.now = expiry
        status.transport = .stopped
        status.tunnel = nil
        status.endSession()
        for case .sendHelper(let id, .status) in send(.refresh) { _ = send(.helperReplied(id, .status(status))) }
        guard case .checkingPath(let check)? = bench.phase else { Issue.record("no path check"); return }
        // The server does not answer: one problem mark, and none for the same problem again.
        let unreachable = PathReport(network: MachineBench.goodPath.network, internet: MachineBench.goodPath.internet,
                                     server: .unreachable(.noAnswer(seconds: 5)))
        _ = send(.pathReported(check.id, unreachable))
        #expect(marks.map(\.kind) == [.problem(.serverUnreachable)])
        _ = send(.clock)
        #expect(marks.count == 1)
        guard case .waiting = bench.phase else { Issue.record("not waiting"); return }
        _ = send(.retryNow)
        #expect(marks.last?.kind == .action(.retry("Retry Now")))
        guard case .checkingPath(let recheck)? = bench.phase else { Issue.record("no recheck"); return }
        _ = send(.pathReported(recheck.id, MachineBench.goodPath))
        #expect(marks.last?.kind == .signInStarted(renewal: true))

        let signIn = try #require(bench.signIn)
        bench.now = expiry.addingTimeInterval(58)
        let session = SignInSession(cookie: "synthetic-cookie", lifetime: 36_000, authenticatedAt: bench.now)
        let start = send(.worker(signIn.id, .session(session)))
        let startID = try #require(start.compactMap { effect -> WorkID<HelperRequestWork>? in
            if case .sendHelper(let id, .start) = effect { return id }
            return nil
        }.first)
        _ = send(.helperReplied(startID, .status(.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000)))))
        guard case .verifying(let verifying)? = bench.phase, let probe = verifying.probe.inFlight else {
            Issue.record("not verifying"); return
        }
        _ = send(.kaistProbed(probe, .answer(11)))
        #expect(marks.last?.kind == .renewal(.scheduled, completedAfter: 58, neededAction: false))
        #expect(marks.last?.title == "Renewal at expiry · completed in 58 s")
        #expect(marks.count == 4)

        _ = send(.disconnect(.saved))
        #expect(marks.last?.kind == .action(.end(.disconnect)))
        #expect(marks.last?.title == "You chose Disconnect")
    }
}
