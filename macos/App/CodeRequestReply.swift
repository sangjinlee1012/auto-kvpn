// KAIST's reply to a sign-in's code request, as the worker reports it (`kvpn_gateway.CodeRequestReply`). It is
// saved with the sign-in's Activity row, so that a text that never came can be traced to what KAIST answered.
// The worker keeps only the reply's redacted shape, never a phone number, a code or a token.
import Foundation

/// KAIST's reply to one code request. The same JSON in the worker's `code-requested` event and in Activity.
struct CodeRequestReply: Codable, Equatable {
    /// Below 400, because the worker reports an HTTP error as a failure instead.
    let httpStatus: Int

    /// Whether the body parsed as JSON.
    let json: Bool

    /// The body's length in characters.
    let length: Int

    /// The redacted body, when it parsed as JSON.
    let shape: ReplyShape?

    enum CodingKeys: String, CodingKey {
        case httpStatus = "http_status"
        case json, length, shape
    }

    /// The `reply` of the worker's `code-requested` event. Nil when it is malformed.
    init?(worker value: Any?) {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              let reply = try? JSONDecoder().decode(CodeRequestReply.self, from: data) else { return nil }
        self = reply
    }

    /// One line for Activity, such as `HTTP 200 · JSON, 41 characters · {"result": true, "phone": <13 characters>}`.
    var summary: String {
        guard json, let shape else { return "HTTP \(httpStatus) · not JSON, \(length) characters" }
        return "HTTP \(httpStatus) · JSON, \(length) characters · \(shape.summary)"
    }
}

/// The redacted shape of a JSON reply (`kvpn_gateway.redact_reply`). Each value is a JSON object with one key
/// naming its kind, such as `{"boolean": true}` or `{"hidden": 13}`.
indirect enum ReplyShape: Codable, Equatable {
    case object([ReplyField])
    case array([ReplyShape])
    case boolean(Bool)
    case null
    /// An integer of at most three digits.
    case integer(Int)
    /// Another number, whose value is not kept.
    case number
    case text(ReplyText)
    /// Values past the worker's limits, by count.
    case omitted(Int)

    private enum Kind: String, CodingKey {
        case object, array, boolean, null, integer, number, omitted, string, hidden
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Kind.self)
        guard values.allKeys.count == 1, let kind = values.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "One kind per value."))
        }
        switch kind {
        case .object: self = .object(try values.decode([ReplyField].self, forKey: kind))
        case .array: self = .array(try values.decode([ReplyShape].self, forKey: kind))
        case .boolean: self = .boolean(try values.decode(Bool.self, forKey: kind))
        case .null: self = .null
        case .integer: self = .integer(try values.decode(Int.self, forKey: kind))
        case .number: self = .number
        case .omitted: self = .omitted(try values.decode(Int.self, forKey: kind))
        case .string, .hidden: self = .text(try ReplyText(from: decoder))
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Kind.self)
        switch self {
        case .object(let fields): try values.encode(fields, forKey: .object)
        case .array(let items): try values.encode(items, forKey: .array)
        case .boolean(let value): try values.encode(value, forKey: .boolean)
        case .null: try values.encode(true, forKey: .null)
        case .integer(let value): try values.encode(value, forKey: .integer)
        case .number: try values.encode(true, forKey: .number)
        case .omitted(let count): try values.encode(count, forKey: .omitted)
        case .text(let text): try text.encode(to: encoder)
        }
    }

    /// The shape as one line, such as `{"result": true, "phone": <13 characters>, "list": [1, 2, 3 more]}`.
    var summary: String {
        switch self {
        case .object(let fields): return "{" + fields.map(\.summary).joined(separator: ", ") + "}"
        case .array(let items): return "[" + items.map(\.summary).joined(separator: ", ") + "]"
        case .boolean(let value): return value ? "true" : "false"
        case .null: return "null"
        case .integer(let value): return String(value)
        case .number: return "<number>"
        case .text(let text): return text.summary
        case .omitted(let count): return "\(count) more"
        }
    }
}

/// One field of a JSON object. A field without a key stands for the fields past the worker's limits.
struct ReplyField: Codable, Equatable {
    let key: ReplyText?
    let value: ReplyShape

    var summary: String { key.map { "\($0.summary): \(value.summary)" } ?? value.summary }
}

/// A string of the reply, kept when short and without a run of four digits, otherwise only its length.
enum ReplyText: Codable, Equatable {
    case kept(String)
    case hidden(length: Int)

    private enum Kind: String, CodingKey { case string, hidden }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Kind.self)
        if let text = try values.decodeIfPresent(String.self, forKey: .string) {
            self = .kept(text)
        } else {
            self = .hidden(length: try values.decode(Int.self, forKey: .hidden))
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Kind.self)
        switch self {
        case .kept(let text): try values.encode(text, forKey: .string)
        case .hidden(let length): try values.encode(length, forKey: .hidden)
        }
    }

    var summary: String {
        switch self {
        case .kept(let text): return "\"\(text)\""
        case .hidden(let length): return "<\(length) characters>"
        }
    }
}
