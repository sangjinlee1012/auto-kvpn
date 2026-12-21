// The one classification of what stops, interrupts or holds the requested connection. Every problem sentence,
// fix, notification delay, Activity cause and renewal issue is derived here, so a new cause is a new case and
// the compiler lists each derivation to complete.
import Foundation
import Security

/// Everything that stops, interrupts or holds the requested connection. Closed: a new cause is a new case.
enum Problem: Equatable {
    // The path before sign-in. `service` is the network service name as System Settings shows it.
    case noNetwork
    /// The network gave no usable address. `savedOn` names another service of the same port that holds the
    /// settings this one lacks, as when a dock is plugged into a different port.
    case noAddress(service: String, savedOn: String?)
    case captivePortal(service: String)
    case noDNSServer(service: String, savedOn: String?, savedDNS: [String])
    case dnsNotAnswering(service: String, servers: [String])
    case internetUnreachable(service: String)
    case serverUnreachable
    case serverUnconfirmed
    /// This Mac is asleep. The requested connection is held until wake.
    case asleep

    // The account and the saved choice.
    case noAccount
    case keychain(KeychainProblem)
    /// The preferences file could not be read. It is preserved at `path`. `format` names its version when it
    /// is a major format version this app does not read, as one a newer Auto KVPN wrote.
    case settingsUnreadable(path: String, format: FormatVersion?)
    /// The saved Connect or Disconnect choice could not be written.
    case choiceNotSaved(SavedChoice)

    // The sign-in, from the worker's codes or the controller's deadlines.
    case signIn(SignInFailure)

    // The helper and the tunnel.
    case helperUnanswered
    case helperIncompatible(found: FormatVersion?)
    case helperRefused(HelperRefusal)
    case network(NetworkFailure)
    /// KAIST's DNS did not answer through a configured tunnel twice in a row.
    case kaistSilent
    case sessionExpiredBeforeStart
}

/// Why a sign-in stopped, from the worker's codes or the machine's deadlines.
enum SignInFailure: Equatable {
    /// The code must be typed, because Messages cannot be read for the given reason, or nil when only
    /// automatic reading was not set up.
    case codeNeeded(unreadable: SMSReason?)
    /// The code of KAIST's email must be typed, because this sign-in asked for an email code.
    case emailCodeNeeded
    /// Messages is read, but the KVPN text has not reached this Mac within `SignIn.textExpected`. A code
    /// typed before `deadline` still finishes the sign-in.
    case textNotArrived(deadline: Date)
    /// The code was verified and KAIST asks whether to replace another session of this account.
    case consentNeeded
    /// Retried automatically before the code request, paused after it so no second code is sent.
    case serviceUnreachable(httpStatus: Int?, afterSMS: Bool)
    /// The sign-in service answered with an HTTP status that a retry does not change.
    case serviceRejected(httpStatus: Int)
    case accountRejected
    /// KAIST's reply to the code request was an unambiguous refusal, so no code comes.
    case codeRequestRefused
    /// The attempt ended while waiting for the code. The reason Messages could not be read, if any.
    case codeTimedOut(unreadable: SMSReason?)
    case codeNotEntered
    case otherSessionNotReplaced
    case consentExpired
    case consentInterrupted
    case interruptedAfterSMS
    case certificateRejected
    case unsafeRedirect
    case pageChanged(GatewayStep)
    /// Only the Python exception type, never its text.
    case unexpected(errorType: String)
    case timedOut
    case endedWithoutSession
    case invalidSession
    case couldNotStart

    /// The Setup item that shows this same cause: Messages that cannot be read, or a text that did not reach this Mac.
    var setupItem: Readiness.Item? {
        switch self {
        case .codeNeeded(_?), .codeTimedOut(_?): return .messagesAccess
        case .textNotArrived: return .codeDelivery
        case .codeNeeded(nil), .emailCodeNeeded, .codeTimedOut(nil), .consentNeeded, .serviceUnreachable, .serviceRejected,
             .accountRejected, .codeRequestRefused, .codeNotEntered, .otherSessionNotReplaced, .consentExpired,
             .consentInterrupted, .interruptedAfterSMS, .certificateRejected, .unsafeRedirect, .pageChanged,
             .unexpected, .timedOut, .endedWithoutSession, .invalidSession, .couldNotStart:
            return nil
        }
    }

