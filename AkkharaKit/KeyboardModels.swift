//
//  KeyboardModels.swift
//  AkkharaKit
//
//  Core data model for the keyboard, ported from the Android Khmerlang keyboard
//  (com.rathanak.khmerroman). Describes keys, layouts, pages and languages.
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif

/// The action a key performs when tapped.
enum KeyAction: Equatable {
    /// Insert the associated string into the document.
    case character(String)
    /// Delete backwards (repeatable).
    case backspace
    /// Switch to the SHIFT page (one-shot: reverts to normal after next character).
    case shift
    /// Return from SHIFT to the normal alphabetic page.
    case unshift
    /// Go to the symbol page for the current language.
    case symbols
    /// Go to the second symbol page (symbol shift).
    case symbolsShift
    /// Return from the second symbol page to the first symbol page.
    case symbolsUnshift
    /// Go to the numeric keypad page.
    case numberShift
    /// Return to the normal alphabetic page (the "ABC" / "កខគ" key).
    case alphabet
    /// Toggle between Khmer and English layouts (the swap key).
    case modeChange
    /// Open the emoji panel.
    case emoji
    /// The globe: the next system keyboard, or the list when held. Only shown
    /// when the system asks for one (`needsInputModeSwitchKey`: iPad, and
    /// iPhones with a home button).
    case nextKeyboard
    /// Hide the keyboard (the iPad's bottom-right key).
    case dismissKeyboard
    /// Split or join the tablet keyboard (Android's bottom-right key).
    case toggleSplit
    /// Insert a space.
    case space
    /// Insert a newline / perform the return action.
    case enter
}

/// A single key on the keyboard.
struct Key {
    /// Primary label shown on the key.
    let label: String
    /// Optional secondary label (shown small, inserted on long-press).
    var subLabel: String? = nil
    /// Further characters reachable by holding the key, shown in a popup after
    /// the sub-label. This is how the NiDA characters that no longer have a key
    /// of their own stay typeable without shrinking the keys: the phone layout
    /// drops NiDA's `[ ] ; ' /` keys, and narrow
    /// keys cost more in mistypes and swipe accuracy than they buy.
    var alternates: [String] = []
    /// The action performed on tap.
    let action: KeyAction
    /// Width as a percentage of the row (rows should sum to ~100).
    var width: CGFloat = 10
    /// Optional SF Symbol name (or `grinningFaceIcon`) used instead of a text label.
    var icon: String? = nil
    /// Whether this is a function key (rendered with the darker background).
    var isSpecial: Bool = false
    /// Whether holding the key repeats the tap (used for backspace).
    var isRepeatable: Bool = false
    /// Scale factor applied to the label font (for keys with long text like "១២៣").
    var fontScale: CGFloat = 1.0
    /// Empty space after the key, as a percentage of the row — the wider gap
    /// the iOS keyboard leaves between shift/delete and the letters.
    var gapAfter: CGFloat = 0
    /// Empty space before the key, as a percentage of the row (Dvorak's
    /// top row, which starts indented and ends in delete).
    var gapBefore: CGFloat = 0
}

extension Key {
    /// The emoji key's open-mouthed grin, drawn by KeyButton: SF Symbols has
    /// only the closed-mouth face.smiling, not the system keyboard's glyph.
    static let grinningFaceIcon = "akkhara.grinning.face"

    /// Whether holding the key offers Khmer characters found on no key of
    /// their own, which KeyButton marks with a dot. Latin accents and the
    /// digit row's Latin digits stay unmarked, as on the system keyboard.
    var holdsMoreCharacters: Bool {
        alternates.contains { $0.unicodeScalars.contains { (0x1780...0x17FF).contains($0.value) } }
    }

    /// The subscript form (្ + consonant) of a Khmer consonant, or nil for
    /// anything else.
    static func subscriptForm(of text: String) -> String? {
        guard text.unicodeScalars.count == 1, let value = text.unicodeScalars.first?.value,
              (0x1780...0x17A2).contains(value) else { return nil }
        return "\u{17D2}" + text
    }

