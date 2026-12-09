// The dialog in which the person types the SMS code of a sign-in, and until when it is accepted (SGN-6).
import AppKit

/// The code dialog: its question, its deadline and its field. `MenuApp` runs it for the prompt the person saw.
struct CodeDialog {
    let alert: NSAlert
    /// Where the code is typed. A plain field, not a secure one: a one-time code is no secret from the person typing
    /// it, and a typo hidden behind dots costs a whole sign-in and its SMS.
    let field: NSTextField
    /// The deadline's sentence, " Enter by 14:32:10.", kept after an error message replaces the instruction.
    let deadline: String

    init(deadline: Deadline?, now: Date) {
        alert = NSAlert()
        alert.messageText = "Enter the verification code"
        self.deadline = deadline.map { " " + $0.title(relativeTo: now) + "." } ?? ""
        alert.informativeText = "Type the six-digit code from the KVPN text that KAIST just sent to your phone." + self.deadline
        field = NSTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 26))
        alert.accessoryView = field
        alert.addButton(withTitle: "Submit")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
    }
}
