// The time the views read: the live clock in the app, and one fixed moment where views are drawn to pictures, so
// that a picture drawn twice is the same file.
import SwiftUI

/// Where a view reads the current time. Views read it from the environment, never from `Date()`, so that one
/// setting decides what every view shows as now.
enum ViewClock: Equatable {
    /// The real clock: views that count down or expire are redrawn as it runs.
    case live
    /// One moment that never moves: each timed view is drawn once, as it looks at that moment.
    case fixed(Date)

    var now: Date {
        switch self {
        case .live: return Date()
        case .fixed(let moment): return moment
        }
    }
}

private struct ViewClockKey: EnvironmentKey {
    static let defaultValue = ViewClock.live
}

extension EnvironmentValues {
    var viewClock: ViewClock {
        get { self[ViewClockKey.self] }
        set { self[ViewClockKey.self] = newValue }
    }
}

/// `content` drawn at each date of `schedule` while the clock is live, as a `TimelineView` draws it, or once at the
/// fixed moment.
struct ClockedView<Schedule: TimelineSchedule, Content: View>: View {
    let schedule: Schedule
    @ViewBuilder let content: (Date) -> Content
    @SwiftUI.Environment(\.viewClock) private var clock

    var body: some View {
        switch clock {
        case .live: TimelineView(schedule) { context in content(context.date) }
        case .fixed(let moment): content(moment)
        }
    }
}