    /// What a flick on this key types. Upward on a consonant, with
    /// subscript flicks on, it is the consonant's subscript: one gesture
    /// instead of ្ then the consonant. Down types the sub-label, as pulling
    /// down types a key's SHIFT character on the iPadOS keyboard.
    func flickText(downward: Bool, subscripts: Bool) -> String? {
        if !downward, subscripts, case .character(let text) = action,
           let coeng = Self.subscriptForm(of: text) {
            return coeng
        }
        return subLabel
    }

    /// Whether a drag from the touch-down point counts as a vertical flick —
    /// the gesture that inserts a key's sub-label (its SHIFT-page character)
    /// without waiting out the long-press delay or switching pages. Must be
    /// dominantly vertical, and far enough not to be finger wobble during fast
    /// typing. Down types the sub-label, up a consonant's subscript.
    static func isFlick(dx: CGFloat, dy: CGFloat, keyHeight: CGFloat) -> Bool {
        abs(dy) > flickDistance(keyHeight: keyHeight) && abs(dy) > abs(dx)
    }

    /// The vertical travel at which a drag becomes a flick.
    static func flickDistance(keyHeight: CGFloat) -> CGFloat {
        max(keyHeight * 0.35, 14)
    }

    /// How far, in key widths (the key's shorter side), a drag must travel
    /// before it can become a swipe. One key width still misread fast taps
    /// that slid on lift-off as swipes, so it was raised to 1.4, then to 2.
    static let swipeTravelFactor: CGFloat = 2

    /// Whether a drag has become a swipe rather than a tap or a flick.
    ///
    /// Two gestures start identically — the vertical flick that inserts a
    /// key's sub-label, and the first moments of swiping a word — so the order
    /// here is the whole arbitration: a dominantly vertical drag stays a flick
    /// until it turns back by half a row or crosses three rows. Other directions
    /// that leave the key's bounds become a swipe. A fast flick easily overshoots one key height
    /// (and often reports its first move already past it), so one row was too
    /// little. A key with no sub-label has no flick to protect, so any exit
    /// swipes.
    ///
    /// Upward with a letter above (`letterAbove`), a flick must stay short: a
    /// drag of a key height reaches that letter and swipes (ដ up to េ). The
    /// top letter row has nowhere to swipe to, so its long flicks (្រ) stay.
    ///
    /// Leaving the bounds alone is not enough: a tap near a key's edge that
    /// rolls a few points over the gap is still a tap on the system keyboard,
    /// and promoting it retracted the letter mid-typing. So the finger must
    /// also have travelled `swipeTravelFactor` key widths.
    static func shouldPromoteToSwipe(point: CGPoint, start: CGPoint,
                                     bounds: CGRect, hasSubLabel: Bool,
                                     verticalPeak: CGFloat = 0, letterAbove: Bool = false) -> Bool {
        let dx = point.x - start.x, dy = point.y - start.y
        if letterAbove, -dy >= bounds.height { return true }
        guard !bounds.contains(point),
              max(hypot(dx, dy), abs(verticalPeak)) >= min(bounds.width, bounds.height) * swipeTravelFactor
        else { return false }
        guard hasSubLabel else { return true }
        // A word such as មិន goes up to ិ and back down to ន. Its net
        // displacement still looks like a flick, but the turn distinguishes it.
        let turned = abs(verticalPeak) >= min(bounds.width, bounds.height) * swipeTravelFactor
            && (verticalPeak > 0 ? verticalPeak - dy : dy - verticalPeak) >= bounds.height * 0.5
        return turned || abs(dx) >= abs(dy) || abs(dy) > bounds.height * 3
    }
}

typealias KeyRow = [Key]
typealias KeyboardGrid = [KeyRow]

