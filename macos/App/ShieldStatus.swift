// The state shield: each connection state's symbol and colors, drawn in the menu bar, on the Dock icon's badge
// (STA-1) and beside the state in the status view.
import AppKit
import SwiftUI

/// A shield can be updated without reading the visible panel's statistics.
struct ShieldStatus {
    let connection: Connection
    let missingSetup: Bool
    /// The display's headline, such as "Disconnecting…", which can differ from the connection's title.
    let headline: String

    init(connection: Connection, missingSetup: Bool) {
        self.connection = connection
        self.missingSetup = missingSetup
        headline = connection.title
    }

    init(_ display: Display, missingSetup: Bool) {
        connection = display.connection
        self.missingSetup = missingSetup
        headline = display.title
    }

    /// Only Off can need Setup: a requested connection shows a missing helper or password as its own problem, and a
    /// stop that is not confirmed shows Disconnecting….
    var needsSetup: Bool { connection == .off && missingSetup && headline == Connection.off.title }
    private var displayedConnection: Connection { needsSetup ? .actionRequired : connection }
    var title: String { needsSetup ? "Setup required" : headline }
    /// "Auto KVPN: Connected": the shield's accessibility label and the status window's title (STA-11).
    var label: String { "Auto KVPN: \(title)" }
    var symbol: String { displayedConnection.symbol }
    var tint: Color { displayedConnection.tint }

    func menuBarImage(style: StatusIconStyle) -> NSImage? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label) else { return nil }
        if style == .color, let color = displayedConnection.statusColor {
            // The filled shield and lock occupy separate symbol layers. Both colors resolve for the menu bar's own
            // appearance when the shield is drawn, not the Appearance setting's (STA-14).
            let palette: [NSColor] = displayedConnection == .connected ? [Palette.Drawing.shieldLock, color] : [color]
            if let colored = image.withSymbolConfiguration(.init(paletteColors: palette)) {
                colored.isTemplate = false
                return colored
            }
        }
        image.isTemplate = true
        return image
    }

    /// The app icon with the state's shield on a round badge in its lower right corner (STA-1). The badge is
    /// white, so the shield keeps one look on any Dock background, and it is drawn in the light appearance whatever
    /// the Appearance setting (STA-14). Monochrome draws the shield in black.
    func dockImage(base: NSImage, style: StatusIconStyle) -> NSImage {
        let color = style == .color ? displayedConnection.statusColor : nil
        let palette: [NSColor] = color.map { displayedConnection == .connected ? [Palette.Drawing.shieldLock, $0] : [$0] }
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

extension Connection {
    /// A filled lock shield means the latest KAIST probe through this tunnel succeeded.
    var symbol: String {
        switch self {
        case .off: return "shield"
        case .connecting: return "shield.lefthalf.filled"
        // An outlined lock: a session, not yet verified, replacing the one that ended.
        case .renewing: return "lock.shield"
        case .waiting: return "shield.slash"
        case .actionRequired: return "exclamationmark.shield"
        case .connected: return "lock.shield.fill"
        }
    }

    /// The state's color in the menu bar shield and on the Dock badge. The other states draw as a template.
    var statusColor: NSColor? {
        switch self {
        case .connected: return Palette.Drawing.connected
        case .actionRequired: return Palette.Drawing.attention
        case .waiting, .connecting, .renewing, .off: return nil
        }
    }

    /// The state's color in the status view's title.
    var tint: Color {
        switch self {
        case .connected: return Palette.connected
        case .actionRequired: return Palette.attention
        case .waiting, .connecting, .renewing, .off: return Palette.neutral
        }
    }
}
