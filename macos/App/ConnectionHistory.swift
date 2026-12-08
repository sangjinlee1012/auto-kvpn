// Interactive history inspection. A selected wall-clock time remains fixed across display refreshes.
import SwiftUI

/// The same outcome labels and reading order in live History and saved Activity.
struct ConnectionCountsRow: View {
    let counts: ConnectionCounts

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            count("Recovered automatically", counts.automaticRecoveries)
            count("Recovered after your action", counts.recoveriesAfterAction)
            count("Completed renewals", counts.completedRenewals)
        }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted()).textRole(.figure)
            Text(title).textRole(.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        case .needsAttention: return "Awaiting your action"
        case .inactive: return "Off or asleep"
        }
    }

    var color: Color {
        switch self {
        case .connected: return Palette.connected
        case .recovering: return Palette.attention
        case .needsAttention: return Palette.failure
        case .inactive: return Palette.inactive
        }
    }
}

struct ConnectionTimeline: View {
    let statistics: Statistics
    let at: Date
    let period: HistoryPeriod
    /// The period's summary, such as the last recovery, shown under the hint while nothing is pointed at or
    /// selected. At most `HistoryTimelineText.mostLines - 1` lines.
    let summary: [String]
    /// The selected time, held by the status model, so the panel and the window show one selection.
    @Binding var selectedTime: Date?
    @State private var dragWindowEnd: Date?
    /// The pointer's position over the bar, in points. The tick under it draws highlighted, and its events show
    /// instead of the selection while hovering.
    @State private var hoverX: Double?
    @State private var width: Double = 0

