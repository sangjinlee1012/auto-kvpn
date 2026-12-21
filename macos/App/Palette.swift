// The one owner of Auto KVPN's colors. Each role names what a color means where the app uses it, and
// resolves for the appearance it is drawn in: an explicit light and dark pair, or a dynamic system color. Views and
// AppKit drawing use these roles only, and scripts/check-colors.py fails on a fixed color anywhere else.
//
// The hierarchical styles `.primary`, `.secondary` and `.tertiary`, given to `foregroundStyle`, stay in the views:
// they are system roles already and adapt by themselves.
//
// Each text role reaches a contrast ratio of 4.5:1, and each mark that carries information 3:1, against the
// background it is drawn on, in the light and the dark appearance (tests/PaletteTests.swift). The pairs below
// were chosen for that: macOS's own green and orange are too light for text on a light window.
import AppKit
import SwiftUI

/// Every color role of the app. See the file's purpose above.
enum Palette {
    // MARK: States, as text and as marks

    /// Connected: the state's title and shield, a ready readiness item, and connected time in the history.
    static let connected = Color(nsColor: Drawing.connected)
    /// Needs attention: Action required, a readiness problem, a warning line, and recovering time in the history.
    static let attention = Color(nsColor: Drawing.attention)
    /// Awaiting the person's action in the history.
    static let failure = Color(nsColor: Drawing.failure)
    /// A state without a color of its own, such as Off or a readiness item still checking.
    static let neutral = Color(nsColor: Drawing.neutral)
    /// Off or asleep in the history.
    static let inactive = Color(nsColor: Drawing.inactive)

    // MARK: Surfaces and marks

    /// A recessed area on the window: the history bar's track.
    static let panelFill = Color(nsColor: Drawing.panelFill)
    /// The history bar's edge, which shows its extent where there is no data.
    static let outline = Color(nsColor: Drawing.outline)
    /// An event tick on the history bar.
    static let historyTick = Color(nsColor: Drawing.historyTick)
    /// The event tick under the pointer, its line on the track and its symbol above it, at full contrast.
    static let highlightedTick = Color(nsColor: Drawing.highlightedTick)
    /// The selected time on the history bar.
    static let selection = Color(nsColor: .labelColor)
    /// Behind a framed list, such as Activity's entries, the diagnostic messages and Recent Problems: the control
    /// background macOS draws behind a bordered list.
    static let listBackground = Color(nsColor: .controlBackgroundColor)
    /// A framed list's border and the separators between its rows, as macOS draws them.
    static let listBorder = Color(nsColor: .separatorColor)
    /// A window's own background. Windows draw it themselves. The view renderer draws it behind each picture.
    static let windowBackground = Color(nsColor: .windowBackgroundColor)

    /// The same roles as AppKit colors, for drawing outside SwiftUI and for the contrast test.
    enum Drawing {
        static let connected = adaptive(light: 0x1A7230, dark: 0x30D158)
        static let attention = adaptive(light: 0x8F5200, dark: 0xFF9230)
        static let failure = adaptive(light: 0xC4161C, dark: 0xFF453A)
        static let neutral = adaptive(light: 0x5E5E62, dark: 0xAEAEB2)
        static let inactive = adaptive(light: 0x7A7A7E, dark: 0x8E8E93)
        static let panelFill = adaptive(light: 0x000000, lightAlpha: 0.04, dark: 0xFFFFFF, darkAlpha: 0.05)
        static let outline = adaptive(light: 0x808084, dark: 0x8E8E93)
        static let historyTick = adaptive(light: 0x000000, lightAlpha: 0.6, dark: 0xFFFFFF, darkAlpha: 0.6)
        static let highlightedTick = NSColor.labelColor
        /// Secondary text drawn by AppKit, such as the About panel's credits.
        static let secondaryText = NSColor.secondaryLabelColor

        // The menu bar shield is not changed by the Appearance setting: it follows the menu bar, whose light or
        // dark look macOS chooses, also by the wallpaper. Its colors are the state roles above, resolved for the
        // menu bar's appearance, so they stay readable on both.

        /// The lock on the filled green shield: white on the light role's dark green, black on the dark role's
        /// bright green, so it stands out in both.
        static let shieldLock = adaptive(light: 0xFFFFFF, dark: 0x000000)
        static let menuOff = srgb(0xFF0000, alpha: 1)
        static let menuCross = srgb(0x000000, alpha: 1)
        static let menuProblem = adaptive(light: 0xC35B00, dark: 0xFF9500)

        // The Dock badge is not changed by the Appearance setting either: it is white on every Dock, so the shield
        // keeps one look on any Dock background, and its shield is drawn with the light roles.

        /// The Dock badge's disc.
        static let dockBadge = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        /// The Dock badge's edge, which separates the white disc from a light icon.
        static let dockBadgeOutline = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.15)
        /// The shield on the Dock badge in Monochrome.
        static let dockMonochrome = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        /// The appearance the Dock badge is drawn in, so the light roles hold on its white disc.
        static let dockAppearance = NSAppearance(named: .aqua)!
    }

    /// A color that is `light` in the light appearances and `dark` in the dark ones, high-contrast included.
    /// Hexadecimal values are sRGB.
    private static func adaptive(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? srgb(dark, alpha: darkAlpha) : srgb(light, alpha: lightAlpha)
        }
    }

    private static func srgb(_ hex: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