/// Which page of a given language is currently displayed.
enum KeyboardPage {
    case normal
    case shift
    case symbol
    case symbolShift
    case number
}

/// The active input language.
enum KeyboardLanguage: String {
    case khmer
    case english

    var spaceLabel: String {
        switch self {
        case .khmer: return "ខ្មែរ"
        // The iOS 26 space bar is blank.
        case .english: return ""
        }
    }
}

#if canImport(UIKit)
/// Light/dark theme derived from the host's keyboard appearance, matched to the
/// iOS 26 system keyboard.
///
/// The light values are measured off the iOS 26 iPhone keyboard rather than
/// guessed: plate #DFDFE5, every key #FFFFFF. The headline change from earlier
/// releases is that **function keys are no longer darker** — shift, backspace,
/// 123 and emoji are the same white as the letters, and the only grey key is a
/// *disabled* return. `isSpecial` therefore no longer picks a darker fill; it
/// still distinguishes behaviour (no preview bubble, and a dimming press state
/// instead of one).
///
/// Dark is measured the same way: plate #1B1B1D, every key #404041 — again
/// uniform across letters and function keys, with only a disabled return
/// (#767677) standing apart.
///
/// Key fills are semi-transparent so the plate tints them very slightly, the
/// way iOS 26 keys sit *in* the keyboard surface. This is NOT a real blurred
/// backdrop: a keyboard extension renders in its own process and cannot sample
/// the host app's pixels, so a UIVisualEffectView here would blur nothing.
/// A ready-made pair of key and background colours (0xRRGGBB); nil keeps the system's.
struct ThemePreset {
    let name: String
    let keys: Int?
    let plate: Int?
    /// A second background colour, which turns the plate into a top-to-bottom gradient.
    var plate2: Int? = nil
    /// How the keys are drawn: see `KeyStyle`.
    var style = KeyStyle.solid

    static let all = [
        ThemePreset(name: "Classic", keys: nil, plate: nil),
        ThemePreset(name: "Midnight", keys: 0x3A3F5C, plate: 0x14161F),
        ThemePreset(name: "Ocean", keys: 0x2F80ED, plate: 0xD6E8FF),
        ThemePreset(name: "Forest", keys: 0x27AE60, plate: 0x16301F),
        ThemePreset(name: "Sunset", keys: 0xF2994A, plate: 0x3A1C2B),
        ThemePreset(name: "Rose", keys: 0xFFFFFF, plate: 0xF7C6D0),
        ThemePreset(name: "Lavender", keys: 0xBB6BD9, plate: 0x2A1B3D),
        ThemePreset(name: "Sand", keys: 0xFFF6E0, plate: 0xE8D9B5),
        ThemePreset(name: "Slate", keys: 0x4B5563, plate: 0x1F2937),
        ThemePreset(name: "Dusk", keys: 0xFFFFFF, plate: 0xF2994A, plate2: 0xEB5757, style: .translucent),
        ThemePreset(name: "Lagoon", keys: 0xFFFFFF, plate: 0x2F5BEA, plate2: 0x6FD3F2, style: .translucent),
        ThemePreset(name: "Noir", keys: 0xFFFFFF, plate: 0x000000, style: .outline)
    ]
}

/// How the keys are drawn over the background (stored as its raw value).
enum KeyStyle: Int {
    case solid, translucent, outline
}

struct KeyboardTheme {
    let isDark: Bool
    let background: UIColor
    let keyBackground: UIColor
    /// Equal to `keyBackground` on iOS 26 — see the note above.
    let specialKeyBackground: UIColor
    /// Function keys dim while held (they have no preview bubble to stand in
    /// for the press), as do space and return.
    let specialKeyHighlight: UIColor
    let keyHighlight: UIColor
    let keyText: UIColor
    let subLabelText: UIColor
    let popupBackground: UIColor