    /// Whether the sign-in ended after it asked KAIST for a code, of which the cause may be a code that did not
    /// arrive. Send Code by Email is offered for these (`Machine.offersEmailCode`).
    var followsCodeRequest: Bool {
        switch self {
        case .codeRequestRefused, .codeTimedOut, .codeNotEntered, .interruptedAfterSMS: return true
        case .serviceUnreachable(_, let afterSMS): return afterSMS
        case .codeNeeded, .emailCodeNeeded, .textNotArrived, .consentNeeded, .serviceRejected, .accountRejected,
             .otherSessionNotReplaced, .consentExpired, .consentInterrupted, .certificateRejected, .unsafeRedirect,
             .pageChanged, .unexpected, .timedOut, .endedWithoutSession, .invalidSession, .couldNotStart:
            return false
        }
    }
}

/// The saved choice that could not be written.
enum SavedChoice: Equatable {
    case connect, disconnect
}

/// Why Messages cannot supply the code (`kvpn_sms.REASONS`). `WorkerCodeTests` compares the two sets.
enum SMSReason: String, Codable, CaseIterable {
    case permission
    case noMessages = "no-messages"
    case noSender = "no-sender"
    case database
}

/// Where the sign-in stopped on a page it did not recognize (`kvpn_gateway.GATEWAY_STEPS`). `WorkerCodeTests`
/// compares the two sets, except `unrecognized`, which only this app uses.
enum GatewayStep: String, CaseIterable {
    case noticeAmbiguous = "notice-ambiguous"
    case noticeDestination = "notice-destination"
    case noticeRedirect = "notice-redirect"
    case loginForm = "login-form"
    case loginDestination = "login-destination"
    case confirmationForm = "confirmation-form"
    case sessionCookie = "session-cookie"
    case portalCode = "portal-code"
    case verificationResponse = "verification-response"
    case oauthStatus = "oauth-status"
    case oauthToken = "oauth-token"
    case largePage = "large-page"
    case cancelled
    /// A reason this build does not know. Worker and app ship together, so this marks a defect.
    case unrecognized
}

/// Why the saved password did not read without a dialog, with Keychain's status where it gave one.
enum KeychainProblem: Equatable {
    case missing
    case denied(OSStatus)
    case unreadable
    case interactionPolicy(OSStatus)

    /// The one fix of each Keychain problem, which the connection, the readiness list and Account all read: a saved
    /// password that macOS will not hand over silently needs Allow Keychain Access, which shows macOS's dialog at
    /// once, and one that is missing or holds no password needs Account's form.
    var fix: Fix {
        switch self {
        case .denied, .interactionPolicy: return .allowKeychainAccess
        case .missing, .unreadable: return .account
        }
    }

    /// The Keychain result kept as renewal evidence.
    var status: OSStatus? {
        switch self {
        case .missing: return errSecItemNotFound
        case .denied(let status), .interactionPolicy(let status): return status
        case .unreadable: return nil
        }
    }
}

/// What the person can do about a problem or a readiness item. The status panel and Setup offer the action, and
/// CLI status names a connection problem's fix.
enum Fix: String {
    case enterCode = "enter-code"
    case fullDiskAccess = "full-disk-access"
    case messages
    case account
    case signInPage = "sign-in-page"
    case networkSettings = "network-settings"
    /// Restart the installed helper with the administrator password. The raw value is the name `status --json`
    /// reports, so it keeps its earlier name.
    case restartHelper = "repair-helper"
    case reinstall
    case replaceSession = "replace-session"
    case restartReplacement = "restart-replacement"
    /// Ask macOS to allow Auto KVPN's notifications, the first time.
    case allowNotifications = "allow-notifications"
    /// Show macOS's Keychain dialog for the saved password, at once, from where the person is.
    case allowKeychainAccess = "allow-keychain-access"
    /// Open Notifications in System Settings, after notifications were turned off there.
    case notificationSettings = "notification-settings"

