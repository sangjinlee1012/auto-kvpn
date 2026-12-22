// Interactive history inspection. A selected wall-clock time remains fixed across display refreshes.
import SwiftUI

/// The same outcome labels and reading order in live History and saved Activity.
struct ConnectionCountsRow: View {
    let counts: ConnectionCounts

    var body: some View {
        // Each count takes its label's own width and the room left is shared between them, so the longest label
        // keeps one line in the panel, the narrowest surface.
        HStack(alignment: .top, spacing: 0) {
            count("Recovered automatically", counts.automaticRecoveries)
            Spacer(minLength: 8)
            count("Recovered after your action", counts.recoveriesAfterAction)
            Spacer(minLength: 8)
            count("Completed renewals", counts.completedRenewals)
        }
    }

    private func count(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.formatted()).textRole(.figure)
            Text(title).textRole(.note).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.formatted())
    }
}

/// The observed state at one time of the history bar, nil where nothing was observed.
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
        case .helpPossible: return StatusLook.helpPossible.name
        case .needsAttention: return StatusLook.actionRequired.name
        case .inactive: return "Off or asleep"
        }
    }

    var color: Color {
        switch self {
        case .connected: return Palette.connected
        case .recovering: return Palette.progress
        case .helpPossible: return Palette.attentionMark
        case .needsAttention: return Palette.failure
        case .inactive: return Palette.inactive
        }
    }
}

/// The history bar of a period: the observed states, the event ticks, and the lines under it for the point
/// pointed at or selected.
struct ConnectionTimeline: View {
    let statistics: Statistics
    let at: Date
    let period: HistoryPeriod
    /// The period's summary, such as the last recovery, shown under the hint while nothing is pointed at or
    /// selected. At most `HistoryInspection.mostLines - 1` lines.
    let summary: [String]
    /// The selected time, held by the status model, so the panel and the window show one selection.
    @Binding var selectedTime: Date?
    @State private var dragWindowEnd: Date?
    /// The pointer's position over the bar, in points. The tick under it draws highlighted, and the lines under
    /// the bar preview what a click there would select, instead of the selection, while the pointer is there.
    @State private var hoverX: Double?
    @State private var width: Double = 0

    /// `pointerX` starts the bar with the pointer that many points from its left edge, as while hovering. The app
    /// starts without, and the view pictures and tests use it.
    init(statistics: Statistics, at: Date, period: HistoryPeriod, selectedTime: Binding<Date?>, summary: [String] = [],
         pointerX: Double? = nil, showsAllEvents: Bool = false) {
        self.statistics = statistics
        self.summary = summary
        self.at = at
        self.period = period
        _selectedTime = selectedTime
        _hoverX = State(initialValue: pointerX)
        _showsAllEvents = State(initialValue: showsAllEvents)
    }

