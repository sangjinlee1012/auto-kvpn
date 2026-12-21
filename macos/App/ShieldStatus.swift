// The state shield: each connection state's symbol and colors, drawn in the menu bar, on the Dock icon's badge
// and beside the state in the status view.
import AppKit
import SwiftUI

/// A shield can be updated without reading the visible panel's statistics.
struct ShieldStatus {
    let connection: Connection
    let mover: Mover
    let missingSetup: Bool
    /// The display's headline, such as "Disconnecting…", which can differ from the connection's title.
    let headline: String

    /// A shield for a connection state alone, as the view pictures draw each look.
    init(look: ShieldLook) {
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
    /// The shield's look, from the mover: Setup required reads as only the person.
    var look: ShieldLook { needsSetup ? .actionRequired : ShieldLook(connection: connection, mover: mover) }
    var title: String { needsSetup ? "Setup required" : headline }
    /// "Auto KVPN: Connected": the shield's accessibility label and the status window's title.
    var label: String { "Auto KVPN: \(title)" }
    var symbol: String { look.symbol }
    var tint: Color { look.tint }

    /// Keep menu signals independent of the panel text and Dock badge.
    /// The mover takes precedence over Off when setup or recovery needs attention.
    var menuMark: (name: String, ink: NSColor, fill: NSColor)? {
        switch look {
        case .connected:
            return ("lock.shield.fill", Palette.Drawing.shieldLock, Palette.Drawing.connected)
        case .off:
            guard mover == .settled else { return nil }
            return ("xmark.shield.fill", Palette.Drawing.menuCross, Palette.Drawing.menuOff)
        case .helpPossible, .actionRequired, .waiting:
            return ("exclamationmark.shield.fill", Palette.Drawing.shieldLock, Palette.Drawing.menuProblem)
        case .connecting, .renewing:
            return nil
        }
    }

    func menuBarImage(style: StatusIconStyle) -> NSImage? {
        if style == .color, let mark = menuMark,
           let image = NSImage(systemSymbolName: mark.name, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(paletteColors: [mark.ink, mark.fill])) {
            image.isTemplate = false
            return image
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        image?.isTemplate = true
        return image
    }

    /// The app icon with the state's shield on a round badge in its lower right corner. The badge is
    /// white, so the shield keeps one look on any Dock background, and it is drawn in the light appearance whatever
    /// the Appearance setting. Monochrome draws the shield in black.
    func dockImage(base: NSImage, style: StatusIconStyle) -> NSImage {
        let color = style == .color ? look.statusColor : nil
        let palette: [NSColor] = color.map { look == .connected ? [Palette.Drawing.shieldLock, $0] : [$0] }
            ?? [Palette.Drawing.dockMonochrome]
        let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 200, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: palette)))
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

/// How the shield looks, one per state the person tells apart at a glance. The middle kind of `Mover` is amber
/// and only the person is red, so "Action required" stands out. Each look has its own symbol, so monochrome keeps
/// the difference, except the middle kind, which shares Waiting's crossed shield, because it waits too.
enum ShieldLook: CaseIterable {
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

    /// A filled lock shield means the latest KAIST probe through this tunnel succeeded.
    var symbol: String {
        switch self {
        case .off: return "shield"
        case .connecting: return "shield.lefthalf.filled"
        // An outlined lock: a session, not yet verified, replacing the one that ended.
        case .renewing: return "lock.shield"
        case .waiting, .helpPossible: return "shield.slash"
        case .actionRequired: return "exclamationmark.shield"
        case .connected: return "lock.shield.fill"
        }
    }

    /// The look's color on the Dock badge. The other looks draw as a template.
    var statusColor: NSColor? {
        switch self {
        case .connected: return Palette.Drawing.connected
        case .helpPossible: return Palette.Drawing.attention
        case .actionRequired: return Palette.Drawing.failure
        case .waiting, .connecting, .renewing, .off: return nil
        }
    }

    /// The look's color in the status view's title.
    var tint: Color {
        switch self {
        case .connected: return Palette.connected
        case .helpPossible: return Palette.attention
        case .actionRequired: return Palette.failure
        case .waiting, .connecting, .renewing, .off: return Palette.neutral
        }
    }
}
