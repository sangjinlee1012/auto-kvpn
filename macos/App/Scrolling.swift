// The one owner of scrolling in Auto KVPN's windows and panel (STA-17). A window or the panel is sized by its
// content, so it shows everything without scrolling. Content scrolls only in two cases: a list of unbounded length,
// such as Activity's entries or the diagnostic messages, and content taller than the screen leaves room for, such as
// the status panel with Performance open on a small display.
//
// Where it scrolls, the scroller never covers content. A scroller is either an overlay, drawn over the scroll
// area's trailing edge while scrolling, or a legacy scroller, always shown when "Show scroll bars" is Always or a
// mouse is attached. So the content keeps a trailing inset at least as wide as a legacy scroller, inside the scroll
// area: an overlay scroller appears over that inset, and a legacy one beside the content. A scroll area that spans
// to a window's or the panel's edge gives its content the window's margin on both sides, which is wider than a
// scroller. One inside other content, such as Activity's list, gives it only the scroller's width at the trailing
// edge.
//
// Content that fits its room does not move when scrolled: a macOS scroll view bounces at its edges under a
// trackpad even when its content fits, which would move General, Setup and Account. So a scroll area bounces only
// when its content is taller than its room (`scrollBounceBehavior(.basedOnSize)`), and content that fits stays
// still, while the scroll view and the state inside it stay in place for the moment a section opens past the
// screen.
//
// A control the person acts on stays in place while its content fits. Opening or closing a section changes the
// content's height below the heading clicked, and the status panel and window take the new height with their top
// edges in place. Where the content is taller than the screen leaves room for and is scrolled down, closing a section
// moves the content back so that its end sits at the area's end, as every macOS scroll view does.
//
// Views scroll only through `ScrollArea`, and scripts/check-scrolling.py fails on a `ScrollView` or `List` anywhere
// else.
import AppKit
import SwiftUI

/// The app's one scroll container: vertical, moving only when its content does not fit, with the content's trailing
/// inset at least a legacy scroller's width.
struct ScrollArea<Content: View>: View {
    /// The content's inset on the leading and trailing sides, in points: the window's margin when the area spans to
    /// a window's or the panel's edge, or 0 inside other content. The trailing inset is never less than
    /// `scrollerWidth`.
    let margin: CGFloat
    /// Each change scrolls back to the top, such as each opening of the panel.
    let topRequest: Int
    /// Given when the area's host takes its height from the area, as the status panel and window do. Called with
    /// the content's height, in points, at each change.
    let hostHeight: ((CGFloat) -> Void)?
    @ViewBuilder let content: () -> Content

    init(margin: CGFloat = 0, topRequest: Int = 0, hostHeight: ((CGFloat) -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.margin = margin
        self.topRequest = topRequest
        self.hostHeight = hostHeight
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
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { hostHeight?($0) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(ScrollTop.id)
            }
            .bouncesOnlyWhenScrolling()
            .onChange(of: topRequest) { _ in scroll.scrollTo(ScrollTop.id, anchor: .top) }
        }
    }
}

extension View {
    /// A scroll view that moves only when its content is taller than its room. Without this, a macOS scroll view
    /// bounces under a trackpad or a mouse wheel even when everything fits, which moves a whole page.
    @ViewBuilder fileprivate func bouncesOnlyWhenScrolling() -> some View {
        if #available(macOS 13.3, *) {
            scrollBounceBehavior(.basedOnSize, axes: .vertical)
        } else {
            self
        }
    }
}

/// The identity of a scroll area's content, to which `topRequest` scrolls.
private enum ScrollTop {
    static let id = "scroll-area-top"
}

/// The room a screen leaves for a window or the panel.
enum ScreenRoom {
    /// The visible height, in points, of the smallest display the windows are laid out for: a 1440 × 900 display
    /// less the menu bar and a Dock at the bottom. The tests and the view pictures check every window against it.
    static let smallestVisibleHeight: CGFloat = 800

    /// The visible height of the main screen, in points, or `smallestVisibleHeight` when there is no screen, as in
    /// a test run without a display.
    static var visibleHeight: CGFloat { NSScreen.main?.visibleFrame.height ?? smallestVisibleHeight }
}
