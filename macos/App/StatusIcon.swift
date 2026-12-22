// The state icon: each connection state's symbol and colors, drawn in the menu bar, on the Dock icon's badge
// and beside the state in the status view.
import AppKit
import SwiftUI

/// The icon can be updated without reading the visible panel's statistics.
struct StatusIcon {
    let connection: Connection
    let mover: Mover
    let missingSetup: Bool
    /// The display's headline, such as "Disconnecting…", which can differ from the connection's title.
    let headline: String

    /// An icon for a connection state alone, as the view pictures draw each look.
    init(look: StatusLook) {
        self.init(connection: look.connection, mover: look.mover, missingSetup: false, headline: look.connection.title)
    }

    init(connection: Connection, mover: Mover, missingSetup: Bool, headline: String? = nil) {
        self.connection = connection
        self.mover = mover
        self.missingSetup = missingSetup
        self.headline = headline ?? connection.title
    }

    init(_ display: Display, missingSetup: Bool) {
        self.init(connection: display.connection, mover: display.mover, missingSetup: missingSetup, headline: display.title)
    }

    /// Only Off can need Setup: a requested connection shows a missing helper or password as its own problem, and a
    /// stop that is not confirmed shows Disconnecting….
    var needsSetup: Bool { connection == .off && missingSetup && headline == Connection.off.title }
    /// The icon's look, from the mover: Setup required reads as only the person.
    var look: StatusLook { needsSetup ? .actionRequired : StatusLook(connection: connection, mover: mover) }
    var title: String { needsSetup ? "Setup required" : headline }
    /// "Auto KVPN: Connected": the icon's accessibility label and the status window's title.
    var label: String { "Auto KVPN: \(title)" }
    var tint: Color { look.tint }

    /// The menu bar icon's point size, at which its circles are as large as the menu bar's own round icons.
    static let menuBarSize: CGFloat = 15

    /// The icon in the menu bar. Its colors resolve for the menu bar's own appearance when it is drawn, not for the
    /// Appearance setting's. Monochrome is a template, which macOS draws in the menu bar's own color.
    func menuBarImage(style: StatusIconStyle, sign: ConnectionSign) -> NSImage? {
        look.image(sign: sign, pointSize: Self.menuBarSize, color: style == .color ? look.iconColor : nil, description: label)
    }

    /// The app icon with the state's icon on a round badge in its lower right corner. The badge is
    /// white, so the icon keeps one look on any Dock background, and it is drawn in the light appearance whatever
    /// the Appearance setting. Monochrome draws the icon in black.
    func dockImage(base: NSImage, style: StatusIconStyle, sign: ConnectionSign) -> NSImage {
        let symbol = look.image(sign: sign, pointSize: 200,
                                color: style == .color ? look.iconColor : Palette.Drawing.monochromeIcon, description: label)
        let size = NSSize(width: 512, height: 512)
        let image = NSImage(size: size, flipped: false) { bounds in
            base.draw(in: bounds)
            let badge = NSRect(x: bounds.width * 0.5, y: bounds.height * 0.02, width: bounds.width * 0.48, height: bounds.height * 0.48)
            // The Dock draws the icon again whenever it likes, so the appearance is set for each drawing.
            Palette.Drawing.dockAppearance.performAsCurrentDrawingAppearance {
                Palette.Drawing.dockBadge.setFill()
                NSBezierPath(ovalIn: badge).fill()
                Palette.Drawing.dockBadgeOutline.setStroke()
                let outline = NSBezierPath(ovalIn: badge.insetBy(dx: 2, dy: 2))
                outline.lineWidth = 4
                outline.stroke()
                if let symbol {
                    // Fit the symbol in 60 % of the badge, keeping its proportions.
                    let scale = min(badge.width * 0.6 / symbol.size.width, badge.height * 0.6 / symbol.size.height)
                    let drawn = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
                    symbol.draw(in: NSRect(x: badge.midX - drawn.width / 2, y: badge.midY - drawn.height / 2,
                                           width: drawn.width, height: drawn.height))
                }
            }
            return true
        }
        image.accessibilityDescription = label
        return image
    }
}

/// How the icon looks, one per state the person tells apart at a glance. The color says who moves the connection on
/// (`Mover`): blue Auto KVPN alone, amber Auto KVPN or the person, red only the person, and settled states are green
/// or grey. The symbol says what happens. Each look has its own symbol, so monochrome and a person who does not tell
/// the colors apart keep every difference.
enum StatusLook: CaseIterable {
    case off, connecting, renewing, waiting, helpPossible, actionRequired, connected

    init(connection: Connection, mover: Mover) {
        switch mover {
        case .person: self = .actionRequired
        case .appOrPerson: self = .helpPossible
        case .settled, .app:
            switch connection {
            case .off: self = .off
            case .connecting: self = .connecting
            case .renewing: self = .renewing
            case .waiting: self = .waiting
            case .actionRequired: self = .actionRequired
            case .connected: self = .connected
            }
        }
    }