    var title: String {
        switch self {
        case .enterCode: return "Enter Verification Code…"
        case .fullDiskAccess: return "Open Full Disk Access Settings…"
        case .messages: return "Open Messages"
        case .account: return "Open Account Settings…"
        case .signInPage: return "Open Network Sign-in Page"
        case .networkSettings: return "Open Network Settings…"
        case .restartHelper: return "Restart Helper…"
        case .reinstall: return "Open Installation Help"
        case .replaceSession: return "Replace Other Session"
        case .restartReplacement: return "Sign In Again"
        case .allowNotifications: return "Allow Notifications"
        case .allowKeychainAccess: return "Allow Keychain Access…"
        case .notificationSettings: return "Open Notification Settings…"
        }
    }
}

extension Problem {
    /// The Setup item that shows this same cause, or nil when Setup has none, so the status shows a cause once: in
    /// the connection's state, with its fix in the action row, and not again in Setup's group. Each case is
    /// classified here, without a default, so a new problem cannot be left out.
    var setupItem: Readiness.Item? {
        switch self {
        case .noAccount, .keychain, .settingsUnreadable: return .password
        case .helperUnanswered, .helperIncompatible: return .helper
        case .helperRefused(let refusal): return refusal == .sessionRequired ? nil : .helper
        case .signIn(let failure): return failure.setupItem
        case .noNetwork, .noAddress, .captivePortal, .noDNSServer, .dnsNotAnswering, .internetUnreachable,
             .serverUnreachable, .serverUnconfirmed, .asleep, .choiceNotSaved, .network, .kaistSilent,
             .sessionExpiredBeforeStart:
            return nil
        }
    }

    /// The first link of the path to KAIST that this problem breaks.
    var link: PathLink {
        switch self {
        case .noNetwork, .noAddress, .asleep: return .network
        case .captivePortal, .noDNSServer, .dnsNotAnswering, .internetUnreachable: return .internet
        case .serverUnreachable, .serverUnconfirmed: return .server
        case .noAccount, .keychain, .settingsUnreadable, .choiceNotSaved, .signIn, .sessionExpiredBeforeStart: return .signIn
        case .helperUnanswered, .helperIncompatible, .helperRefused, .network: return .tunnel
        case .kaistSilent: return .kaist
        }
    }

    /// The one action the status panel offers. Nil when only waiting or Retry Now, or Request New Code, helps.
    var fix: Fix? {
        switch self {
        case .noNetwork, .asleep, .serverUnreachable, .serverUnconfirmed, .kaistSilent, .sessionExpiredBeforeStart,
             .choiceNotSaved:
            return nil
        case .noAddress, .noDNSServer, .dnsNotAnswering, .internetUnreachable: return .networkSettings
        case .captivePortal: return .signInPage
        case .noAccount, .settingsUnreadable: return .account
        case .keychain(let problem): return problem.fix
        case .helperUnanswered: return .restartHelper
        case .helperIncompatible: return .reinstall
        case .helperRefused(let refusal): return refusal == .sessionRequired ? nil : .restartHelper
        case .network(let failure): return failure == .runtimeUnavailable ? .reinstall : nil
        case .signIn(let failure):
            switch failure {
            case .codeNeeded(let reason): return reason?.fix ?? .enterCode
            case .textNotArrived, .emailCodeNeeded: return .enterCode
            case .codeTimedOut(let reason): return reason?.fix
            case .consentNeeded: return .replaceSession
            case .accountRejected: return .account
            case .otherSessionNotReplaced, .consentExpired, .consentInterrupted: return .restartReplacement
            case .serviceUnreachable, .serviceRejected, .codeRequestRefused, .codeNotEntered, .interruptedAfterSMS,
                 .certificateRejected, .unsafeRedirect, .pageChanged, .unexpected, .timedOut, .endedWithoutSession, .invalidSession, .couldNotStart:
                return nil
            }
        }
    }

