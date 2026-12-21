// Every state the connection reaches, checked for what the person can do there: a way forward, one name per
// event, the end control that names what ending costs, sentences that name only offered controls, and controls
// that act. The states come from `StateExplorer`.
import Foundation
import Testing
@testable import KVPNCore

struct ReachableStatesTests {
    static let explored = StateExplorer.explore()

    /// The end control the state must offer, by what is held and outstanding, stated here independently of the
    /// app's own rule.
    static func expectedEnd(_ machine: Machine, _ display: Display) -> String? {
        switch machine.connection {
        case .off, .disconnecting:
            // Nothing is requested. Only a Disconnect that could not be saved is chosen again.
            return display.problem == .choiceNotSaved(.disconnect) ? "Disconnect" : nil
        case .requested(let request):
            // A helper that does not answer, or speaks another version, cannot end a request.
            if machine.helper.problem != nil { return nil }
            switch request.phase {
            case .signingIn(let signIn) where signIn.step != .started:
                if case .awaitingConsent = signIn.step { return "Keep Other Session" }
                return "Cancel Sign-in"
            case .closingSession: return "Stop Trying"
            case .recovering, .startingTunnel, .verifying, .connected: return "Disconnect"
            case .readingPassword(let read) where read.keeping != nil: return "Disconnect"
            default:
                guard let status = machine.helper.status else { return "Disconnect" }
                // A transport counts while it starts, runs or reconnects. Stopping, it is already logging out.
                switch status.transport {
                case .starting, .connected, .reconnecting: return "Disconnect"
                case .stopped, .stopping, .loggingOut: return status.session.isHeld ? "Disconnect" : "Stop Trying"
                }
            }
        }
    }

    /// The names of controls a sentence can tell the person to choose.
    static let controlNames = ["Connect", "Disconnect", "Retry Now", "Request New Code", "Send Code by Email", "Sign In Again", "Stop Trying",
                               "Cancel Sign-in", "Keep Other Session", "Replace Other Session", "Enter Verification Code",
                               "Renew Session", "Allow Keychain Access", "Open Account Settings", "Open Network Settings",
                               "Open Full Disk Access Settings", "Restart Helper", "Open Installation Help"]

    /// The controls `sentence` tells the person to choose: "choose Retry Now", and "Open Account Settings and".
    static func named(in sentence: String) -> Set<String> {
        Set(controlNames.filter { name in
            sentence.range(of: "[Cc]hoose \(name)\\b", options: .regularExpression) != nil
                || (name == "Open Account Settings" && sentence.contains("Open Account Settings and"))
        })
    }

    static func title(_ control: ExploredControl) -> String {
        control.title.hasSuffix("…") ? String(control.title.dropLast()) : control.title
    }

