// The connection's state diagram for docs/connection.md, generated from the reachable states that `StateExplorer`
// finds, at the level a reader can hold: the headlines the status shows, the controls or causes that move between
// them, and the end control each offers. `ReachableStatesTests` checks that the committed diagram is this one.
import Foundation
@testable import KVPNCore

enum StateDiagram {
    /// The page the diagram is written into, and the lines that enclose it there.
    static let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/connection.md")
    static let begin = "<!-- Generated from the reachable states by tests/ReachableStatesTests.swift. "
        + "Regenerate with ./scripts/generate-state-diagram.sh, never by hand. -->"
    static let end = "<!-- End of the generated diagram. -->"

    /// Each headline's identifier in Mermaid, in the order the diagram lists them.
    static let headlines: [(title: String, id: String)] = [
        ("Off", "Off"), ("Disconnecting…", "Disconnecting"), ("Connecting", "Connecting"), ("Renewing", "Renewing"),
        ("Waiting", "Waiting"), ("Action required", "ActionRequired"), ("Connected", "Connected"),
    ]

    /// A cause as the diagram names it: the person's controls by their names, the rest by where they come from.
    static func label(_ cause: String) -> String {
        switch cause {
        case "Connect, not saved": return "Connect"
        case "end", "end, not saved": return "end control"
        case "panel opened": return "helper"
        default: return cause
        }
    }

    /// The Mermaid text of the diagram, without the enclosing lines.
    static func mermaid(_ explored: StateExplorer) -> String {
        var headline: [Int: String] = [:]
        var ends: [String: Set<String>] = [:]
        for (position, key) in explored.order.enumerated() {
            guard let state = explored.states[key] else { continue }
            let display = Display(state.machine, at: state.now)
            headline[position] = display.title
            if let control = display.end { ends[display.title, default: []].insert(control.title) }
        }
        let id = Dictionary(uniqueKeysWithValues: headlines.map { ($0.title, $0.id) })
        var edges: [String: Set<String>] = [:]
        for transition in explored.transitions {
            guard let from = headline[transition.from].flatMap({ id[$0] }), let to = headline[transition.to].flatMap({ id[$0] }),
                  from != to else { continue }
            edges[from + " --> " + to, default: []].insert(label(transition.cause))
        }
        let order = headlines.map(\.id)
        func rank(_ edge: String) -> (Int, Int) {
            let ends = edge.components(separatedBy: " --> ")
            return (order.firstIndex(of: ends[0]) ?? 0, order.firstIndex(of: ends[1]) ?? 0)
        }
        var lines = ["stateDiagram-v2"]
        for (title, identifier) in headlines where title != identifier { lines.append("  state \"\(title)\" as \(identifier)") }
        lines.append("  [*] --> Connecting: launch with Connect saved")
        lines.append("  [*] --> Disconnecting: launch with Disconnect saved")
        for edge in edges.keys.sorted(by: { rank($0) < rank($1) }) {
            lines.append("  \(edge): " + (edges[edge] ?? []).sorted().joined(separator: ", "))
        }
        let names = EndControl.allCases.map(\.title)
        for (title, identifier) in headlines {
            let offered = names.filter { ends[title]?.contains($0) == true }
            let text = offered.isEmpty ? "no end control" : "end control: " + offered.joined(separator: ", ")
            lines.append("  note right of \(identifier): \(text)")
        }
        return lines.joined(separator: "\n")
    }

    /// The diagram as the page holds it, with its enclosing lines.
    static func block(_ explored: StateExplorer) -> String {
        [begin, "", "```mermaid", mermaid(explored), "```", "", end].joined(separator: "\n")
    }

    /// The block the page holds now, nil when the page has none.
    static func committed(in text: String) -> String? {
        guard let start = text.range(of: begin), let stop = text.range(of: end, range: start.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[start.lowerBound..<stop.upperBound])
    }
}