    /// The person chose the count line of the selected mark, such as "and 8 more", and sees all its events until
    /// they fold them or select another time.
    @State private var showsAllEvents: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let ticks = HistoryTick.ticks(statistics.marks, endingAt: at, period: period, width: geometry.size.width)
                let hovered = hoverX.flatMap { HistoryTick.tick(at: $0, in: ticks) }
                VStack(spacing: 2) {
                    // The marks' symbols above the bar, so each kind reads without color. The tick under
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
                    // The same point the pointer previews there (`HistoryInspection.time`).
                    selectedTime = HistoryInspection.time(atX: value.location.x, width: geometry.size.width, ticks: ticks,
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
            // The selection area is a slot: it keeps the room of the most it shows, a selected time with
            // a merged tick's events, and Clear Selection keeps its place, shown only with a selection. So pointing
            // at a tick, selecting and clearing never move a view or resize the panel. The count line of a selected
            // mark is the way to all its events: choosing it makes the slot as tall as they need, which is the
            // person's own change, and it keeps that height while the pointer previews other times.
            HStack(alignment: .top, spacing: 8) {
                ReservedLines(lines: shownLines, capacity: max(HistoryInspection.mostLines, showsAllEvents ? selectedLines.count : 0),
                              role: .liveNote, lastAction: hoverX == nil && selectionFolds ? { showsAllEvents.toggle() } : nil)
                    .foregroundStyle(selectedTime == nil && hoverX == nil ? .secondary : .primary)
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
                    legend(.helpPossible)
                    legend(.needsAttention)
                    legend(.inactive, StatusLook.off.name)
                }
                HStack(spacing: 12) {
                    ForEach(HistoryMark.Sign.allCases, id: \.self) { key($0) }
                }
            }.padding(.top, 2)
        }
        .onChange(of: period) { _ in clearSelection() }
        .onChange(of: selectedTime) { _ in showsAllEvents = false }
    }

    private func x(of time: Date, width: Double) -> Double {
        width * time.timeIntervalSince(at.addingTimeInterval(-period.seconds)) / period.seconds
    }

    private func clearSelection() {
        selectedTime = nil
        dragWindowEnd = nil
    }

    /// The lines under the bar: what the point under the pointer would show if clicked, else the selection, else
    /// the hint and the summary.
    private var selectionLines: [String] {
        hoverX == nil ? selectedLines
            : HistoryInspection.lines(pointerX: hoverX, selectedTime: selectedTime, statistics: statistics, at: at, period: period,
                                      width: width, summary: summary)
    }

    /// The lines of the selection alone, with all of a mark's events when the person chose to see them.
    private var selectedLines: [String] {
        HistoryInspection.lines(pointerX: nil, selectedTime: selectedTime, statistics: statistics, at: at, period: period,
                                width: width, summary: summary, allEvents: showsAllEvents)
    }

    /// How many events the selected mark holds, 0 without one.
    private var selectedEventCount: Int {
        guard let selectedTime else { return 0 }
        return HistoryInspection.eventCount(at: selectedTime, statistics: statistics, endingAt: at, period: period, width: width)
    }

    /// Whether the selected mark has more events than its lines list, so its last line folds and unfolds them.
    private var selectionFolds: Bool { selectedEventCount > HistoryInspection.eventLines }

    /// The lines as drawn. Where the last line is the way to all of a selected mark's events, it reads as that
    /// action, "Show all 6 events", in place of the count a preview shows, "and 4 more".
    private var shownLines: [String] {
        var lines = selectionLines
        if hoverX == nil, selectionFolds, !showsAllEvents, !lines.isEmpty {
            lines[lines.count - 1] = "Show all \(selectedEventCount) events"
        }
        return lines
    }

    /// One entry of the color legend, by the state's title or a shorter name that lets the five share one line.
    private func legend(_ state: ObservedState, _ name: String? = nil) -> some View {
        HStack(spacing: 4) {
            Circle().fill(state.color).frame(width: 6, height: 6)
            Text(name ?? state.title).textRole(.chartLabel)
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

/// What a point of the history shows, the one answer for the pointer and the selection. A point
/// is a time on the bar: a click selects it, and the pointer previews exactly what a click there would select.
/// It shows the observed state at that time, then the events of a tick there, newest first.
enum HistoryInspection {
    /// The lines a tick's events have, so the panel keeps its size. A tick with at most this many events lists them
    /// all. One with more lists one fewer and counts the rest in the last line, so a count never takes the room of
    /// the one event it would hide.
    static let eventLines = 3
    /// The most lines the area under the bar shows: the state and a tick's event lines. The area always keeps room
    /// for this many.
    static let mostLines = 1 + eventLines
    /// What the lines say while nothing is pointed at or selected.
    static let hint = "Click the bar or point at it to see the state and what happened."

    /// The time a click at `x` points at, and so the time the pointer there previews: the newest event of a tick
    /// within reach, otherwise the time under `x`. `x` and `width` are in points along the bar.
    static func time(atX x: Double, width: Double, ticks: [HistoryTick], endingAt end: Date, period: HistoryPeriod) -> Date {
        if let tick = HistoryTick.tick(at: x, in: ticks), let newest = tick.marks.last { return newest.time }
        return HistoryPoint.time(at: x / max(1, width), endingAt: end, period: period)
    }

    /// The lines under the bar: the point under the pointer, at `pointerX` points, while there is one, else the
    /// selected time, else the hint and `summary`. The bar is `width` points wide and ends at `end`.
    /// With `allEvents`, a selected mark lists every event and ends with the line that folds them again.
    static func lines(pointerX: Double?, selectedTime: Date?, statistics: Statistics, at end: Date, period: HistoryPeriod,
                      width: Double, summary: [String], allEvents: Bool = false) -> [String] {
        let ticks = HistoryTick.ticks(statistics.marks, endingAt: end, period: period, width: width)
        let pointed = pointerX.map { time(atX: $0, width: width, ticks: ticks, endingAt: end, period: period) }
        guard let time = pointed ?? selectedTime else { return [hint] + summary }
        let start = end.addingTimeInterval(-period.seconds)
        let state = time < start ? "Outside the displayed period"
            : HistoryPoint(time: time, statistics: statistics, at: end, period: period).state?.title ?? "Not observed"
        // "State at", so the state reads as how the connection was, not as an event like the lines below it.
        var lines = ["State at \(ReadingFormat.time(time, relativeTo: end, seconds: true)): \(state)"]
        if let tick = HistoryTick.tick(at: width * time.timeIntervalSince(start) / period.seconds, in: ticks) {
            lines += self.lines(for: tick, relativeTo: end, all: allEvents && pointed == nil)
        }
        return lines
    }

    /// How many events the mark at `time` holds, 0 where there is none.
    static func eventCount(at time: Date, statistics: Statistics, endingAt end: Date, period: HistoryPeriod, width: Double) -> Int {
        let ticks = HistoryTick.ticks(statistics.marks, endingAt: end, period: period, width: width)
        let x = width * time.timeIntervalSince(end.addingTimeInterval(-period.seconds)) / period.seconds
        return HistoryTick.tick(at: x, in: ticks)?.marks.count ?? 0
    }

    /// The line that folds a mark's events again after all are shown.
    static let fold = "Show fewer"

    /// A tick's events, each with its time, newest first, in at most `eventLines` lines: all of them, or one line
    /// fewer and a count of the rest, which is then at least two. With `all`, a mark of more events than its lines
    /// lists every one and ends with `fold`.
    static func lines(for tick: HistoryTick, relativeTo now: Date, all: Bool = false) -> [String] {
        let newest = tick.marks.reversed()
        let listed = newest.count <= eventLines ? eventLines : all ? newest.count : eventLines - 1
        var lines = newest.prefix(listed).map { "\(ReadingFormat.time($0.time, relativeTo: now, seconds: true)) · \($0.title)" }
        if newest.count > listed { lines.append("and \(newest.count - listed) more") }
        if all, newest.count > eventLines { lines.append(fold) }
        return lines
    }
}
