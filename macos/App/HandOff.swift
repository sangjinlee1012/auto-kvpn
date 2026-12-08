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
// Steps that open another app on purpose, such as System Settings for Full Disk Access, Messages or the help in a
// browser, are the person's move to that app, and the app does not pull them back. Auto KVPN's own alerts, such as
// the code dialog, are its own windows, after which AppKit returns the key window by itself.
import AppKit

struct HandOff {
    /// The window that is key before the dialog, nil when none is.
    var keyWindow: () -> NSWindow? = { NSApp?.keyWindow }
    /// Brings `window` to the front as the key window of the active app.
    var bringBack: (NSWindow) -> Void = { window in
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// The app's hand-off.
    static let app = HandOff()

    /// Runs `work`, which may show a dialog of macOS and returns when it ends, then brings back the window that was
    /// key, also when `work` throws. A window closed meanwhile, such as a panel that closed, stays closed.
    func returning<T>(_ work: () throws -> T) rethrows -> T {
        let window = keyWindow()
        defer { if let window, window.isVisible { bringBack(window) } }
        return try work()
    }

    /// For a dialog that answers later, such as the notification prompt: notes the key window now, and returns what
    /// to call when the dialog has answered, on the main thread.
    func returnLater() -> () -> Void {
        let window = keyWindow()
        return { if let window, window.isVisible { bringBack(window) } }
    }
}
