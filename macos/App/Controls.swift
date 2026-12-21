// The one owner of the size and style of Auto KVPN's buttons and controls. There are two sizes:
//
// - An action is a main action of a place, at the regular control size: the connection's action row, the Setup
//   footer, Account's Save and Allow Keychain Access…, Activity's footer and Try Again, and the link-like titles
//   in a heading or a footer, such as Recent Problems, Activity…, Settings… and Help. It is bordered, prominent
//   or borderless. Regular is the platform's default size, so a place uses it unless it is a row of text.
// - An inline action is a side action inside a row of text, at the small control size: the fix in Setup's group
//   and Open Setup, Compare Routes, Setup's item fixes, Send Test Notification and Clear Selection. It is
//   bordered, prominent or borderless.
//
// Each role also resets the font, so a button's title is the system font of its control size whatever `.font` the
// surrounding text sets. Views give every button one of these roles, and scripts/check-controls.py fails on a
// control size, a button or menu style, or a font on a button anywhere else.
import SwiftUI

/// The shield, status window and Setup all display the same saved choice.
struct VerificationCodePicker: View {
    let email: Bool
    let canChange: Bool
    let select: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("Verification code").textRole(.itemTitle)
            Spacer(minLength: 0)
            Picker("Verification code", selection: Binding(get: { email }, set: select)) {
                Text("SMS").tag(false)
                Text("Email (manual)").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 222)
            .disabled(!canChange)
            .help(canChange ? "Choose where to receive the next sign-in or renewal code."
                            : "Finish or cancel this sign-in to change delivery.")
        }
    }
}

/// How an action stands out among its neighbours.
enum ActionStyle {
    /// The platform's standard push button, which is bordered wherever the app shows it and keeps the emphasis of
    /// a default-action button, such as Account's Save.
    case bordered
    /// The one button a place most expects, filled with the accent color.
    case prominent
    /// A link-like title without a border, for a way to more, such as Recent Problems or Activity….
    case borderless
}

/// How an inline action stands out in its row.
enum InlineActionStyle {
    /// The platform's standard push button.
    case bordered
    /// The row's one fix, filled with the accent color.
    case prominent
    /// A link-like title without a border in a row of text, such as Clear Selection.
    case borderless
}

extension View {
    /// A main action of a place, at the regular size. A `Menu` shown as a button takes the borderless style.
    func action(_ style: ActionStyle = .bordered) -> some View {
        styled(style == .prominent ? .prominent : style == .borderless ? .borderless : .bordered)
            .controlSize(.regular).font(nil)
    }

    /// A side action in a row of text, at the small size.
    func inlineAction(_ style: InlineActionStyle = .bordered) -> some View {
        styled(style).controlSize(.small).font(nil)
    }

    /// A control that is no button, such as a switch or a progress indicator, in a row of inline actions: the
    /// inline action's size, so it matches the row's buttons.
    func inlineControl() -> some View {
        controlSize(.small)
    }

    /// A disclosure heading: a whole heading row that opens a section. It is no action, so it draws as its own
    /// label, with the heading's font, and only its expanded state tells that it is a button.
    func disclosureHeading() -> some View {
        buttonStyle(.plain)
    }

    @ViewBuilder private func styled(_ style: InlineActionStyle) -> some View {
        switch style {
        case .bordered: buttonStyle(.automatic)
        case .prominent: buttonStyle(.borderedProminent)
        case .borderless: buttonStyle(.borderless).menuStyle(.borderlessButton)
        }
    }
}
