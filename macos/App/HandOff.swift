// The one owner of what is in front after Auto KVPN hands the person to a dialog of macOS and gets them back
// (STA-19).
//
// Some steps show a dialog that another process of macOS draws: the Keychain's password dialog when the person
// allows access to the saved password or saves a new one, the administrator dialog when the helper is repaired or
// the app removed, and the notification permission prompt. While it shows, that process is active. When it ends,
// macOS activates whichever app it chooses, often the one used before, so the window the person was working in,
// such as Settings on Account, falls behind other apps. For an app without a Dock icon that window then seems to
// have closed. So each such step runs through `HandOff`, which brings the window that was key back to the front
// and makes it key again, whether the dialog was allowed, denied or cancelled, so the person sees its result.
//
// One request at the moment the step returns is not enough. macOS grants activation cooperatively, and the dialog's
// process is still in front when the step returns, so the request can be refused, and macOS then activates another
// app. This was seen live: after the Keychain dialog the app stayed in the background until the person clicked the
// menu bar. So the return is asked again at `retryDelays` until the window is key in the active app, the window is
// ordered to the front whether or not the app is active, and each attempt is written to the system log under the
// category "handoff".
//
// Steps that open another app on purpose, such as System Settings for Full Disk Access, Messages or the help in a
// browser, are the person's move to that app, and the app does not pull them back. Auto KVPN's own alerts, such as
// the code dialog, are its own windows, after which AppKit returns the key window by itself.
import AppKit
import os

/// Brings the window that was key back after a step that shows a dialog of macOS. See the file's purpose above.
struct HandOff {
    /// The window that is key before the dialog, nil when none is.
    var keyWindow: () -> NSWindow? = { NSApp?.keyWindow }
    /// One request to bring `window` to the front as the key window of the active app. The window is ordered to the
    /// front of all apps' windows even when macOS refuses the activation.
    var bringBack: (NSWindow) -> Void = { window in
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKey()
    }
    /// Whether `window` is back: key, in the active app.
    var isBack: (NSWindow) -> Bool = { NSApp.isActive && $0.isKeyWindow }
    /// Runs work on the main thread after a delay in seconds.
    var after: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    /// Where each attempt to bring the window back is written: the system log, under the app's subsystem and the
    /// category "handoff". Nil writes nothing, as in tests.
    var log: Logger? = HandOff.systemLog

    /// The app's hand-off.
    static let app = HandOff()

    /// When the return is asked again, in seconds after the dialog ended, while the window is not back. macOS
    /// chooses the app it activates shortly after the dialog's process ends. Past 1.5 s the person may have moved to
    /// another app on purpose, and the app does not pull them back.
    static let retryDelays: [TimeInterval] = [0.15, 0.5, 1.5]

    static let systemLog = Logger(subsystem: "local.auto-kvpn.app", category: "handoff")

    /// Runs `work`, which may show a dialog of macOS and returns when it ends, then brings back the window that was
    /// key, also when `work` throws. A window closed meanwhile, such as a panel that closed, stays closed.
    func returning<T>(_ work: () throws -> T) rethrows -> T {
        let window = keyWindow()
        defer { if let window { restore(window) } }
        return try work()
    }

    /// For a dialog that answers later, such as the notification prompt: notes the key window now, and returns what
    /// to call when the dialog has answered, on the main thread.
    func returnLater() -> () -> Void {
        let window = keyWindow()
        return { if let window { restore(window) } }
    }

    /// Asks for `window` back now, and again at each of `retryDelays` while it is open and not back.
    private func restore(_ window: NSWindow) {
        guard window.isVisible else { return }
        log?.notice("dialog ended, back: \(isBack(window), privacy: .public)")
        bringBack(window)
        for delay in Self.retryDelays {
            after(delay) {
                guard window.isVisible else { return }
                let back = isBack(window)
                log?.notice("after \(delay, privacy: .public) s, back: \(back, privacy: .public)")
                if !back { bringBack(window) }
            }
        }
    }
}
