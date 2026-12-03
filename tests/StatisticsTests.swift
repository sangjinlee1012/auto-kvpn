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

    @Test func renewalsRequireAVerifiedNewSessionAfterExpiryAndContinuousIntent() {
        var stats = Statistics(startedAt: time)
        let expiry = time.addingTimeInterval(36000)
        stats.verifiedSession(expiresAt: expiry, at: time)
        stats.verifiedSession(expiresAt: expiry, at: time.addingTimeInterval(200))
        #expect(stats.renewals == 0) // Re-adoption and recovery of the same cookie.
        stats.verifiedSession(expiresAt: expiry.addingTimeInterval(36000), at: expiry.addingTimeInterval(30))
        #expect(stats.renewals == 1)
        #expect(stats.lastRenewalAt == expiry.addingTimeInterval(30))
        stats.endSessionContinuity()
        stats.verifiedSession(expiresAt: expiry.addingTimeInterval(108000), at: expiry.addingTimeInterval(72000))
        #expect(stats.renewals == 1) // Explicit Stop and later Connect are not renewal.
        stats.accountChanged()
        stats.verifiedSession(expiresAt: expiry.addingTimeInterval(180000), at: expiry.addingTimeInterval(144000))
        #expect(stats.renewals == 1)
    }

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

    @Test func manualRetryDoesNotBecomeAnAutomaticRecovery() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(10))
        stats.noteIntervention()
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(20))
        #expect(stats.recoveriesNeedingAttention == 1)
        #expect(stats.automaticRecoveries == 0)
    }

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

    @Test func selectedPeriodsFilterEventsChecksAndComparisonsTogether() {
        var stats = Statistics(startedAt: time)
        stats.update(connected: true, requested: true, awake: true, at: time)
        stats.update(connected: false, requested: true, awake: true, at: time.addingTimeInterval(30))
        stats.update(connected: true, requested: true, awake: true, at: time.addingTimeInterval(60))
        stats.recordKAIST(30, at: time.addingTimeInterval(60))
        stats.recordComparison(RouteComparison(time: time.addingTimeInterval(60), destination: "192.0.2.53", viaVPN: 30, direct: 10))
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
}