    /// Fill for the keyboard's own surface. iOS 27 draws a glass container
    /// behind the input view, so an opaque plate would hide it; overlays that
    /// must cover keys (suggestion panel, more button) keep `background`.
    /// Not quite clear: the system hands a touch on a fully transparent
    /// spot to what lies beneath, so taps between the keys were lost. The
    /// tint leans the way the glass already does (black on dark), so it
    /// doesn't show against the system's untinted strip above the keyboard.
    var plate: UIColor {
        if let plateOverride { return plateOverride }
        if #available(iOS 27.0, *) { return UIColor(white: isDark ? 0 : 1, alpha: 0.02) }
        return background
    }

    static let light = KeyboardTheme(
        isDark: false,
        background: UIColor(red: 0.875, green: 0.875, blue: 0.898, alpha: 1.0),   // #DFDFE5
        keyBackground: UIColor(white: 1.00, alpha: 0.96),
        specialKeyBackground: UIColor(white: 1.00, alpha: 0.96),
        specialKeyHighlight: UIColor(white: 0.72, alpha: 0.55),
        keyHighlight: UIColor(white: 0.72, alpha: 0.55),
        keyText: .black,
        subLabelText: UIColor(white: 0.32, alpha: 0.60),
        popupBackground: UIColor(white: 1.00, alpha: 0.98)
    )

    /// Text and icons that sit on the plate (the suggestion bar, the panels). They
    /// follow the plate's colour, not the keys', once either has been customised.
    var plateTextOverride: UIColor?
    var plateSubTextOverride: UIColor?
    var plateOverride: UIColor?
    /// An outline drawn around each key, for the outline key style.
    var keyBorder: UIColor?
    var textOnPlate: UIColor { plateTextOverride ?? keyText }
    var subTextOnPlate: UIColor { plateSubTextOverride ?? subLabelText }

    private static func parts(_ rgb: Int) -> (color: UIColor, textIsDark: Bool) {
        let red = CGFloat((rgb >> 16) & 0xFF) / 255, green = CGFloat((rgb >> 8) & 0xFF) / 255, blue = CGFloat(rgb & 0xFF) / 255
        // WCAG relative luminance, so a mid colour picks the text that contrasts more.
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return (UIColor(red: red, green: green, blue: blue, alpha: 1), luminance > 0.179)
    }

    /// This theme with its keys painted `keys` and its plate `plate` (0xRRGGBB, either
    /// optional): the keys, the popups and the pressed state take the key colour, the
    /// plate behind them the other, and each one's text turns black or white,
    /// whichever reads better on it.
    func styled(keys: Int?, plate: Int?) -> KeyboardTheme {
        var theme = self
        if let keys {
            let (key, darkText) = Self.parts(keys)
            let text: UIColor = darkText ? .black : .white
            let highlight = UIColor(white: darkText ? 0 : 1, alpha: 0.18)
            theme = KeyboardTheme(isDark: isDark, background: background, keyBackground: key,
                                  specialKeyBackground: key, specialKeyHighlight: highlight, keyHighlight: highlight,
                                  keyText: text, subLabelText: text.withAlphaComponent(0.6), popupBackground: key)
        }
        if let plate {
            let (color, darkText) = Self.parts(plate)
            let text: UIColor = darkText ? .black : .white
            theme = KeyboardTheme(isDark: isDark, background: color, keyBackground: theme.keyBackground,
                                  specialKeyBackground: theme.specialKeyBackground,
                                  specialKeyHighlight: theme.specialKeyHighlight, keyHighlight: theme.keyHighlight,
                                  keyText: theme.keyText, subLabelText: theme.subLabelText,
                                  popupBackground: theme.popupBackground,
                                  plateTextOverride: text, plateSubTextOverride: text.withAlphaComponent(0.6),
                                  plateOverride: color)
        } else if keys != nil {
            // Keys recoloured, plate as the system has it: its text stays the system's.
            theme.plateTextOverride = keyText
            theme.plateSubTextOverride = subLabelText
        }
        return theme
    }

