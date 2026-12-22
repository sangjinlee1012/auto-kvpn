// The Connection Symbol choice: it is kept, and whatever the choice, Connected, Off and every other state look
// different without color.
import AppKit
import Testing
@testable import KVPNCore

struct ConnectionSignTests {
    @Test func theChoicePersistsAndAnUnknownValueReadsAsTheDefault() throws {
        let name = "AutoKVPN.ConnectionSignTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DisplayPreferences(defaults: defaults).connectionSign == .chainAndPower)
        DisplayPreferences(defaults: defaults).connectionSign = .plug
        #expect(DisplayPreferences(defaults: defaults).connectionSign == .plug)
        // A value of a later version is read as the default and left in place until the person chooses.
        defaults.set("later", forKey: "connectionSymbol")
        #expect(DisplayPreferences(defaults: defaults).connectionSign == .chainAndPower)
        #expect(defaults.string(forKey: "connectionSymbol") == "later")
    }

    /// The opacity of every pixel of a monochrome icon at twice the menu bar's size, which is all macOS reads of it.
    private static func opacity(_ look: StatusLook, _ sign: ConnectionSign) throws -> [Double] {
        let image = try #require(StatusIcon(look: look).menuBarImage(style: .monochrome, sign: sign))
        let side = 44
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let size = NSSize(width: image.size.width * 2, height: image.size.height * 2)
        image.draw(in: NSRect(x: (44 - size.width) / 2, y: (44 - size.height) / 2, width: size.width, height: size.height))
        return (0 ..< side * side).map { Double(bitmap.colorAt(x: $0 % side, y: $0 / side)?.alphaComponent ?? 0) }
    }

    /// Two icons differ when at least 20 of the pixels, about a tenth of a circle's sign, change by more than half.
    @Test(arguments: ConnectionSign.allCases) func everyStateLooksDifferentWithoutColor(sign: ConnectionSign) throws {
        let icons = try StatusLook.allCases.map { ($0, try Self.opacity($0, sign)) }
        for (index, (look, pixels)) in icons.enumerated() {
            #expect(pixels.filter { $0 > 0.5 }.count > 50, "\(look) draws nothing")
            for (other, others) in icons.dropFirst(index + 1) {
                let changed = zip(pixels, others).filter { abs($0 - $1) > 0.5 }.count
                #expect(changed >= 20, "\(look) and \(other) differ in \(changed) pixels")
            }
        }
    }
}
