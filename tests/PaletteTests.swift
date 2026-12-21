// Every color role of the palette stays readable on the background it is drawn on, in the light and the dark
// appearance. The views draw only these roles, which scripts/check-colors.py enforces.
import AppKit
import Testing
@testable import KVPNCore

struct PaletteTests {
    struct RGBA {
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
    }

    /// WCAG 2 AA: 4.5:1 for normal text, 3:1 for a graphical object that carries information.
    static let text = 4.5
    static let mark = 3.0
    static let appearances: [NSAppearance.Name] = [.aqua, .darkAqua]

    /// `color` in sRGB, as an appearance with `name` resolves it.
    static func resolve(_ color: NSColor, in name: NSAppearance.Name) -> RGBA {
        var resolved = RGBA(red: 0, green: 0, blue: 0, alpha: 0)
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let srgb = color.usingColorSpace(.sRGB)!
            resolved = RGBA(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: srgb.alphaComponent)
        }
        return resolved
    }

    /// `top` drawn over the opaque `bottom`, as a translucent color is seen.
    static func over(_ top: RGBA, _ bottom: RGBA) -> RGBA {
        func mix(_ a: Double, _ b: Double) -> Double { a * top.alpha + b * (1 - top.alpha) }
        return RGBA(red: mix(top.red, bottom.red), green: mix(top.green, bottom.green), blue: mix(top.blue, bottom.blue), alpha: 1)
    }

    /// Relative luminance and contrast ratio as WCAG 2.2 defines them
    /// (https://www.w3.org/TR/WCAG22/#dfn-relative-luminance, https://www.w3.org/TR/WCAG22/#dfn-contrast-ratio):
    /// L = 0.2126 R + 0.7152 G + 0.0722 B of the linearized sRGB channels, and the ratio is
    /// (L1 + 0.05) / (L2 + 0.05) with L1 the lighter.
    static func luminance(_ color: RGBA) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
    }

    static func contrast(_ foreground: NSColor, on background: NSColor, under: NSColor? = nil,
                         in name: NSAppearance.Name) -> Double {
        var base = resolve(background, in: name)
        if let under { base = over(base, resolve(under, in: name)) }
        let shown = over(resolve(foreground, in: name), base)
        let (lighter, darker) = (max(luminance(shown), luminance(base)), min(luminance(shown), luminance(base)))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// The formula's own reference points: black on white is 21:1, and a color on itself 1:1.
    @Test func theContrastFormulaMatchesItsReferencePoints() {
        let black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        #expect(abs(Self.contrast(black, on: white, in: .aqua) - 21) < 0.001)
        #expect(abs(Self.contrast(white, on: white, in: .aqua) - 1) < 0.001)
    }

    /// The state colors are text in the status title, Settings and the Activity warning, on a window or on the
    /// lighter or darker control background a panel or list uses.
    @Test func textRolesReachTheTextContrastInBothAppearances() {
        let roles: [(String, NSColor)] = [("connected", Palette.Drawing.connected), ("attention", Palette.Drawing.attention),
                                          ("neutral", Palette.Drawing.neutral)]
        for name in Self.appearances {
            for (role, color) in roles {
                for background in [NSColor.windowBackgroundColor, .controlBackgroundColor] {
                    let ratio = Self.contrast(color, on: background, in: name)
                    #expect(ratio >= Self.text, "\(role) on \(background) in \(name.rawValue): \(ratio)")
                }
            }
        }
    }

    /// The history bar's segments, ticks and selection are drawn on its track, and its outline and the highlighted
    /// tick's symbol on the window.
    @Test func historyMarksReachTheMarkContrastInBothAppearances() {
        let onTrack: [(String, NSColor)] = [
            ("connected", Palette.Drawing.connected), ("attention", Palette.Drawing.attention),
            ("failure", Palette.Drawing.failure), ("inactive", Palette.Drawing.inactive),
            ("history tick", Palette.Drawing.historyTick), ("highlighted tick", Palette.Drawing.highlightedTick),
            ("selection", .labelColor),
        ]
        for name in Self.appearances {
            for (role, color) in onTrack {
                let ratio = Self.contrast(color, on: Palette.Drawing.panelFill, under: .windowBackgroundColor, in: name)
                #expect(ratio >= Self.mark, "\(role) on the track in \(name.rawValue): \(ratio)")
            }
            let outline = Self.contrast(Palette.Drawing.outline, on: .windowBackgroundColor, in: name)
            #expect(outline >= Self.mark, "outline in \(name.rawValue): \(outline)")
            let symbol = Self.contrast(Palette.Drawing.highlightedTick, on: .windowBackgroundColor, in: name)
            #expect(symbol >= Self.mark, "highlighted tick's symbol in \(name.rawValue): \(symbol)")
        }
    }

    /// The lock stands out on the green shield in the menu bar's either appearance, and the Dock badge's shield,
    /// drawn in the badge's own appearance, on its white disc.
    @Test func shieldColorsReachTheMarkContrastOnTheirBackgrounds() {
        for name in Self.appearances {
            let off = Self.resolve(Palette.Drawing.menuOff, in: name)
            #expect(off.red == 1 && off.green == 0 && off.blue == 0 && off.alpha == 1)
            for look in [ShieldLook.off, .actionRequired, .helpPossible, .waiting, .connected] {
                guard let mark = ShieldStatus(look: look).menuMark else {
                    Issue.record("Missing menu mark for \(look)")
                    continue
                }
                #expect(Self.contrast(mark.ink, on: mark.fill, in: name) >= Self.mark)
                #expect(Self.contrast(mark.fill, on: .windowBackgroundColor, in: name) >= Self.mark)
            }
            let lock = Self.contrast(Palette.Drawing.shieldLock, on: Palette.Drawing.connected, in: name)
            #expect(lock >= Self.mark, "lock on the shield in \(name.rawValue): \(lock)")
        }
        let badge = Palette.Drawing.dockAppearance.name
        for color in [Palette.Drawing.connected, Palette.Drawing.attention, Palette.Drawing.dockMonochrome] {
            let ratio = Self.contrast(color, on: Palette.Drawing.dockBadge, in: badge)
            #expect(ratio >= Self.mark, "\(color) on the Dock badge: \(ratio)")
        }
    }
}
