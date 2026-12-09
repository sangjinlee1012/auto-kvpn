// The one owner of how Auto KVPN's views hold content whose amount changes, and of its framed lists.
//
// Slots (STA-18). Within one connection state and one structural choice, such as a tab, an open section or a
// history period, what changes on its own or under the pointer never moves another view or resizes a window or
// the panel: a hovered or selected history tick, a readiness check that answers, a fix button that appears, a
// result or feedback sentence, a recovery that is recorded. So each such place is a slot that keeps the room of
// the most it shows: `ReservedLines` for lines of text, `FeedbackSentence` for feedback in the place of a resting line, `keepsPlace(shown:)` for a control that comes and goes,
// and `reservesInlineActionHeight()` for a row of text that may gain an inline action. Only a structural change,
// such as a new connection state or opening a section, changes a size.
//
// Feedback. A sentence that reports what a person's action did, such as "Saved." or a test notification's result,
// has one lifetime, `Feedback.lifetime`, and sits in a slot, so it never moves a view when it appears or ends.
//
// Framed lists. A list of unbounded length inside other content, such as Activity's entries or the diagnostic
// messages, sits in a frame as macOS draws a bordered list: the control background, a 1-point separator-colored
// border with rounded corners, and rows inset inside it with a separator between them. So a row cut by scrolling
// is cut by the frame, and the text above and below reads as outside the list. A short list that does not scroll,
// such as Recent Problems, takes the same frame.
import SwiftUI

/// Lines of text in a slot that always has the height of `capacity` lines of `role`, whatever it shows. Each line
/// is one line high: a longer one shrinks a little, then is shortened in its middle.
struct ReservedLines: View {
    let lines: [String]
    let capacity: Int
    let role: TextRole
    /// Given when the last line is a way to more, such as "and 8 more": the line then draws as a link-like inline
    /// action that runs this.
    var lastAction: (() -> Void)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            column(Array(repeating: "M", count: capacity)).hidden().accessibilityHidden(true)
            column(Array(lines.prefix(capacity)), lastAction: lastAction)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func column(_ texts: [String], lastAction: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(texts.enumerated()), id: \.offset) { index, line in
                if let lastAction, index == texts.count - 1 {
                    // The line's own room, so a line that becomes an action does not change the slot's height.
                    Text(line).textRole(role).lineLimit(1).hidden().accessibilityHidden(true)
                        .overlay(alignment: .leading) { Button(line, action: lastAction).inlineAction(.borderless).fixedSize() }
                } else {
                    Text(line).textRole(role).lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle)
                }
            }
        }
    }
}