    /// Who moves the connection on while this problem holds it and Auto KVPN still acts on it: Auto KVPN alone,
    /// Auto KVPN or the person, or only the person. A pause holds every problem for the person, which
    /// `Machine.mover` decides.
    var mover: Mover {
        switch self {
        case .noNetwork, .internetUnreachable, .serverUnreachable, .serverUnconfirmed, .asleep, .kaistSilent: return .app
        case .noAddress(_, nil): return .app
        // The path is checked again on the retry delays, so a fix in Network Settings or the portal is found by itself.
        case .noAddress, .noDNSServer: return .appOrPerson(.networkSettings)
        case .dnsNotAnswering: return .appOrPerson(.dns)
        case .captivePortal: return .appOrPerson(.networkSignIn)
        case .network(let failure): return failure.retryable ? .app : .person(.action)
        case .signIn(.serviceUnreachable(_, afterSMS: false)): return .app
        // Messages is still read until the deadline, and a typed code finishes the sign-in as well.
        case .signIn(.textNotArrived): return .appOrPerson(.smsCode)
        // The helper is asked every ten seconds, so one that answers again, as after launchd restarts it, is found.
        case .helperUnanswered: return .appOrPerson(.helper)
        case .helperIncompatible: return .person(.reinstall)
        case .noAccount, .keychain, .settingsUnreadable, .choiceNotSaved, .signIn, .helperRefused, .sessionExpiredBeforeStart:
            return .person(.action)
        }
    }

    /// How long, in seconds, the problem lasts before a notification. Nil: never notify, because the menu already
    /// says it and no action helps (no network, sleep).
    var notifyAfter: TimeInterval? {
        switch self {
        case .noNetwork, .asleep: return nil
        // A dock or Wi-Fi often settles within a minute.
        case .noAddress, .noDNSServer, .dnsNotAnswering, .internetUnreachable, .kaistSilent: return 60
        case .signIn(.serviceUnreachable(_, afterSMS: false)): return 60
        case .network(let failure): return failure.retryable ? 60 : 0
        // KAIST's server is down for maintenance for minutes at a time.
        case .serverUnreachable, .serverUnconfirmed: return 180
        case .captivePortal, .noAccount, .keychain, .settingsUnreadable, .choiceNotSaved, .signIn, .helperUnanswered,
             .helperIncompatible, .helperRefused, .sessionExpiredBeforeStart:
            return 0
        }
    }

