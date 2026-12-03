// Native menu ownership and action semantics. Fixtures never start a VPN or read personal settings.
import AppKit
import Testing
@testable import KVPNCore

@MainActor @Suite(.serialized)
struct MenuTests {
    @Test func manualRefreshPreservesTheVisibleHostAndFrameAndBackgroundChangesStayFrozen() throws {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.requested = true
        current.needsDisconnect = true
        current.connection = .connected
        let menu = StatusMenu(readSnapshot: { current }, perform: { _ in }, staleAction: {})
        menu.menuNeedsUpdate(menu.menu)
        let view = try #require(menu.menu.items.first?.view)
        let bounds = view.frame
        let items = menu.menu.items
        menu.menuWillOpen(menu.menu)
        current.connection = .actionRequired
        current.message = String(repeating: "A longer explanation that must scroll. ", count: 20)
        current.capturedAt = current.capturedAt.addingTimeInterval(60)
        #expect(menu.snapshot.connection == .connected)
        menu.updateInfo()
        #expect(menu.isOpen)
        #expect(menu.snapshot.connection == .actionRequired)
        #expect(menu.menu.items.first?.view === view)
        #expect(view.frame == bounds)
        #expect(zip(menu.menu.items, items).allSatisfy { $0 === $1 })
        menu.menuDidClose(menu.menu)
        menu.menuNeedsUpdate(menu.menu)
        #expect(menu.menu.items.first?.view === view)
    }

    @Test func aDisplayedDisconnectNeverTurnsIntoConnect() throws {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.needsDisconnect = true
        var commands: [MenuCommand] = []
        let menu = StatusMenu(readSnapshot: { current }, perform: { commands.append($0) }, staleAction: {})
        let row = try #require(menu.menu.items.firstIndex { $0.title == "Disconnect" })
        current.needsDisconnect = false
        menu.menu.performActionForItem(at: row)
        #expect(commands == [.disconnect])
    }

    @Test func aRecoveryActionCannotActOnAReplacementContext() throws {
        _ = NSApplication.shared
        var current = StatusSnapshot()
        current.finding = Finding(link: .signIn, sentence: "Other session", fix: .replaceSession)
        var commands: [MenuCommand] = []
        var stale = false
        let menu = StatusMenu(readSnapshot: { current }, perform: { commands.append($0) }, staleAction: { stale = true })
        let row = try #require(menu.menu.items.firstIndex { $0.title == Fix.replaceSession.title })
        current.actionGeneration += 1
        menu.menu.performActionForItem(at: row)
        #expect(commands.isEmpty)
        #expect(stale)
    }

    @Test func controllerDeadlinesRunDuringMenuTrackingAndCanBeCancelled() {
        _ = NSApplication.shared
        var fired = false
        let timer = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in fired = true }
        let deadline = Date().addingTimeInterval(0.5)
        while !fired && Date() < deadline { _ = RunLoop.main.run(mode: .eventTracking, before: deadline) }
        timer.invalidate()
        #expect(fired)
        var cancelledFired = false
        let cancelled = Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in cancelledFired = true }
        cancelled.invalidate()
        _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.03))
        #expect(!cancelledFired)
    }
}