    /// The mid-point of two 0xRRGGBB colours, which text over a gradient follows.
    static func mix(_ a: Int, _ b: Int) -> Int {
        func channel(_ shift: Int) -> Int { (((a >> shift) & 0xFF) + ((b >> shift) & 0xFF)) / 2 << shift }
        return channel(16) | channel(8) | channel(0)
    }

    /// This theme with the user's look: keys and plate colours, a second plate colour (a
    /// gradient) and/or a photo's average colour `photo`, drawn by views behind the keys,
    /// and the key `style`. Behind a gradient or photo the plate is left clear (a 2% tint,
    /// so touches still land), its text follows what is behind it, and translucent keys let
    /// it through. Outline keys have no fill, only a border, and their text sits on the plate.
    func custom(keys: Int?, plate: Int?, plate2: Int?, photo: Int?, style: KeyStyle) -> KeyboardTheme {
        let behind = photo != nil || plate2 != nil
        let average = photo ?? plate2.map { Self.mix(plate ?? 0xDFDFE5, $0) }
        var theme = styled(keys: keys, plate: average ?? plate)
        if behind { theme.plateOverride = UIColor(white: isDark ? 0 : 1, alpha: 0.02) }
        switch style {
        case .solid: break
        case .translucent:
            theme = KeyboardTheme(isDark: isDark, background: theme.background,
                                  keyBackground: theme.keyBackground.withAlphaComponent(0.5),
                                  specialKeyBackground: theme.specialKeyBackground.withAlphaComponent(0.5),
                                  specialKeyHighlight: theme.specialKeyHighlight, keyHighlight: theme.keyHighlight,
                                  keyText: theme.keyText, subLabelText: theme.subLabelText,
                                  popupBackground: theme.popupBackground,
                                  plateTextOverride: theme.plateTextOverride, plateSubTextOverride: theme.plateSubTextOverride,
                                  plateOverride: theme.plateOverride)
        case .outline:
            let keyColor = theme.keyBackground
            let clear = UIColor(white: isDark ? 0 : 1, alpha: 0.02)
            theme = KeyboardTheme(isDark: isDark, background: theme.background,
                                  keyBackground: clear, specialKeyBackground: clear,
                                  specialKeyHighlight: theme.specialKeyHighlight, keyHighlight: theme.keyHighlight,
                                  keyText: theme.textOnPlate, subLabelText: theme.subTextOnPlate,
                                  popupBackground: theme.popupBackground,
                                  plateTextOverride: theme.plateTextOverride, plateSubTextOverride: theme.plateSubTextOverride,
                                  plateOverride: theme.plateOverride)
            theme.keyBorder = (keys == nil ? theme.textOnPlate : keyColor).withAlphaComponent(0.55)
        }
        return theme
    }

    static let dark = KeyboardTheme(
        isDark: true,
        background: UIColor(red: 0.106, green: 0.106, blue: 0.114, alpha: 1.0),   // #1B1B1D
        // 0.163 over the plate lands on the measured #404041.
        keyBackground: UIColor(white: 1.00, alpha: 0.163),
        specialKeyBackground: UIColor(white: 1.00, alpha: 0.163),
        specialKeyHighlight: UIColor(white: 1.00, alpha: 0.30),
        keyHighlight: UIColor(white: 1.00, alpha: 0.30),
        keyText: .white,
        subLabelText: UIColor(white: 1.00, alpha: 0.60),
        popupBackground: UIColor(white: 0.42, alpha: 0.98)
    )
}
#endif

#if canImport(UIKit)
extension UIColor {
    /// A colour from 0xRRGGBB.
    convenience init(rgb: Int) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// A top-to-bottom fade between two colours, drawn behind the keys.
final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    init(top: UIColor, bottom: UIColor) {
        super.init(frame: .zero)
        (layer as? CAGradientLayer)?.colors = [top.cgColor, bottom.cgColor]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
#endif