    /// The one sentence that names the problem and what happens next. A paused sign-in's sentence names no retry
    /// control, because the control's own name says what it does there (`Display.retryTitle`).
    var sentence: String {
        switch self {
        case .noNetwork: return "No network. Auto KVPN connects when this Mac joins Wi-Fi or Ethernet."
        case .noAddress(let service, let savedOn?):
            return "“\(service)” got no address. Its saved settings are on “\(savedOn)”, which happens when a dock is "
                + "plugged into a different port of the Mac. Use the port used before, or give “\(service)” the same settings."
        case .noAddress(let service, nil): return "“\(service)” is connected but got no address from the network."
        case .captivePortal(let service): return "“\(service)” asks you to sign in to it before it allows internet access."
        case .noDNSServer(let service, let savedOn, let savedDNS):
            var sentence = "“\(service)” has no DNS server, so no name can be looked up."
            if let savedOn, !savedDNS.isEmpty {
                sentence += " “\(savedOn)” has \(savedDNS.joined(separator: " and ")) saved, which happens when "
                    + "a dock is plugged into a different port of the Mac."
            }
            return sentence
        case .dnsNotAnswering(let service, let servers):
            let listed = servers.isEmpty ? "" : " (\(servers.joined(separator: ", ")))"
            return "The connectivity-check name could not be resolved on “\(service)”\(listed), and KVPN is not reachable yet."
        case .internetUnreachable(let service):
            return "Neither the connectivity check nor KVPN answered on “\(service)”. Auto KVPN keeps trying. You can also choose another network."
        case .serverUnreachable:
            return "The KVPN server does not answer from this network. KAIST may be down, or this network may block VPNs. Auto KVPN keeps trying."
        case .serverUnconfirmed: return "KVPN reachability has not been confirmed yet. Auto KVPN keeps checking."
        case .asleep: return "This Mac is asleep. Auto KVPN reconnects after wake."
        case .noAccount: return "No KAIST account is saved. Save it in Settings."
        case .keychain(let problem):
            switch problem {
            case .interactionPolicy: return "Keychain access could not be prepared. Choose Allow Keychain Access… to try again."
            case .missing: return "No KAIST password is saved. Save it in Account Settings."
            // Each reinstall of the locally signed app loses its silent Keychain access. The status number
            // stays in the renewal evidence, never in the sentence.
            case .denied:
                return "Auto KVPN was reinstalled, so macOS needs your permission again to read the KAIST password. Choose "
                    + "Allow Keychain Access…, then Allow in the macOS dialog. You do not need to re-enter the KAIST password."
            case .unreadable: return "The saved KAIST password could not be read. Save it again in Account Settings."
            }
        case .settingsUnreadable(let path, let format?):
            return "Saved settings are format \(format), and this version of Auto KVPN reads format "
                + "\(FormatVersions.accountPreferences.major). They have not been overwritten. Install the newer version of "
                + "Auto KVPN, or move \(path) aside and reopen Auto KVPN to set up again."
        case .settingsUnreadable(let path, nil):
            return "Saved settings could not be read. They have not been overwritten. Restore \(path) from a backup, or "
                + "move it aside and reopen Auto KVPN to set up again. If you installed an older version, reinstall the newer version first."
        case .choiceNotSaved(.connect): return "Could not save the connection request. Free disk space and choose Connect again."
        case .choiceNotSaved(.disconnect):
            return "The Disconnect choice could not be saved, so Auto KVPN would connect again after it restarts. Free disk "
                + "space and choose Disconnect again."
        case .signIn(let failure): return failure.sentence
        case .helperUnanswered:
            return "Auto KVPN's system helper is not answering, so the connection cannot be changed or checked."
        case .helperIncompatible(let found):
            let helper = found.map { "protocol \($0)" } ?? "no stated protocol"
            return "The system helper is from another version of Auto KVPN (\(helper), this app \(FormatVersions.helperProtocol)). "
                + Self.reinstallStep
        case .helperRefused(let refusal):
            switch refusal {
            case .sessionRequired: return "A new sign-in is required."
            case .invalidRequest, .unsupportedOperation:
                return "The system helper refused the app's request. " + Self.reinstallStep
            case .notPermitted: return "The system helper refused the app's request. Choose Restart Helper…"
            case .operationFailed:
                return "The system helper could not complete the request. If this keeps happening, choose Restart Helper…"
            }
        case .network(let failure): return failure.sentence
        case .kaistSilent:
            return "The tunnel is configured, but KAIST's DNS did not answer through it twice in a row. Auto KVPN keeps checking."
        case .sessionExpiredBeforeStart: return "The session expired before the tunnel could start."
        }
    }

    /// The stored Activity cause. A projection for the saved format, never decided elsewhere.
    var activityCause: ActivityCause {
        switch self {
        case .noNetwork, .noAddress, .asleep: return .network
        case .captivePortal: return .portal
        case .noDNSServer, .dnsNotAnswering, .internetUnreachable: return .internet
        case .serverUnreachable, .serverUnconfirmed: return .server
        case .noAccount, .keychain, .settingsUnreadable, .choiceNotSaved: return .account
        case .helperUnanswered, .helperIncompatible, .helperRefused: return .installation
        case .network(let failure): return failure == .runtimeUnavailable ? .installation : .tunnel
        case .kaistSilent: return .kaist
        case .sessionExpiredBeforeStart: return .signIn
        case .signIn(let failure):
            switch failure {
            case .accountRejected: return .account
            case .consentNeeded, .otherSessionNotReplaced, .consentExpired, .consentInterrupted: return .otherSession
            default: return .signIn
            }
        }
    }

