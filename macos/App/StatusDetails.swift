// Expanded readings for the status panel. The controller and Statistics own the measurements.
import SwiftUI

/// The Performance section: the routine checks' delays and the route comparison (STA-9).
struct PerformanceDetails: View {
    let snapshot: StatusSnapshot
    let period: HistoryPeriod
    let compare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RouteComparisonReading(snapshot: snapshot, period: period, compare: compare)
            Divider()
            HStack {
                Text("Routine checks").textRole(.subheading)
                Spacer()
                Text(period.spanTitle).textRole(.note).foregroundStyle(.secondary)
            }
            ProbeReading(title: "KAIST DNS", route: "Through KVPN",
                         summary: ProbeSummary(snapshot.statistics.kaist, at: snapshot.capturedAt, period: period))
            ProbeReading(title: "Connectivity check", route: "Apple service outside KVPN",
                         summary: ProbeSummary(snapshot.statistics.internet, at: snapshot.capturedAt, period: period))
            Text("Low <100 ms · Moderate 100–199 ms · High ≥200 ms")
                .textRole(.note).foregroundStyle(.secondary)
        }
    }
}

/// A fair comparison needs a successful matched pair. Negative differences remain visible.
private struct RouteComparisonReading: View {
    let snapshot: StatusSnapshot
    let period: HistoryPeriod
    let compare: () -> Void

    var body: some View {
        let samples = snapshot.statistics.routeComparisons(in: period, at: snapshot.capturedAt)
        let differences = samples.compactMap(\.extraMilliseconds)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Route comparison").textRole(.subheading)
                Spacer()
                Button(snapshot.display.comparing ? "Comparing…" : "Compare Routes", action: compare)
                    .inlineAction().disabled(!snapshot.display.actions.contains(.compareRoutes))
            }
            if let latest = samples.last {
                routeResult(latest)
                HStack(alignment: .top, spacing: 12) {
                    figure("Via KVPN", latest.viaVPN.milliseconds.map(ReadingFormat.delay) ?? "No answer")
                    figure("Direct", latest.direct.milliseconds.map(ReadingFormat.delay) ?? "No answer")
                    if differences.count >= 3, let median = Statistics.median(differences) {
                        figure("Median · \(period.span)", difference(median))
                    }
                }
                let time = ReadingFormat.time(latest.time, relativeTo: snapshot.capturedAt, seconds: true)
                Text("\(differences.count)/\(samples.count) matched pairs · DNS \(latest.destination) · \(time)")
                    .textRole(.note).foregroundStyle(.secondary)
            } else {
                Text("No comparisons in the \(period.span).").textRole(.sentence).foregroundStyle(.secondary)
            }
            // A request that could not compare says why in place of the explanation, for its lifetime (`Feedback`).
            FeedbackSentence(feedback: snapshot.display.comparisonNote,
                             resting: snapshot.display.connection == .connected
                                 ? "Compares DNS response delay to the same server on both routes."
                                 : "Connect to compare the routes.",
                             role: .note)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func routeResult(_ result: RouteComparison) -> some View {
        if let value = result.extraMilliseconds {
            Text(value == 0 ? "Same measured delay" : "\(difference(value)) through KVPN")
                .textRole(.figure)
        } else {
            // The reason each route gave no answer, as the probe observed it (PRG-3).
            Text((result.failures + ["Comparison unavailable."]).joined(separator: " "))
                .textRole(.sentence).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func difference(_ milliseconds: Double) -> String {
        if milliseconds == 0 { return "Same delay" }
        return ReadingFormat.delay(abs(milliseconds)) + (milliseconds > 0 ? " more" : " less")
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).textRole(.note).foregroundStyle(.secondary)
            Text(value).textRole(.value)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Each probe shows its own response, endpoint and observation time.
private struct ProbeReading: View {
    let title: String
    let route: String
    let summary: ProbeSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).textRole(.itemTitle)
                Spacer()
                if let delay = summary.latest?.milliseconds {
                    Text("\(ReadingFormat.delay(delay)) · \(summary.interpretation)").textRole(.value)
                } else {
                    Text(summary.interpretation)
                }
            }.textRole(.sentence)
            Text(route).textRole(.note).foregroundStyle(.secondary)
            Text(history).textRole(.note).foregroundStyle(.secondary)
        }
    }

    private var history: String {
        var readings: [String] = []
        if summary.answered >= 3, let median = summary.median {
            readings.append("Median \(ReadingFormat.delay(median))")
        }
        readings.append(summary.samples.isEmpty ? "No checks in this period" : "\(summary.answered)/\(summary.samples.count) answered")
        if let latest = summary.latest {
            readings.append("Last checked \(ReadingFormat.time(latest.time, relativeTo: summary.at, seconds: true))")
        }
        return readings.joined(separator: " · ")
    }
}

/// The connection details section: the network, the VPN address, how long connected, the last renewal, the VPN
/// traffic, and today's recovered interruptions and longest gap.
struct ConnectionDetails: View {
    let snapshot: StatusSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                Text("Connection").textRole(.subheading).gridCellColumns(2)
                row("Network", snapshot.network ?? "Not checked")
                row("VPN address", snapshot.address ?? "Unavailable")
                if let start = snapshot.statistics.connectedSince {
                    row("Connected for", ReadingFormat.duration(snapshot.capturedAt.timeIntervalSince(start)))
                }
                row("First observed", snapshot.statistics.firstConnectedAt.map(milestone) ?? "None yet")
                row("Last renewal", snapshot.statistics.lastRenewalAt.map(milestone) ?? "None observed")
                if let traffic = snapshot.traffic {
                    row("VPN traffic", "\(ReadingFormat.bytes(traffic.received)) received · \(ReadingFormat.bytes(traffic.sent)) sent")
                }
                Text("Today").textRole(.subheading).gridCellColumns(2).padding(.top, 6)
                row("Recovered interruptions", String(snapshot.statistics.interruptionsToday))
                row("Longest observed gap", ReadingFormat.duration(snapshot.statistics.longestGapToday))
            }
            .textRole(.sentence)
            Text(snapshot.traffic != nil
                 ? "Traffic totals reset with the tunnel. Observed gaps exclude sleep."
                 : "Observed gaps exclude sleep.")
                .textRole(.note).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(value).textRole(.value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func milestone(_ date: Date) -> String {
        ReadingFormat.time(date, relativeTo: snapshot.capturedAt, includeDate: true)
    }
}
