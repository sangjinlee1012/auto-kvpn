// How the verification code of a sign-in arrives: the one setting that says what KAIST is asked to send and
// whether Auto KVPN reads it. Saved in `preferences.json`, chosen in Setup, and sent to the sign-in worker.
import Foundation

/// How a sign-in's code arrives. The raw values are the worker's `delivery` request field
/// (`auth_worker.DELIVERIES`), which `WorkerCodeTests` compares in both directions, and the saved setting.
enum CodeDelivery: String, Codable, CaseIterable {
    /// KAIST sends a text, and Auto KVPN reads its code from Messages on this Mac. A code can also be typed.
    case automaticSMS = "automatic-sms"
    /// KAIST sends a text, and the person types its code. Messages is never read.
    case typedSMS = "typed-sms"
    /// KAIST sends an email, and the person types its code. Neither Messages nor a mailbox is read.
    case typedEmail = "typed-email"

    /// Whether Messages is read for the code, which the readiness items about Messages follow.
    var readsMessages: Bool { self == .automaticSMS }

    /// Whether KAIST is asked for an email instead of a text.
    var byEmail: Bool { self == .typedEmail }

    /// The choice's name in Setup.
    var title: String {
        switch self {
        case .automaticSMS: return "SMS, Automatic"
        case .typedSMS: return "SMS, Typed"
        case .typedEmail: return "Email, Typed"
        }
    }

    /// What the choice means for each sign-in, in one sentence, shown under the setting.
    var detail: String {
        switch self {
        case .automaticSMS: return "Each sign-in reads the code from the KVPN text in Messages on this Mac."
        case .typedSMS: return "Each sign-in asks you to type the code from the KVPN text. Messages is not read."
        case .typedEmail:
            return "Each sign-in asks you to type the code from KAIST's email. Auto KVPN reads neither Messages nor mail."
        }
    }
}