    /// The stored renewal issue. A projection for the saved format, never decided elsewhere.
    var renewalIssue: RenewalIssue {
        switch self {
        case .noNetwork, .noAddress, .captivePortal, .noDNSServer, .dnsNotAnswering, .internetUnreachable,
             .serverUnreachable, .serverUnconfirmed, .asleep:
            return .path(activityCause)
        case .noAccount, .settingsUnreadable, .choiceNotSaved: return .credentialsUnavailable(keychainStatus: nil)
        case .keychain(let problem): return .credentialsUnavailable(keychainStatus: problem.status)
        case .helperUnanswered: return .helperUnavailable
        case .helperIncompatible: return .helperIncompatible
        case .helperRefused: return .tunnelStart
        case .network: return .networkConfiguration
        case .kaistSilent: return .kaistUnanswered
        case .sessionExpiredBeforeStart: return .expiredSession
        case .signIn(let failure):
            switch failure {
            case .codeNeeded(let reason): return .verificationCodeRequired(reason.map(RenewalIssue.SMSReason.init))
            case .textNotArrived, .emailCodeNeeded: return .verificationCodeRequired(nil)
            case .consentNeeded: return .replacementConfirmation
            case .serviceUnreachable: return .signInNetwork
            case .serviceRejected, .pageChanged: return .signInProtocol
            case .accountRejected: return .signInAccount
            case .codeRequestRefused: return .codeRequestRefused
            case .codeTimedOut(let reason): return .signInCode(reason.map(RenewalIssue.SMSReason.init))
            case .codeNotEntered: return .signInVerification
            case .otherSessionNotReplaced: return .signInSession
            case .consentExpired: return .confirmationExpired
            case .consentInterrupted: return .confirmationInterrupted
            case .interruptedAfterSMS: return .signInInterrupted
            case .certificateRejected, .unsafeRedirect: return .signInSecurity
            case .unexpected: return .signInUnexpected
            case .timedOut: return .signInTimeout
            case .endedWithoutSession: return .signInEnded
            case .invalidSession: return .invalidSession
            case .couldNotStart: return .signInStartFailed
            }
        }
    }
}

extension Problem {
    /// The one way to install the app and the helper together, which no button can do.
    static let reinstallStep = "Reinstall both: in Terminal, run ./scripts/install.sh in the folder you cloned Auto KVPN into."

    /// Where a person reports a failure that repeats and that the app cannot diagnose, without the https:// prefix so
    /// that it fits a sentence.
    static let reportPlace = "github.com/sangjinlee1012/auto-kvpn/issues"
}

extension SignInFailure {
    /// A text that is missing on this Mac is either not forwarded, or it never reached the iPhone because KAIST did
    /// not send it or it is late. The person tells them apart on the iPhone, so every sentence about a missing text
    /// says both.
    static let missingOnIPhoneToo = " If the KVPN text is not on your iPhone either, KAIST did not send it or it has not arrived yet."
    private static let restart = " Start a new sign-in to continue. KAIST may send another code and ask for confirmation again."
    private static let retry = " If it repeats, report it at \(Problem.reportPlace) or use KAIST's official client, Ivanti Secure Access."

    var sentence: String {
        switch self {
        case .codeNeeded(let reason): return reason?.sentence ?? "Enter the SMS code sent to your phone."
        case .emailCodeNeeded: return "Enter the code from the email that KAIST sent to your KAIST account's address."
        case .textNotArrived(let deadline):
            let time = ReadingFormat.time(deadline, relativeTo: deadline, seconds: true)
            return "The code has not reached this Mac yet. Auto KVPN keeps reading until \(time). You can type it from your "
                + "iPhone at any time."
        case .consentNeeded: return "Your code was verified. Replacing the active session ends that connection."
        case .serviceUnreachable(let status, let afterSMS):
            let cause = status.map { "The sign-in service returned HTTP \($0)." } ?? "The sign-in service could not be reached."
            guard afterSMS else { return cause }
            return cause + " A code was already requested. Automatic sign-in is paused to avoid repeated codes."
        case .serviceRejected(let status): return "The sign-in service returned HTTP \(status)."
        case .accountRejected:
            return "The KVPN server rejected the sign-in: wrong password, a locked account, or the sign-in took too long."
        case .codeRequestRefused:
            return "KAIST did not accept the request for a verification code. Request a new one, or check the KAIST VPN web page."
        case .codeTimedOut(let reason):
            var sentence = reason == nil
                ? "No KVPN text reached this Mac, and no code was typed before the sign-in's deadline. This sign-in has ended."
                : "No SMS code was received before the sign-in's deadline. This sign-in has ended."
            sentence += Self.missingOnIPhoneToo
            if reason == .permission { sentence += " For automatic SMS entry, allow Auto KVPN in Full Disk Access." }
            if reason == .noMessages { sentence += " For automatic SMS entry, enable Text Message Forwarding to this Mac." }
            return sentence
        case .codeNotEntered: return "No verification code was entered before the sign-in's deadline. This sign-in has ended."
        case .otherSessionNotReplaced: return "The other session of this account was not replaced." + Self.restart
        case .consentExpired: return "Confirmation expired." + Self.restart
        case .consentInterrupted: return "Confirmation was interrupted." + Self.restart
        case .interruptedAfterSMS:
            return "Sign-in was interrupted after a code was requested. Automatic sign-in is paused to avoid repeated codes."
        case .certificateRejected:
            return "The sign-in server certificate could not be verified. Check this Mac's date and network. Certificate "
                + "verification stays enabled. Try again after correcting the problem."
        case .unsafeRedirect: return "The sign-in service pointed to an unexpected address. Sign-in was stopped safely."
        case .pageChanged(let step): return step.sentence + Self.retry
        case .unexpected(let type):
            // The Python class name is a detail for a report, so it follows the sentence instead of being its noun.
            let detail = type == "error" ? "" : " (\(type))"
            return "Sign-in stopped on an unexpected error\(detail). If it repeats, the KAIST sign-in page may have changed."
        case .timedOut: return "Sign-in timed out after five minutes."
        case .endedWithoutSession: return "Sign-in ended without a session."
        case .invalidSession: return "Sign-in returned invalid session data."
        case .couldNotStart: return "The sign-in could not start. If it repeats, reinstall Auto KVPN."
        }
    }
}