/// A sentence in a slot that always has the height of `capacity` wrapped lines of `role`, such as Account's
/// result, which is empty until the person saves.
struct ReservedSentence: View {
    let text: String
    let capacity: Int
    let role: TextRole

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(Array(repeating: "M", count: capacity).joined(separator: "\n")).textRole(role)
                .hidden().accessibilityHidden(true)
            // An empty text is a little taller than a line, so it is left out rather than drawn empty.
            if !text.isEmpty { Text(text).textRole(role).lineLimit(capacity) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sentence that reports what a person's last action in one place did, such as "Saved." in Account, the result
/// of Setup's test notification, a comparison that could not run, or Activity that could not be cleared. The one
/// owner of when such a sentence ends, so that a report of a past action is never read later as the present:
/// - the next action in the same place replaces it, and its time starts again;
/// - leaving its place ends it: another Settings tab, the Settings window closing, or the status panel opening again;
/// - it ends `lifetime` seconds after it appeared.
struct Feedback: Equatable {
    /// Seconds a feedback sentence stays: long enough to read it after looking back from a macOS dialog or a
    /// banner, short enough that it is gone before the place is looked at again for another reason.
    static let lifetime: TimeInterval = 60

    let text: String
    /// When the action reported it.
    let since: Date

    /// Whether the sentence still shows at `now`.
    func isCurrent(at now: Date) -> Bool { now >= since && now.timeIntervalSince(since) < Self.lifetime }

    /// When the sentence ends by itself.
    var ends: Date { since.addingTimeInterval(Self.lifetime) }

    /// The dates a view that shows the sentence draws at: when it appeared and when it ends. A timeline whose only
    /// date lies ahead draws its first entry at that date, at which the sentence has ended, so it never showed.
    var dates: [Date] { [since, ends] }
}

/// A feedback sentence drawn in the place of `resting`, a line that is there anyway, while the feedback is current,
/// and gone when its time ends, without waiting for another redraw. The place keeps the resting line's own size,
/// so feedback never moves a view (STA-18) and no room waits empty for it: a slot that rests empty between rows
/// reads as a hole in the page. Feedback longer than the resting line's room shrinks a little, then is shortened
/// at its end, so only short sentences go here.
struct FeedbackSentence: View {
    let feedback: Feedback?
    let resting: String
    let role: TextRole
    /// The feedback's color when it differs from the resting line's, such as a failure's.
    var tint: Color?

    var body: some View {
        TimelineView(.explicit(feedback?.dates ?? [])) { context in
            let current = feedback.flatMap { $0.isCurrent(at: context.date) ? $0.text : nil }
            Text(resting).textRole(role).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .keepsPlace(shown: current == nil)
                .overlay(alignment: .topLeading) {
                    if let current, let tint {
                        Text(current).textRole(role).minimumScaleFactor(0.85).foregroundStyle(tint)
                    } else if let current {
                        Text(current).textRole(role).minimumScaleFactor(0.85)
                    }
                }
        }
    }
}

/// A feedback sentence at the end of its page, where no line rests that it could stand in for and its sentences
/// may be long, such as Account's result with a Keychain error. It keeps the room of `capacity` wrapped lines
/// below the page's last control, where empty room reads as the page's margin.
struct PageEndFeedback: View {
    let feedback: Feedback?
    let capacity: Int
    let role: TextRole

    var body: some View {
        TimelineView(.explicit(feedback?.dates ?? [])) { context in
            let current = feedback.flatMap { $0.isCurrent(at: context.date) ? $0.text : nil }
            ReservedSentence(text: current ?? "", capacity: capacity, role: role)
        }
    }
}

extension View {
    /// Shows this view when `shown`, and otherwise keeps its room empty, so its neighbours never move. A hidden
    /// control cannot be clicked or reached by VoiceOver.
    func keepsPlace(shown: Bool) -> some View {
        opacity(shown ? 1 : 0).disabled(!shown).accessibilityHidden(!shown)
    }

    /// A row of text that is at least as tall as an inline action, so an action that appears in it, such as a
    /// readiness fix, does not make the row taller.
    func reservesInlineActionHeight() -> some View {
        ZStack(alignment: .leading) {
            Button(" ") {}.inlineAction().hidden().accessibilityHidden(true)
            self
        }
    }

    /// The frame of a list inside other content: the control background, rounded corners and a 1-point border.
    func listFrame() -> some View {
        background(Palette.listBackground)
            .clipShape(RoundedRectangle(cornerRadius: ListFrame.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: ListFrame.cornerRadius).strokeBorder(Palette.listBorder))
    }
}

/// The measures of a framed list, in points.
enum ListFrame {
    static let cornerRadius: CGFloat = 6
    /// The rows' inset from the frame on the leading and trailing sides.
    static let inset: CGFloat = 10
    /// The space above the first row and below the last.
    static let verticalInset: CGFloat = 4
}

/// A list of unbounded length in its frame, scrolling inside it. `rows` are drawn in order with a separator
/// between each two. A change of `topRequest`, such as a new page, scrolls back to the top.
struct FramedList<Row: Identifiable, RowView: View>: View {
    let rows: [Row]
    var topRequest = 0
    @ViewBuilder let row: (Row) -> RowView

    var body: some View {
        ScrollArea(margin: ListFrame.inset, topRequest: topRequest) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider() }
                    row(item)
                }
            }
            .padding(.vertical, ListFrame.verticalInset)
        }
        .listFrame()
    }
}

/// Text of unbounded length in a list's frame, such as the diagnostic messages, scrolling inside it.
struct FramedText<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollArea(margin: ListFrame.inset) {
            content().padding(.vertical, ListFrame.inset)
        }
        .listFrame()
    }
}
