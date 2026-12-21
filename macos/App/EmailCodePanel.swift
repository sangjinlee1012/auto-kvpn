// A single, nonmodal window for a manually entered KAIST email code. No mailbox or clipboard observer.
import AppKit

/// A refresh must not reopen a dismissed panel, even if another event updates the status every second.
struct EmailPrompt {
    private(set) var current: WorkID<PromptWork>?

    mutating func update(_ display: Display, email: Bool) -> Bool {
        let next = email ? display.codePrompt : nil
        guard next != current else { return false }
        current = next
        return true
    }
}

@MainActor
final class EmailCodePanel: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let field = NSTextField()
    let verify = NSButton(title: "Verify", target: nil, action: nil)
    let remaining = NSTextField(labelWithString: "")
    let hint = NSTextField(labelWithString: "")
    private let deadline: Deadline
    private let submit: (String) -> Void
    private var timer: Timer?
    private var finished = false

    init(deadline: Deadline, submit: @escaping (String) -> Void) {
        self.deadline = deadline
        self.submit = submit
        super.init()
        window.title = "Auto KVPN"
        window.isReleasedWhenClosed = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self

        let title = NSTextField(labelWithString: "KAIST email code")
        title.font = TextRole.Drawing.emailHeading
        remaining.font = TextRole.Drawing.emailTime
        field.contentType = .oneTimeCode
        field.placeholderAttributedString = NSAttributedString(
            string: "6-digit code", attributes: [.foregroundColor: Palette.Drawing.neutral, .font: TextRole.Drawing.emailDigits])
        field.setAccessibilityLabel("KAIST email verification code")
        field.usesSingleLineMode = true
        field.delegate = self
        field.font = TextRole.Drawing.emailDigits
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let paste = NSButton(title: "Paste", target: self, action: #selector(pasteCode))
        paste.setAccessibilityLabel("Paste verification code")
        verify.keyEquivalent = "\r"
        verify.target = self
        verify.action = #selector(confirm)
        verify.isEnabled = false

        func row(_ views: NSView...) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.spacing = 8
            return stack
        }
        let stack = NSStackView(views: [row(title, NSView(), remaining), row(field, paste), row(hint, NSView(), verify)])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        stack.widthAnchor.constraint(equalToConstant: 344).isActive = true
        window.contentView = stack
        window.initialFirstResponder = field
        updateField()
        updateTime(at: Date())
        window.setContentSize(stack.fittingSize)
    }

    /// Only a deliberate click on the notification or menu requests keyboard focus.
    func show(focus: Bool) {
        guard !finished, Date() < deadline.date else { dismiss(); return }
        if !window.isVisible {
            if let screen = NSScreen.main?.visibleFrame {
                // Keep the top-right notification banner clear of the code field.
                let origin = NSPoint(x: screen.maxX - window.frame.width - 18, y: screen.maxY - 124)
                window.setFrameTopLeftPoint(origin)
                window.setFrame(window.constrainFrameRect(window.frame, to: NSScreen.main), display: false)
            }
            let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateTime(at: Date()) }
            }
            timer = clock
            RunLoop.main.add(clock, forMode: .common)
        }
        if focus {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(field)
        } else {
            window.orderFrontRegardless()
        }
    }

    func updateTime(at now: Date) {
        guard now < deadline.date else { dismiss(); return }
        remaining.stringValue = ReadingFormat.countdown(deadline.date.timeIntervalSince(now)) + " left"
    }

    func windowWillClose(_ notification: Notification) { dismiss() }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        window.orderOut(nil)
        field.abortEditing()
        field.stringValue = ""
        verify.isEnabled = false
    }

    /// Use the system paste command only on explicit input. Never send a code on paste or AutoFill.
    @objc private func pasteCode() {
        window.makeFirstResponder(field)
        field.selectText(nil)
        (field.currentEditor() as? NSTextView)?.pasteAsPlainText(nil)
    }

    func controlTextDidChange(_ notification: Notification) { updateField() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): confirm()
        case #selector(NSResponder.cancelOperation(_:)): dismiss()
        default: return false
        }
        return true
    }

    /// Accept copied whitespace, preserving leading zeroes. Never mine a message for a number.
    static func digits(_ text: String) -> String? {
        guard text.utf8.count <= 32 else { return nil }
        let clean = text.filter { !$0.isWhitespace }
        guard clean.utf8.count <= 6, clean.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return clean
    }

    func updateField() {
        guard let digits = Self.digits(field.stringValue) else {
            field.currentEditor()?.string = ""
            field.stringValue = ""
            verify.isEnabled = false
            hint.stringValue = "Enter only the six digits."
            return
        }
        if digits != field.stringValue { field.stringValue = digits }
        verify.isEnabled = !finished && SMSCode(digits) != nil
        hint.stringValue = deadline.title(relativeTo: Date())
    }

    @objc func confirm() {
        guard !finished, Date() < deadline.date else { dismiss(); return }
        guard let digits = Self.digits(field.stringValue), SMSCode(digits) != nil else {
            hint.stringValue = "Enter all six digits."
            return
        }
        finished = true
        verify.isEnabled = false
        // The controller checks the original prompt identity again before accepting a submission.
        dismiss()
        submit(digits)
    }
}
