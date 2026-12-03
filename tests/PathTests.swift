// Which link of the path is named, and what the statistics count. Pure checks, no probes run.
import Foundation
import Testing
@testable import KVPNCore

struct PathTests {
    @Test func dnsHealthRequiresAnAnswerToTheActualQuestion() {
        // kaist.ac.kr A IN with one IPv4 answer, encoded independently of the probe.
        let query: [UInt8] = [0x12, 0x34, 0x01, 0, 0, 1, 0, 0, 0, 0, 0, 0,
                             5, 107, 97, 105, 115, 116, 2, 97, 99, 2, 107, 114, 0, 0, 1, 0, 1]
        let response: [UInt8] = [0x12, 0x34, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0,
                                5, 107, 97, 105, 115, 116, 2, 97, 99, 2, 107, 114, 0, 0, 1, 0, 1,
                                0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 1]
        #expect(Probe.isDNSAnswer(response, to: query))
        for (index, value): (Int, UInt8) in [(0, 0x99), (2, 0x83), (3, 0x82), (7, 0), (13, 120)] {
            var invalid = response
            invalid[index] = value
            #expect(!Probe.isDNSAnswer(invalid, to: query))
        }
        #expect(!Probe.isDNSAnswer(Array(response.prefix(12)), to: query))
    }

    let time = Date(timeIntervalSince1970: 10_000)
    let wifi = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"])

    @Test func aWorkingPathHasNoFinding() {
        let report = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
        #expect(report.finding == nil)
    }

    @Test func theFirstBrokenLinkIsNamed() {
        #expect(PathReport(network: nil).finding?.link == .network)
        #expect(PathReport(network: wifi, internet: .captivePortal).finding?.fix == .signInPage)
        #expect(PathReport(network: wifi, internet: .unreachable).finding?.waiting == true)
        let blocked = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .unreachable)
        #expect(blocked.finding?.link == .server)
        #expect(blocked.finding?.waiting == true)
    }

    @Test func aDockOnAnotherPortIsExplainedByTheServiceThatHoldsTheSettings() {
        // The office Ethernet appears as a new service with no saved DNS when the dock moves to another Mac port.
        var dock = NetworkObservation(service: "Thunderbolt Ethernet Slot 0 2", interface: "en7", address: "192.0.2.20")
        dock.siblingWithSettings = "Thunderbolt Ethernet Slot 0"
        dock.siblingDNS = ["198.51.100.1", "198.51.100.2"]
        let finding = PathReport(network: dock, internet: .noDNSServer).finding
        #expect(finding?.link == .internet)
        #expect(finding?.fix == .networkSettings)
        #expect(finding?.sentence.contains("“Thunderbolt Ethernet Slot 0” has 198.51.100.1 and 198.51.100.2 saved") == true)
        dock.address = nil
        #expect(PathReport(network: dock).finding?.sentence.contains("Its saved settings are on") == true)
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

    @Test func delaySamplesKeepTheLastHour() {
        var statistics = Statistics()
        for minute in 0..<90 { statistics.recordKAIST(Double(minute), at: time.addingTimeInterval(Double(minute) * 60)) }
        #expect(statistics.kaist.count == Statistics.sampleLimit)
        #expect(statistics.kaist.first?.milliseconds == 30)
    }

    @Test func oldDelaySamplesExpireAfterALongSleep() {
        var statistics = Statistics()
        statistics.recordKAIST(12, at: time)
        statistics.recordKAIST(15, at: time.addingTimeInterval(7200))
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
}
