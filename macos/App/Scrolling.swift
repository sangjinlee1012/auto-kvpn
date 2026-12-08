// The one owner of scrolling in Auto KVPN's windows and panel (STA-17).
//
// Where content scrolls, the scroller never covers content. A scroller is either an overlay, drawn over the scroll
// area's trailing edge while scrolling, or a legacy scroller, always shown when "Show scroll bars" is Always or a
// mouse is attached. So the content keeps a trailing inset at least as wide as a legacy scroller, inside the scroll
// area: an overlay scroller appears over that inset, and a legacy one beside the content. A scroll area that spans
// to a window's or the panel's edge gives its content the window's margin on both sides, which is wider than a
// scroller. One inside other content, such as Activity's list, gives it only the scroller's width at the trailing
// edge.
//
// Views scroll only through `ScrollArea`, and scripts/check-scrolling.py fails on a `ScrollView` or `List` anywhere
// else.
import AppKit
import SwiftUI

/// The app's one scroll container: vertical, with the content's trailing inset at least a legacy scroller's width.
struct ScrollArea<Content: View>: View {
    /// The content's inset on the leading and trailing sides, in points: the window's margin when the area spans to
    /// a window's or the panel's edge, or 0 inside other content. The trailing inset is never less than
    /// `scrollerWidth`.
    let margin: CGFloat
    /// Each change scrolls back to the top, such as each opening of the panel.
    let topRequest: Int
    @ViewBuilder let content: () -> Content

    init(margin: CGFloat = 0, topRequest: Int = 0, @ViewBuilder content: @escaping () -> Content) {
        self.margin = margin
        self.topRequest = topRequest
        self.content = content
    }

    /// The width of a legacy scroller, the wider of the two styles, in points, as AppKit draws it.
    static var scrollerWidth: CGFloat { NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                content()
                    .padding(.leading, margin)
                    .padding(.trailing, max(margin, Self.scrollerWidth))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(ScrollTop.id)
            }
            .onChange(of: topRequest) { _ in scroll.scrollTo(ScrollTop.id, anchor: .top) }
        }
    }
}

/// The identity of a scroll area's content, to which `topRequest` scrolls.
private enum ScrollTop {
    static let id = "scroll-area-top"
}
