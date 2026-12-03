// What the menu shows about the connection: delays, interruptions and traffic. Kept in memory only.
import Foundation
import Darwin

/// One delay measurement. Nil milliseconds: the probe got no answer.
struct DelaySample: Equatable {
    let time: Date
    let milliseconds: Double?
}

/// Delays to KAIST through the tunnel and to the internet directly, interruptions today and tunnel traffic.
/// The probes run once a minute while the tunnel is configured. History is capped at sixty samples.
struct Statistics {
    static let sampleLimit = 60
    private(set) var kaist: [DelaySample] = []
    private(set) var internet: [DelaySample] = []
    /// When the current tunnel came up. Nil while not connected.
    private(set) var connectedSince: Date?
    /// Times the tunnel was lost and came back today while a connection stayed requested.
    private(set) var interruptionsToday = 0
    /// Longest stretch today without a tunnel while requested and awake. Sleep does not count.
    private(set) var longestGapToday: TimeInterval = 0
    private var gapStart: Date?
    /// A tunnel existed since the connection was requested, so losing it is an interruption.
    private var hadTunnel = false
    private var day: DateComponents?

    mutating func recordKAIST(_ milliseconds: Double?, at time: Date) { append(&kaist, DelaySample(time: time, milliseconds: milliseconds)) }
    mutating func recordInternet(_ milliseconds: Double?, at time: Date) { append(&internet, DelaySample(time: time, milliseconds: milliseconds)) }

    private func append(_ samples: inout [DelaySample], _ sample: DelaySample) {
        samples.removeAll { $0.time <= sample.time.addingTimeInterval(-3600) }
        samples.append(sample)
        if samples.count > Self.sampleLimit { samples.removeFirst(samples.count - Self.sampleLimit) }
    }

    /// Called on every controller state change. A tunnel that comes back after being lost counts as one
    /// interruption, including the reconnection after wake. The first connection after Connect does not.
    mutating func update(connected: Bool, requested: Bool, awake: Bool, at time: Date) {
        let today = Calendar.current.dateComponents([.year, .month, .day], from: time)
        if today != day {
            day = today
            interruptionsToday = 0
            longestGapToday = 0
            if let gapStart { self.gapStart = max(gapStart, Calendar.current.startOfDay(for: time)) }
        }
        if connected {
            if let gapStart {
                interruptionsToday += 1
                longestGapToday = max(longestGapToday, time.timeIntervalSince(gapStart))
                self.gapStart = nil
            }
            if connectedSince == nil { connectedSince = time }
            hadTunnel = true
            return
        }
        connectedSince = nil
        guard requested else { gapStart = nil; hadTunnel = false; return }
        // Sleep pauses a gap: the time asleep is not an outage the person would notice.
        if !awake {
            if let gapStart { longestGapToday = max(longestGapToday, time.timeIntervalSince(gapStart)) }
            gapStart = nil
            return
        }
        if gapStart == nil && hadTunnel { gapStart = time }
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
