// Interactive history inspection. A selected wall-clock time remains fixed across display refreshes.
import SwiftUI

/// The same outcome labels and reading order in live History and saved Activity.
struct ConnectionCountsRow: View {
    let counts: ConnectionCounts

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            count("Recovered automatically", counts.automaticRecoveries)
            count("Recovered after action", counts.recoveriesAfterAction)
            count("Completed renewals", counts.completedRenewals)
        }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted()).font(.title3.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.formatted())
    }
}

struct HistoryPoint {
    let time: Date
    let state: ObservedState?

    init(time: Date, statistics: Statistics, at end: Date, period: HistoryPeriod) {
        self.time = time
        state = statistics.intervals(at: end, period: period).last {
            time >= $0.start && (time < $0.end || time == end && $0.end == end)
        }?.state
    }

    static func time(at fraction: Double, endingAt end: Date, period: HistoryPeriod) -> Date {
        end.addingTimeInterval((min(1, max(0, fraction)) - 1) * period.seconds)
    }
}

extension ObservedState {
    var title: String {
        switch self {
        case .connected: return "Connected"
        case .recovering: return "Recovering"
        case .needsAttention: return "Awaiting action"
        case .inactive: return "Off/asleep"
        }
    }

    var color: Color {
        switch self {
        case .connected: return .green
        case .recovering: return .orange
        case .needsAttention: return .red
        case .inactive: return .secondary.opacity(0.5)
        }
    }
}

struct ConnectionTimeline: View {
    let statistics: Statistics
    let at: Date
    let period: HistoryPeriod
    @State private var selectedTime: Date?
    @State private var dragWindowEnd: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.08))
                    ForEach(Array(statistics.intervals(at: at, period: period).enumerated()), id: \.offset) { _, interval in
                        Rectangle().fill(interval.state.color)
                            .frame(width: max(1, geometry.size.width * interval.end.timeIntervalSince(interval.start) / period.seconds))
                            .offset(x: geometry.size.width * interval.start.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds)
                    }
                    if let selectedTime, selectedTime >= at.addingTimeInterval(-period.seconds), selectedTime <= at {
                        Rectangle().fill(Color.primary).frame(width: 2)
                            .offset(x: min(geometry.size.width - 2, geometry.size.width * selectedTime.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if dragWindowEnd == nil { dragWindowEnd = at }
                    selectedTime = HistoryPoint.time(at: value.location.x / max(1, geometry.size.width),
                                                     endingAt: dragWindowEnd ?? at, period: period)
                }.onEnded { _ in dragWindowEnd = nil })
            }
            .frame(height: 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Connection history. Adjust to inspect a time.")
            .accessibilityValue(selectionText)
            .accessibilityAdjustableAction { direction in
                let step = period.seconds / 100
                let delta = direction == .increment ? step : -step
                selectedTime = min(at, max(at.addingTimeInterval(-period.seconds), (selectedTime ?? at).addingTimeInterval(delta)))
            }
            HStack {
                Text(ReadingFormat.time(at.addingTimeInterval(-period.seconds), relativeTo: at))
                Spacer()
                Text(ReadingFormat.time(at, relativeTo: at))
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(selectionText).font(.caption.monospacedDigit())
                    .foregroundStyle(selectedTime == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if selectedTime != nil {
                    Button("Clear Selection", action: clearSelection)
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .fixedSize()
                }
            }
            .frame(minHeight: 18)
            HStack(spacing: 12) {
                legend(.connected)
                legend(.recovering)
                legend(.needsAttention)
                legend(.inactive)
            }.padding(.top, 2)
        }
        .onChange(of: period) { _ in clearSelection() }
    }

    private func clearSelection() {
        selectedTime = nil
        dragWindowEnd = nil
    }

    private var selectionText: String {
        guard let selectedTime else { return "Click or drag the bar to inspect a time." }
        let point = HistoryPoint(time: selectedTime, statistics: statistics, at: at, period: period)
        let state = selectedTime < at.addingTimeInterval(-period.seconds) ? "Outside displayed period" : point.state?.title ?? "No observation"
        return "\(ReadingFormat.time(point.time, relativeTo: at, seconds: true)) · \(state)"
    }

    private func legend(_ state: ObservedState) -> some View {
        HStack(spacing: 4) {
            Circle().fill(state.color).frame(width: 6, height: 6)
            Text(state.title).font(.caption2)
        }
    }
}