    /// `pointerX` starts the bar with the pointer that many points from its left edge, as while hovering. The app
    /// starts without, and the view pictures and tests use it.
    init(statistics: Statistics, at: Date, period: HistoryPeriod, selectedTime: Binding<Date?>, summary: [String] = [],
         pointerX: Double? = nil) {
        self.statistics = statistics
        self.summary = summary
        self.at = at
        self.period = period
        _selectedTime = selectedTime
        _hoverX = State(initialValue: pointerX)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let ticks = HistoryTick.ticks(statistics.marks, endingAt: at, period: period, width: geometry.size.width)
                let hovered = hoverX.flatMap { HistoryTick.tick(at: $0, in: ticks) }
                VStack(spacing: 2) {
                    // The marks' symbols above the bar, so each kind reads without color (STA-6). The tick under
                    // the pointer draws at full contrast.
                    ZStack(alignment: .leading) {
                        Color.clear
                        ForEach(Array(ticks.enumerated()), id: \.offset) { _, tick in
                            Image(systemName: tick.symbol).textRole(.chartLabel)
                                .foregroundStyle(tick == hovered ? AnyShapeStyle(Palette.highlightedTick) : AnyShapeStyle(.secondary))
                                .frame(width: HistoryTick.spacing)
                                .offset(x: tick.x - HistoryTick.spacing / 2)
                        }
                    }.frame(height: 11)
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Palette.panelFill)
                        ForEach(Array(statistics.intervals(at: at, period: period).enumerated()), id: \.offset) { _, interval in
                            Rectangle().fill(interval.state.color)
                                .frame(width: max(1, geometry.size.width * interval.end.timeIntervalSince(interval.start) / period.seconds))
                                .offset(x: geometry.size.width * interval.start.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds)
                        }
                        ForEach(Array(ticks.enumerated()), id: \.offset) { _, tick in
                            Rectangle().fill(tick == hovered ? Palette.highlightedTick : Palette.historyTick)
                                .frame(width: 1).offset(x: tick.x)
                        }
                        if let selectedTime, selectedTime >= at.addingTimeInterval(-period.seconds), selectedTime <= at {
                            Rectangle().fill(Palette.selection).frame(width: 2)
                                .offset(x: min(geometry.size.width - 2, x(of: selectedTime, width: geometry.size.width)))
                        }
                    }
                    .frame(height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.outline))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if dragWindowEnd == nil { dragWindowEnd = at }
                    // A click on a tick selects the tick's time, so its events show.
                    if let tick = HistoryTick.tick(at: value.location.x, in: ticks), let newest = tick.marks.last {
                        selectedTime = newest.time
                        return
                    }
                    selectedTime = HistoryPoint.time(at: value.location.x / max(1, geometry.size.width),
                                                     endingAt: dragWindowEnd ?? at, period: period)
                }.onEnded { _ in dragWindowEnd = nil })
                .onContinuousHover { phase in
                    if case .active(let location) = phase { hoverX = location.x } else { hoverX = nil }
                }
                .onAppear { width = geometry.size.width }
                .onChange(of: geometry.size.width) { width = $0 }
            }
            .frame(height: 37)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Connection history. Adjust to inspect a time.")
            .accessibilityValue(selectionLines.joined(separator: ". "))
            .accessibilityAdjustableAction { direction in
                let step = period.seconds / 100
                let delta = direction == .increment ? step : -step
                selectedTime = min(at, max(at.addingTimeInterval(-period.seconds), (selectedTime ?? at).addingTimeInterval(delta)))
            }
            HStack {
                Text(ReadingFormat.time(at.addingTimeInterval(-period.seconds), relativeTo: at))
                Spacer()
                Text(ReadingFormat.time(at, relativeTo: at))
            }.textRole(.chartLabel).foregroundStyle(.secondary)
            // The selection area is a slot (STA-18): it keeps the room of the most it shows, a selected time with
            // a merged tick's events, and Clear Selection keeps its place, shown only with a selection. So pointing
            // at a tick, selecting and clearing never move a view or resize the panel.
            HStack(alignment: .top, spacing: 8) {
                ReservedLines(lines: selectionLines, capacity: HistoryTimelineText.mostLines, role: .liveNote)
                    .foregroundStyle(selectedTime == nil && hoveredTick == nil ? .secondary : .primary)
                Button("Clear Selection", action: clearSelection)
                    .inlineAction(.borderless)
                    .fixedSize()
                    .keepsPlace(shown: selectedTime != nil)
            }
            // The color legend, then the symbol key, always shown, so the panel's height does not depend on the ticks.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    legend(.connected)
                    legend(.recovering)
                    legend(.needsAttention)
                    legend(.inactive)
                }
                HStack(spacing: 12) {
                    ForEach(HistoryMark.Sign.allCases, id: \.self) { key($0) }
                }
            }.padding(.top, 2)
        }
        .onChange(of: period) { _ in clearSelection() }
    }

    private func x(of time: Date, width: Double) -> Double {
        width * time.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds
    }

    private func clearSelection() {
        selectedTime = nil
        dragWindowEnd = nil
    }

    private var ticks: [HistoryTick] { HistoryTick.ticks(statistics.marks, endingAt: at, period: period, width: width) }

    private var hoveredTick: HistoryTick? { hoverX.flatMap { HistoryTick.tick(at: $0, in: ticks) } }

    /// The selection line: the time and state at the selection, then the events of a tick under the pointer or
    /// at the selected time.
    private var selectionLines: [String] {
        if let hoveredTick { return HistoryTimelineText.lines(for: hoveredTick, relativeTo: at) }
        guard let selectedTime else { return ["Click the bar or point at a mark to see what happened."] + summary }
        let point = HistoryPoint(time: selectedTime, statistics: statistics, at: at, period: period)
        let state = selectedTime < at.addingTimeInterval(-period.seconds) ? "Outside displayed period" : point.state?.title ?? "No observation"
        var lines = ["\(ReadingFormat.time(point.time, relativeTo: at, seconds: true)) · \(state)"]
        if let tick = HistoryTick.tick(at: x(of: selectedTime, width: width), in: ticks) {
            lines += HistoryTimelineText.lines(for: tick, relativeTo: at)
        }
        return lines
    }

    private func legend(_ state: ObservedState) -> some View {
        HStack(spacing: 4) {
            Circle().fill(state.color).frame(width: 6, height: 6)
            Text(state.title).textRole(.chartLabel)
        }
    }

    /// One entry of the symbol key: a sign's symbol as the bar draws it, and its meaning as text.
    private func key(_ sign: HistoryMark.Sign) -> some View {
        HStack(spacing: 4) {
            Image(systemName: sign.symbol).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(sign.title)
        }.textRole(.chartLabel)
    }
}

/// What a tick shows when clicked or under the pointer: each event with its time, newest first.
enum HistoryTimelineText {
    /// At most this many events are listed, so the panel keeps its size. The rest are counted.
    static let shownEvents = 2
    /// The most lines the selection area shows: a selected time, a merged tick's shown events and the count of
    /// the rest. The area always keeps room for this many.
    static let mostLines = 1 + shownEvents + 1

    static func lines(for tick: HistoryTick, relativeTo now: Date) -> [String] {
        let newest = tick.marks.reversed()
        var lines = newest.prefix(shownEvents).map { "\(ReadingFormat.time($0.time, relativeTo: now, seconds: true)) · \($0.title)" }
        if newest.count > shownEvents { lines.append("and \(newest.count - shownEvents) more") }
        return lines
    }
}
