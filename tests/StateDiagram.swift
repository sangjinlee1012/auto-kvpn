// The connection's state diagrams for docs/architecture/06-runtime-view.md, generated from the reachable states that `StateExplorer`
// finds, at the level a reader can hold: the headlines the status shows and what moves between them. There are two
// diagrams of the same states, because one with every cause on every arrow is true and unreadable: what the person
// can do, with the end control each headline offers, and what happens by itself. `ReachableStatesTests` checks that
// the committed diagrams are these.
import Foundation
@testable import KVPNCore

enum StateDiagram {
    /// The page the diagram is written into, and the lines that enclose it there.
    static let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/architecture/06-runtime-view.md")
    static let begin = "<!-- Generated from the reachable states by tests/ReachableStatesTests.swift. "
        + "Regenerate with ./scripts/generate-state-diagram.sh, never by hand. -->"
    static let end = "<!-- End of the generated diagram. -->"

    /// Each node's title and identifier in Mermaid, in the order the diagram lists them. A node is a headline, or
    /// for the two kinds of `Mover` that name what they await or need, the kind: its headlines share one node.
    static let headlines: [(title: String, id: String)] = [
        ("Off", "Off"), ("Disconnecting…", "Disconnecting"), ("Connecting", "Connecting"), ("Renewing", "Renewing"),
        ("Waiting", "Waiting"), ("Waiting for … (you can help)", "WaitingFor"),
        ("Action required, Reinstall needed", "ActionRequired"), ("Connected", "Connected"),
    ]

    /// The node a display belongs to.
    static func node(_ display: Display) -> String {
        switch display.mover {
        case .appOrPerson: return "Waiting for … (you can help)"
        case .person: return "Action required, Reinstall needed"
        case .settled, .app: return display.title
        }
    }

    /// The causes that are not the person's: where each comes from. Every other cause is a control the person
    /// chooses. `ReachableStatesTests` fails when a cause is in neither set, so a new one is placed on purpose.
    static let automatic: Set<String> = ["helper", "network change", "path check", "sign-in worker", "sleep", "wake",
                                         "timer", "KAIST check"]
    /// The person's causes, by the names the diagram uses.
    static let chosen: Set<String> = ["Connect", "end control", "Retry Now", "Request New Code", "Send Code by Email", "Sign In Again",
                                      "Enter Verification Code…", "Replace Other Session", "Renew Session…",
                                      "Allow Keychain Access…", "Save in Account"]

    /// Which of the two diagrams.
    enum Part: CaseIterable {
        case chosen
        case automatic

        var heading: String {
            switch self {
            case .chosen: return "**What you can do.** Each arrow is a control. The note beside a headline names the end controls it offers."
            case .automatic: return "**What happens by itself.** Each arrow is something Auto KVPN, the helper, KAIST or the Mac does."
            }
        }
    }

    /// Every cause the exploration found, as the diagram names it.
    static func causes(_ explored: StateExplorer) -> Set<String> { Set(explored.transitions.map { label($0.cause) }) }

    /// A cause as the diagram names it: the person's controls by their names, the rest by where they come from.
    static func label(_ cause: String) -> String {
        switch cause {
        case "Connect, not saved": return "Connect"
        case "end", "end, not saved": return "end control"
        case "panel opened": return "helper"
        default: return cause
        }
    }

    /// The Mermaid text of one diagram, without the enclosing lines.
    static func mermaid(_ explored: StateExplorer, _ part: Part) -> String {
        var headline: [Int: String] = [:]
        var ends: [String: Set<String>] = [:]
        for (position, key) in explored.order.enumerated() {
            guard let state = explored.states[key] else { continue }
            let display = Display(state.machine, at: state.now)
            headline[position] = node(display)
            if let control = display.end { ends[node(display), default: []].insert(control.title) }
        }
        let id = Dictionary(uniqueKeysWithValues: headlines.map { ($0.title, $0.id) })
        var edges: [String: Set<String>] = [:]
        for transition in explored.transitions {
            guard let from = headline[transition.from].flatMap({ id[$0] }), let to = headline[transition.to].flatMap({ id[$0] }),
                  from != to else { continue }
            let cause = label(transition.cause)
            guard automatic.contains(cause) == (part == .automatic) else { continue }
            edges[from + " --> " + to, default: []].insert(cause)
        }
        let order = headlines.map(\.id)
        func rank(_ edge: String) -> (Int, Int) {
            let ends = edge.components(separatedBy: " --> ")
            return (order.firstIndex(of: ends[0]) ?? 0, order.firstIndex(of: ends[1]) ?? 0)
        }
        var lines = ["stateDiagram-v2"]
        for (title, identifier) in headlines where title != identifier { lines.append("  state \"\(title)\" as \(identifier)") }
        if part == .automatic {
            lines.append("  [*] --> Connecting: launch with Connect saved")
            lines.append("  [*] --> Disconnecting: launch with Disconnect saved")
        }
        for edge in edges.keys.sorted(by: { rank($0) < rank($1) }) {
            lines.append("  \(edge): " + (edges[edge] ?? []).sorted().joined(separator: ", "))
        }
        let names = EndControl.allCases.map(\.title)
        for (title, identifier) in headlines where part == .chosen {
            let offered = names.filter { ends[title]?.contains($0) == true }
            let text = offered.isEmpty ? "no end control" : "end control: " + offered.joined(separator: ", ")
            lines.append("  note right of \(identifier): \(text)")
        }
        return lines.joined(separator: "\n")
    }

    /// The diagram as the page holds it, with its enclosing lines.
    static func block(_ explored: StateExplorer) -> String {
        ([begin] + Part.allCases.flatMap { ["", $0.heading, "", "```mermaid", mermaid(explored, $0), "```"] } + ["", end])
            .joined(separator: "\n")
    }

    /// The block the page holds now, nil when the page has none.
    static func committed(in text: String) -> String? {
        guard let start = text.range(of: begin), let stop = text.range(of: end, range: start.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[start.lowerBound..<stop.upperBound])
    }
}
