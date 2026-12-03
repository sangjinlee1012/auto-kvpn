// Which link of the path is named, and what the statistics count. Pure checks, no probes run.
import Foundation
import Testing
@testable import KVPNCore

struct PathTests {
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
}