    /// The state's name in General's list of icons and in the history's legend.
    var name: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Connecting"
        case .renewing: return "Renewing"
        case .waiting: return "Waiting"
        case .helpPossible: return "You can help"
        case .actionRequired: return "Action required"
        case .connected: return "Connected"
        }
    }

    /// A connection and mover that show this look, for the view pictures.
    var connection: Connection {
        switch self {
        case .off: return .off
        case .connecting: return .connecting
        case .renewing: return .renewing
        case .waiting, .helpPossible: return .waiting
        case .actionRequired: return .actionRequired
        case .connected: return .connected
        }
    }

    var mover: Mover {
        switch self {
        case .off, .connected: return .settled
        case .connecting, .renewing, .waiting: return .app
        case .helpPossible: return .appOrPerson(.smsCode)
        case .actionRequired: return .person(.action)
        }
    }

    /// The system symbol of the look, or nil for a Connected or Off that `sign` draws itself. Connected means that the
    /// latest KAIST probe through this tunnel succeeded. The state that stops until the person acts is a triangle,
    /// apart from the round ones.
    func symbol(sign: ConnectionSign) -> String? {
        switch self {
        case .off: return sign.symbol(connected: false)
        case .connecting: return "ellipsis.circle.fill"
        case .renewing: return "arrow.clockwise.circle.fill"
        case .waiting: return "clock.fill"
        case .helpPossible: return "questionmark.circle.fill"
        case .actionRequired: return "exclamationmark.triangle.fill"
        case .connected: return sign.symbol(connected: true)
        }
    }

    /// The icon at `pointSize`, in `color` with its inner sign in the palette's, or as a template with a nil `color`.
    func image(sign: ConnectionSign, pointSize: CGFloat, color: NSColor?, description: String) -> NSImage? {
        let image: NSImage?
        if let symbol = symbol(sign: sign) {
            var configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            // The clock's hands are cut out of its one layer. In every other symbol the sign is a layer before the body.
            if let color {
                configuration = configuration.applying(.init(paletteColors: self == .waiting ? [color] : [Palette.Drawing.iconSign, color]))
            }
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?.withSymbolConfiguration(configuration)
        } else {
            // As large as a system symbol of a filled circle, in whole points, so its edges stay sharp.
            let side = (pointSize * Self.canvas).rounded()
            image = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
                let margin = bounds.width * (1 - Self.circle) / 2
                sign.draw(connected: self == .connected, in: bounds.insetBy(dx: margin, dy: margin),
                          body: color ?? Palette.Drawing.monochromeIcon, inner: color == nil ? nil : Palette.Drawing.iconSign)
                return true
            }
            image?.accessibilityDescription = description
        }
        image?.isTemplate = color == nil
        return image
    }

    /// The canvas of `link.circle.fill` as a multiple of its point size, and its circle as a part of that canvas,
    /// measured on the system's drawing.
    private static let canvas: CGFloat = 1.19
    private static let circle: CGFloat = 0.852

    /// The look's color in the menu bar and on the Dock badge.
    var iconColor: NSColor {
        switch self {
        case .off: return Palette.Drawing.neutral
        case .connecting, .renewing, .waiting: return Palette.Drawing.progress
        case .helpPossible: return Palette.Drawing.attentionMark
        case .actionRequired: return Palette.Drawing.failure
        case .connected: return Palette.Drawing.connected
        }
    }

    /// The look's color in the status view's title.
    var tint: Color {
        switch self {
        case .connected: return Palette.connected
        case .helpPossible: return Palette.attention
        case .actionRequired: return Palette.failure
        case .connecting, .renewing, .waiting: return Palette.progress
        case .off: return Palette.neutral
        }
    }
}

/// A look's icon beside text, in the text's own size and the surrounding foreground style.
struct StatusSymbol: View {
    let look: StatusLook
    let sign: ConnectionSign
    /// The point size of the text it stands beside, for an icon that is not a system symbol.
    let pointSize: CGFloat

    var body: some View {
        if let symbol = look.symbol(sign: sign) {
            Image(systemName: symbol)
        } else if let image = look.image(sign: sign, pointSize: pointSize, color: nil, description: "") {
            // A system symbol reaches below the baseline by a fifth of its height, and so does this one.
            Image(nsImage: image).alignmentGuide(.firstTextBaseline) { $0[.bottom] - $0.height / 5 }
        }
    }
}

/// Every state's icon with its name, in the chosen color mode and connection symbol, as General shows them.
struct StatusIconKey: View {
    let style: StatusIconStyle
    let sign: ConnectionSign

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(StatusLook.allCases, id: \.self) { look in
                VStack(spacing: 5) {
                    if let image = StatusIcon(look: look).menuBarImage(style: style, sign: sign) {
                        Image(nsImage: image).frame(height: 20)
                    }
                    Text(look.name).textRole(.chartLabel).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.panelFill))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.listBorder))
    }
}
