// Expanded readings for the status panel. The controller and Statistics own the measurements.
import SwiftUI

struct PerformanceDetails: View {
    let snapshot: StatusSnapshot
    let period: HistoryPeriod
    let compare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RouteComparisonReading(snapshot: snapshot, period: period, compare: compare)
            Divider()
            HStack {
                Text("Routine checks").font(.subheadline.weight(.semibold))
                Spacer()
                Text(period.rawValue).font(.caption).foregroundStyle(.secondary)
            }
            ProbeReading(title: "KAIST DNS", route: "Through KVPN",
                         summary: ProbeSummary(snapshot.statistics.kaist, at: snapshot.capturedAt, period: period))
            ProbeReading(title: "Connectivity check", route: "Apple service outside KVPN",
                         summary: ProbeSummary(snapshot.statistics.internet, at: snapshot.capturedAt, period: period))
            Text("Low <100 ms · Moderate 100–199 ms · High ≥200 ms")
                .font(.caption).foregroundStyle(.secondary)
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
                Text("Route comparison").font(.subheadline.weight(.semibold))
                Spacer()
                Button(snapshot.display.comparing ? "Comparing…" : "Compare Routes", action: compare)
                    .disabled(!snapshot.display.actions.contains(.compareRoutes)).controlSize(.small)
            }
            if let latest = samples.last {
                routeResult(latest)
                HStack(alignment: .top, spacing: 12) {
                    figure("Via KVPN", latest.viaVPN.map(ReadingFormat.delay) ?? "Failed")
                    figure("Direct", latest.direct.map(ReadingFormat.delay) ?? "Failed")
                    if differences.count >= 3, let typical = Statistics.median(differences) {
                        figure("Typical · \(period.rawValue)", difference(typical))
                    }
                }
                let time = ReadingFormat.time(latest.time, relativeTo: snapshot.capturedAt, seconds: true)
                Text("\(differences.count)/\(samples.count) matched pairs · DNS \(latest.destination) · \(time)")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No comparisons in \(period.rawValue).").font(.callout).foregroundStyle(.secondary)
            }
            if let message = snapshot.display.comparisonNote { Text(message).font(.callout) }
            Text(snapshot.display.connection == .connected
                 ? "Compares DNS response delay to the same server on both routes."
                 : "Connect to compare the routes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func routeResult(_ result: RouteComparison) -> some View {
        if let value = result.extraMilliseconds {
            Text(value == 0 ? "Same measured delay" : "\(difference(value)) through KVPN")
                .font(.title3.weight(.medium).monospacedDigit())
        } else {
            Text(result.viaVPN == nil ? "VPN check failed. Comparison unavailable."
                 : "Direct check failed. Comparison unavailable.")
                .font(.callout)
        }
    }

    private func difference(_ milliseconds: Double) -> String {
        if milliseconds == 0 { return "Same delay" }
        return ReadingFormat.delay(abs(milliseconds)) + (milliseconds > 0 ? " more" : " less")
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit())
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
                Text(title).fontWeight(.medium)
                Spacer()
                if let delay = summary.latest?.milliseconds {
                    Text("\(ReadingFormat.delay(delay)) · \(summary.interpretation)").monospacedDigit()
                } else {
                    Text(summary.interpretation)
                }
            }.font(.callout)
            Text(route).font(.caption).foregroundStyle(.secondary)
            Text(history).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var history: String {
        var readings: [String] = []
        if summary.answered >= 3, let median = summary.median {
            readings.append("Typical \(ReadingFormat.delay(median))")
        }
        readings.append(summary.samples.isEmpty ? "No checks in this period" : "\(summary.answered)/\(summary.samples.count) answered")
        if let latest = summary.latest {
            readings.append("Last checked \(ReadingFormat.time(latest.time, relativeTo: summary.at, seconds: true))")
        }
        return readings.joined(separator: " · ")
    }
}

struct ConnectionDetails: View {
    let snapshot: StatusSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                Text("Connection").font(.subheadline.weight(.semibold)).gridCellColumns(2)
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
                Text("Today").font(.subheadline.weight(.semibold)).gridCellColumns(2).padding(.top, 6)
                row("Recovered interruptions", String(snapshot.statistics.interruptionsToday))
                row("Longest observed gap", ReadingFormat.duration(snapshot.statistics.longestGapToday))
            }
            .font(.callout)
            Text(snapshot.traffic != nil
                 ? "Traffic totals reset with the tunnel. Observed gaps exclude sleep."
                 : "Observed gaps exclude sleep.")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(value).monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func milestone(_ date: Date) -> String {
        ReadingFormat.time(date, relativeTo: snapshot.capturedAt, includeDate: true)
    }
}