extension GatewayStep {
    var sentence: String {
        switch self {
        case .noticeAmbiguous: return "The KVPN server showed an ambiguous notice page. Stopped before sign-in."
        case .noticeDestination: return "The KVPN server's notice led to an unexpected destination. Stopped before sign-in."
        case .noticeRedirect: return "Unexpected redirect after the KVPN server's notice. Stopped before sign-in."
        case .loginForm:
            return "The KVPN server did not show a sign-in form (maintenance, a notice, or a changed page). No code was requested."
        case .loginDestination: return "Unexpected sign-in form destination. Stopped before sign-in."
        case .confirmationForm:
            return "KAIST reported another active session on a page this version cannot answer. The other session was not replaced."
        case .sessionCookie: return "The sign-in did not return a session cookie. The sign-in page may have changed."
        case .portalCode:
            return "The two-factor portal returned no correlation code. Check that this KAIST ID is registered for two-factor sign-in."
        case .verificationResponse: return "The verification service did not return the expected sign-in response."
        case .oauthStatus: return "The verification result page returned an error."
        case .oauthToken: return "The code was accepted, but the verification result page held no second-factor token."
        case .largePage: return "The sign-in service returned an unexpectedly large page. Sign-in was stopped."
        case .cancelled: return "Sign-in cancelled."
        case .unrecognized: return "The sign-in stopped at a step this version does not recognize."
        }
    }
}

extension SMSReason {
    /// Why the code cannot be read automatically, and what to do. Shared by the code prompt and Setup.
    var sentence: String {
        switch self {
        case .permission:
            return "macOS does not let Auto KVPN read Messages, so the SMS code cannot be read automatically. Turn on Auto "
                + "KVPN in Full Disk Access, and the code is read as soon as macOS allows it. Or enter the code by hand."
        case .noMessages:
            return "Messages on this Mac has no texts, so the SMS code cannot be read automatically. On your iPhone, turn on "
                + "Settings → Apps → Messages → Text Message Forwarding for this Mac, and the code is read when it arrives. "
                + "Or enter the code by hand."
        case .noSender:
            return "Auto KVPN could not tell which sender sends KVPN codes: Messages holds no KVPN code text from the last "
                + "30 days, or texts from more than one sender. Type the next code by hand. Later codes are then read automatically."
        case .database: return "Messages is busy or could not be read, so enter the code by hand."
        }
    }

    /// The setting that lets codes be read again. Nil when typing the code is the only way.
    var fix: Fix? {
        switch self {
        case .permission: return .fullDiskAccess
        case .noMessages: return .messages
        case .noSender, .database: return nil
        }
    }
}

extension RenewalIssue.SMSReason {
    init(_ reason: SMSReason) {
        switch reason {
        case .permission: self = .permission
        case .noMessages: self = .noMessages
        case .noSender: self = .noSender
        case .database: self = .database
        }
    }
}

