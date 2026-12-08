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
// trackpad even when its content fits, which made General, Setup and Account move. So a scroll area bounces only
// when its content is taller than its room (`scrollBounceBehavior(.basedOnSize)`), and content that fits stays
// still, while the scroll view and the state inside it stay in place for the moment a section opens past the
// screen.
//
// A control the person acts on stays in place. Opening or closing a section changes the content's height below the
// heading clicked, and the status panel and window take the new height with their top edges in place. Where their
// content is taller than the screen leaves room for and scrolls, a scroll area whose host takes its height from it
// also keeps its scroll position when its content shrinks (`KeepsScrollPlace`), so closing a section while scrolled
// down does not move the heading. A scroll area inside a host of fixed height, such as Activity's list, clamps as a
// macOS scroll view does, because keeping its place would leave empty room at the list's end.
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
    /// the height, in points, that shows the content from the scroll position to its end. See `KeepsScrollPlace`.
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
                    .modifier(KeepsScrollPlace(hostHeight: hostHeight))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(ScrollTop.id)
            }
            .bouncesOnlyWhenScrolling()
            .onChange(of: topRequest) { _ in scroll.scrollTo(ScrollTop.id, anchor: .top) }
        }
    }
}

/// Keeps what the person acted on in place when the content of a scroll area whose host takes its height shrinks,
/// such as a section closing while the status window is scrolled down (STA-17).
///
/// A scroll view clamps its position when its content shrinks below the position and its own height, which moves
/// the content above the change, and the control just clicked, down by what is lost. So while the area reports its
/// height to its host, the content keeps at least the height of the scroll position and the area, as if the content
/// had not shrunk below them. The host then takes the height of the content from the scroll position to its end,
/// and once the scroll view has that height the room kept below is gone. A host shorter than its room grows again as
/// the person scrolls up, so it always shows the content to its end and never empty room.
///
/// The position and the height are AppKit's scroll view's own, not SwiftUI's geometry, because the window or the
/// popover takes a new height after SwiftUI's layout: kept room released at SwiftUI's new height would be released
/// while the scroll view is still at its old one, and the scroll view would clamp after all.
private struct KeepsScrollPlace: ViewModifier {
    let hostHeight: ((CGFloat) -> Void)?
    @State private var place = ScrollPlace()
    /// The content's own height, in points, without the room kept below it.
    @State private var contentHeight: CGFloat = 0

    func body(content: Content) -> some View {
        if let hostHeight {
            KeptRoom(place: place) {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        contentHeight = height
                        hostHeight(Self.shown(height, from: place.offset))
                    }
                    .background(ScrollPlaceReader { now in
                        place = now
                        hostHeight(Self.shown(contentHeight, from: now.offset))
                    })
            }
        } else {
            content
        }
    }

    /// The height of content `height` points high from `offset` to its end, or all of it when its end lies above the
    /// area's top, where no place can be kept, as when a section closes in the other host.
    private static func shown(_ height: CGFloat, from offset: CGFloat) -> CGFloat {
        height > offset ? height - offset : height
    }
}

/// Lays out the content of a scroll area at least as high as its scroll position and its height, while the content
/// still reaches below the area's top, so the scroll view does not clamp its position (`KeepsScrollPlace`). A layout,
/// not a frame, because it needs the content's new height, which is known only while it is laid out.
private struct KeptRoom: Layout {
    let place: ScrollPlace

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        let kept = size.height > place.offset ? max(size.height, place.offset + place.visibleHeight) : size.height
        return CGSize(width: size.width, height: kept)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Where a scroll view shows its content, in points: how far the content is scrolled below the view's top edge,
/// and the view's own height.
private struct ScrollPlace: Equatable {
    var offset: CGFloat = 0
    var visibleHeight: CGFloat = 0
}

/// Reports the place of the AppKit scroll view that shows this view's content, at each scroll and each change of
/// the scroll view's height.
private struct ScrollPlaceReader: NSViewRepresentable {
    let changed: (ScrollPlace) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ reader: Reader, context: Context) { reader.changed = changed }

    final class Reader: NSView {
        var changed: (ScrollPlace) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: .main) {
                    [weak self] _ in self?.report(clip)
                })
            }
            report(clip)
        }

        private func report(_ clip: NSClipView) {
            // The distance from the content's top edge, whichever way the document view counts. A bounce past the top
            // is no scroll position.
            let height = clip.documentView?.frame.height ?? 0
            let fromTop = clip.documentView?.isFlipped ?? true ? clip.bounds.minY : height - clip.bounds.maxY
            let place = ScrollPlace(offset: max(0, fromTop), visibleHeight: clip.bounds.height)
            changed(place)
        }

        /// The reader lies behind the content it measures and takes no click or scroll from it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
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