    /// The violations of each rule, with the states that break it.
    static func violations() -> [String: [String]] {
        var found: [String: [String]] = [:]
        func record(_ rule: String, _ key: String, _ detail: String) { found[rule, default: []].append(detail + " in " + key) }
        for key in explored.order {
            guard let state = explored.states[key] else { continue }
            let display = Display(state.machine, at: state.now)
            let controls = ExploredControl.offered(display)
            let titles = controls.map(title)
            // Disconnect chosen again after its choice could not be saved is the way forward, because it saves it.
            let forward = controls.filter { $0.kind != .end || display.problem == .choiceNotSaved(.disconnect) }

            // 1. A way forward: Off offers Connect, a state that needs the person offers more than ending it, and every
            // other state goes on by itself.
            if display.connection == .off && controls.isEmpty { record("1 no way forward", key, "nothing offered") }
            if display.mover.asksPerson && forward.isEmpty { record("1 no way forward", key, "only ending offered") }

            // 7. Who moves it forward, against the causes that leave it. Progress is a move to a higher
            // `StateExplorer.rank` by a cause that is not the person's and that the real worker or helper can send
            // there. A way forward is progress or a move by the phase's own work (`StateExplorer.automaticMoves`).
            let progress = StateExplorer.automaticProgress(state)
            let wayForward = !progress.isEmpty || !StateExplorer.automaticMoves(state).isEmpty
            switch display.mover {
            case .person:
                if !progress.isEmpty { record("7 only the person, yet moves by itself", key, "by \(progress.sorted())") }
            case .appOrPerson:
                if !wayForward { record("7 the app or the person, without an automatic way forward", key, "") }
                if forward.isEmpty { record("7 the app or the person, without a control", key, "") }
            case .app:
                if !wayForward { record("7 the app alone, without an automatic way forward", key, "") }
            case .settled:
                break
            }

            // 2. One name per event.
            var names: [String: Set<String>] = [:]
            for control in controls {
                let event = control.event.map { "\($0)" } ?? control.title
                names[event, default: []].insert(control.title)
            }
            for (event, titles) in names where titles.count > 1 {
                record("2 one event, two names", key, "\(titles.sorted()) send \(event)")
            }

            // 3. The end control names what ending costs.
            let end = controls.first { $0.kind == .end }?.title
            let expected = expectedEnd(state.machine, display)
            if end != expected { record("3 end control", key, "offers \(end ?? "none"), expected \(expected ?? "none")") }

            // 4. A sentence names only controls the state offers.
            for name in named(in: display.sentence) where !titles.contains(name) {
                record("4 sentence names a missing control", key, "names \(name)")
            }

            // 5. Every offered control acts, or the machine says why not.
            for control in controls {
                guard let event = control.event else { continue }
                var copy = state.machine
                let effects = copy.handle(event, at: state.now)
                if copy == state.machine && effects.isEmpty { record("5 control does nothing", key, control.title) }
            }

            // The Dock menu and Setup's footer offer what the panel offers.
            let dock = DockMenuItem.items(display, readiness: nil)[0]
            let panelEnd = controls.first { $0.kind == .end }
            let panelConnect = controls.contains { $0.kind == .connect }
            if let panelEnd, dock.title != panelEnd.title { record("6 Dock menu differs", key, "Dock \(dock.title), panel \(panelEnd.title)") }
            if panelEnd == nil, (dock.command != nil) != panelConnect {
                record("6 Dock menu differs", key, "Dock \(dock.title) \(dock.command != nil), panel Connect \(panelConnect)")
            }
            if display.offersConnect(ready: true) != panelConnect {
                record("6 Setup footer differs", key, "Setup Connect \(display.offersConnect(ready: true)), panel \(panelConnect)")
            }
        }
        return found
    }

    /// Every reachable state offers a way forward, one name per event, the end control by what is held and
    /// outstanding, sentences that name only offered controls, and controls that act, and its mover matches the
    /// causes that leave it.
    @Test func everyReachableStateOffersTheRightControls() {
        let clock = ContinuousClock()
        let started = clock.now
        let found = Self.violations()
        print("Reachable states: \(Self.explored.states.count), transitions: \(Self.explored.transitions.count), "
              + "events applied: \(Self.explored.applied), checked in \(clock.now - started)")
        for (rule, states) in found.sorted(by: { $0.key < $1.key }) {
            let examples = states.prefix(4).joined(separator: "\n")
            Issue.record("\(rule): \(states.count) states, such as:\n\(examples)")
        }
    }

    /// The state diagram in docs/architecture/06-runtime-view.md is the one the reachable states give. With AUTO_KVPN_WRITE_DIAGRAM=1 the
    /// test writes it into the page instead, as ./scripts/generate-state-diagram.sh does.
    @Test func theCommittedStateDiagramIsTheGeneratedOne() throws {
        let text = try String(contentsOf: StateDiagram.page, encoding: .utf8)
        let committed = try #require(StateDiagram.committed(in: text), "docs/architecture/06-runtime-view.md has no generated diagram")
        let generated = StateDiagram.block(Self.explored)
        // Every cause belongs to one of the two diagrams on purpose, so a new one cannot fall out of both.
        let unplaced = StateDiagram.causes(Self.explored).subtracting(StateDiagram.automatic).subtracting(StateDiagram.chosen)
        #expect(unplaced.isEmpty, "Causes in neither diagram: \(unplaced.sorted())")
        if ProcessInfo.processInfo.environment["AUTO_KVPN_WRITE_DIAGRAM"] == "1" {
            try text.replacingOccurrences(of: committed, with: generated).write(to: StateDiagram.page, atomically: true, encoding: .utf8)
            return
        }
        #expect(committed == generated, "The state diagram differs from the code. Run ./scripts/generate-state-diagram.sh.")
    }
}
