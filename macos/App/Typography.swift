// The one owner of Auto KVPN's text fonts. Each role names what a text means where the app shows it, and
// is built from a system text style with its weight and digit style fixed, so every place with one meaning looks
// the same and the text follows the system's text settings. Views give text a role with `.textRole(_:)`, on the
// text itself or on a container whose texts share it, and scripts/check-text.py fails on a font, weight or digit
// style set anywhere else.
//
// Text with no role is body text, the system default, such as a setting's label in General or Account. It needs
// no role, because the system's default is already one owner.
//
// Buttons are not given a role: their titles take the system font of their control size from Controls.swift
//, which resets any font set around them.
//
// The sizes, on macOS: title3 15 pt, headline 13 pt bold, callout 12 pt, subheadline 11 pt, caption 10 pt and
// caption2 10 pt medium.
import AppKit
import SwiftUI

/// Every text role of the app. See the file's purpose above.
enum TextRole {
    /// The connection's state beside its shield, such as Connected.
    case stateTitle
    /// A figure that stands alone above its label, such as a count of recoveries or a route comparison's result.
    case figure
    /// The heading of a section or a page, such as History, Performance or Setup's readiness summary.
    case sectionHeading
    /// A heading inside a section, such as Route comparison or Today.
    case subheading
    /// Running text: a state's sentence, an explanation under a setting, and the rows of a list, such as Setup's
    /// items, which read at this size beside the window's body text.
    case sentence
    /// A time that asks for attention while it counts, such as a code deadline or the next automatic retry. Its
    /// digits are fixed-width, so the line does not shift each second.
    case emphasis
    /// A measured value beside its label, such as a delay or the VPN address. Fixed-width digits keep updating
    /// values in place.
    case value
    /// The title of an item in a list, such as a Setup item, an Activity entry or a recent problem.
    case itemTitle
    /// A secondary line: a detail under an item, a footnote or a status line.
    case note
    /// A note whose times change while it is shown or line up in a column, such as the last update's time, the
    /// history's selection line or Activity's timestamps. Fixed-width digits keep it from shifting.
    case liveNote
    /// The history chart's own small labels: the axis times, the legends and the event ticks' symbols.
    case chartLabel
    /// Text copied from the program as it is, such as the diagnostic messages, in a fixed-width design.
    case code
    /// The chevron that shows whether a disclosure heading is open.
    case disclosureSymbol

    var font: Font {
        switch self {
        case .stateTitle: return .title3.weight(.semibold)
        case .figure: return .title3.monospacedDigit()
        case .sectionHeading: return .headline
        case .subheading: return .subheadline.weight(.semibold)
        case .sentence: return .callout
        case .emphasis: return .callout.monospacedDigit().weight(.medium)
        case .value: return .callout.monospacedDigit()
        case .itemTitle: return .callout.weight(.medium)
        case .note: return .caption
        case .liveNote: return .caption.monospacedDigit()
        case .chartLabel: return .caption2.monospacedDigit()
        case .code: return .system(.caption, design: .monospaced)
        case .disclosureSymbol: return .caption.weight(.semibold)
        }
    }

    /// The same roles as AppKit fonts, for text drawn outside SwiftUI.
    enum Drawing {
        static let emailHeading = NSFont.preferredFont(forTextStyle: .headline)
        static let emailTime = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        static let emailDigits = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .medium)

        /// The About panel's credits, at the size of AppKit's small system font.
        static let credits = NSFont.preferredFont(forTextStyle: .subheadline)
    }
}

extension View {
    /// Gives this text, or every text in this container without a role of its own, the font of `role`.
    func textRole(_ role: TextRole) -> some View {
        font(role.font)
    }
}
