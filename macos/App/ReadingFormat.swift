// How readings, durations and times read in the app: one owner of their units and forms, so the panel, Setup,
// Activity and the sentences of problems write each the same way.
import Foundation

/// Human-readable units shared by the menu and its details. Machine output keeps its stated base units.
enum ReadingFormat {
    static func delay(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite, milliseconds >= 0 else { return "Unavailable" }
        if milliseconds >= 999.5 { return String(format: "%.1f s", milliseconds / 1000) }
        if milliseconds < 1 { return String(format: "%.1f ms", milliseconds) }
        return "\(Int(milliseconds.rounded())) ms"
    }

    static func bytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        let displayed = formatter.string(fromByteCount: Int64(clamping: bytes))
        return bytes > UInt64(Int64.max) ? "> " + displayed : displayed
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded(.down)))
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        let hours = seconds / 3600
        return "\(hours) h \((seconds % 3600) / 60) min"
    }

    /// How long ago something happened, in its largest whole unit: "40 s", "12 min", "9 h", "3 days".
    static func age(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded(.down)))
        if seconds < 60 { return "\(seconds) s" }
        if seconds < 3600 { return "\(seconds / 60) min" }
        if seconds < 86400 { return "\(seconds / 3600) h" }
        let days = seconds / 86400
        return days == 1 ? "1 day" : "\(days) days"
    }

    /// A short action deadline shows seconds so 1 min 59 s does not look like one minute.
    static func countdown(_ remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        if seconds < 60 { return "\(seconds) s" }
        return "\(seconds / 60) min \(seconds % 60) s"
    }

    /// Show local clock time for live readings and dates for milestones and other days.
    static func time(_ date: Date, relativeTo now: Date, seconds: Bool = false, includeDate: Bool = false,
                     calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let clock = seconds ? "HH:mm:ss" : "HH:mm"
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) {
            formatter.dateFormat = "MMM d, yyyy, " + clock
        } else if includeDate || !calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "MMM d, " + clock
        } else {
            formatter.dateFormat = clock
        }
        return formatter.string(from: date)
    }
}