extension NetworkFailure {
    var sentence: String {
        switch self {
        case .ownershipUnreadable:
            return "Saved VPN route ownership is unreadable. It has been preserved. Restart this Mac to clear temporary routes before connecting again."
        case .journalUnavailable:
            return "VPN route ownership could not be saved. Auto KVPN retries cleanup. Check free disk space if this continues."
        case .cleanupPending:
            return "Previous VPN routes or DNS could not be removed yet. Auto KVPN retries cleanup before continuing."
        case .routeObservationFailed:
            return "macOS did not return a readable routing table. Auto KVPN retries without discarding route ownership."
        case .routeConflict:
            return "A required VPN route already exists. Disconnect other VPN clients, then choose Retry Now."
        case .routeInstallFailed:
            return "A VPN route could not be installed. Auto KVPN retries automatically."
        case .interfaceUnavailable:
            return "The VPN interface could not be configured. Auto KVPN rebuilds the tunnel automatically."
        case .dnsUnavailable:
            return "Temporary VPN DNS could not be configured. Auto KVPN retries automatically."
        case .hookFailed:
            return "Setting up the tunnel's routes and DNS failed. Auto KVPN cleans up and rebuilds the tunnel automatically."
        case .unsupportedConfiguration:
            return "KVPN supplied an unsupported network configuration. Choose Retry Now to try again. If it repeats, report it at \(Problem.reportPlace) or use KAIST's official client, Ivanti Secure Access."
        case .runtimeUnavailable:
            return "The installed VPN runtime could not be launched. Run the installer to repair the app and helper, then choose Retry Now."
        case .unclassified:
            return "The VPN network operation failed without a recognized diagnosis. Choose Retry Now. If it repeats, report it at \(Problem.reportPlace) with Activity and the installed version."
        }
    }
}

// MARK: The worker's codes

/// The kinds of the sign-in worker's `error` event (`auth_worker.ERROR_KINDS`). `WorkerCodeTests` compares the
/// two sets.
enum WorkerErrorKind: String, CaseIterable {
    case replacementExpired = "replacement-expired"
    case session, code
    case codeRefused = "code-refused"
    case account, verification, security
    case `protocol`
    case network, unexpected
}

extension SignInFailure {
    /// The sign-in worker's `error` event, which carries a kind, a reason and typed numbers, never a sentence.
    /// A network failure reads as before the SMS request. The machine knows the step, so it marks one after it.
    init(workerError value: [String: Any]) {
        let reason = value["reason"] as? String
        let status = (value["http_status"] as? Int).flatMap { (100...599).contains($0) ? $0 : nil }
        switch (value["kind"] as? String).flatMap(WorkerErrorKind.init(rawValue:)) {
        case .replacementExpired?: self = .consentExpired
        case .network?: self = .serviceUnreachable(httpStatus: status, afterSMS: false)
        case .account?: self = .accountRejected
        case .code?: self = .codeTimedOut(unreadable: reason.flatMap(SMSReason.init))
        case .codeRefused?: self = .codeRequestRefused
        case .verification?: self = .codeNotEntered
        case .session?: self = .otherSessionNotReplaced
        case .security?: self = reason == "certificate" ? .certificateRejected : .unsafeRedirect
        case .protocol?:
            if reason == "http", let status { self = .serviceRejected(httpStatus: status) }
            else { self = .pageChanged(reason.flatMap(GatewayStep.init) ?? .unrecognized) }
        case .unexpected?, nil:
            // Only an identifier is kept, so no page content can reach the status or a notification.
            let type = value["error_type"] as? String ?? ""
            let identifier = type.range(of: "^[A-Za-z_][A-Za-z0-9_]{0,63}$", options: .regularExpression) != nil
            self = .unexpected(errorType: identifier ? type : "error")
        }
    }

    /// The same failure, marked as after the SMS request when it was. Only a network failure says so.
    func afterSMS(_ requested: Bool) -> SignInFailure {
        guard case .serviceUnreachable(let status, _) = self else { return self }
        return .serviceUnreachable(httpStatus: status, afterSMS: requested)
    }
}
