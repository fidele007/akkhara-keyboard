//
//  KeyboardFont.swift
//  Akkhara
//
//  The Khmer typeface used for key caps and suggestions. Latin text always
//  keeps the system font: the alternatives exist to change how Khmer looks,
//  and substituting a face for Latin only makes the keyboard look inconsistent
//  with the host app.
//
//  Fonts are registered at runtime from whichever bundle this file is compiled
//  into, rather than via UIAppFonts. That keeps registration working in the
//  keyboard extension and in the test bundle from one code path, and a missing
//  file fails loudly in tests instead of silently falling back on device.
//

import UIKit
import CoreText

public enum KeyboardFont: String, CaseIterable {
    case system
    case googleSans
    case battambang

    /// The face the user last chose. Set from SharedStore when the keyboard
    /// loads; kept here so this file has no dependency on app-group storage
    /// and stays testable on its own.
    public static var current: KeyboardFont = .system

    public var displayName: String {
        switch self {
        case .system:     return "System"
        case .googleSans: return "Google Sans"
        case .battambang: return "Battambang"
        }
    }

    /// PostScript name of the bundled face; nil for the system font.
    var postScriptName: String? {
        switch self {
        case .system:     return nil
        case .googleSans: return "GoogleSans-Regular"
        case .battambang: return "Battambang-Regular"
        }
    }

    /// Khmer sample shown beside each option in the font picker.
    public var sample: String { "ភាសាខ្មែរ" }

    // MARK: - Resolution

    /// The face to draw `text` in: the selected Khmer font when `text` contains
    /// Khmer, the system font otherwise.
    public func font(for text: String, size: CGFloat,
                     weight: UIFont.Weight = .regular) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: weight)
        guard self != .system, text.unicodeScalars.contains(where: \.isKhmer) else {
            return system
        }
        Self.registerBundledFonts
        guard let name = postScriptName, let font = UIFont(name: name, size: size) else {
            return system
        }
        return font
    }

    // MARK: - Registration

    private final class BundleToken {}

    /// Runs once, on first use of a non-system face.
    private static let registerBundledFonts: Void = {
        let bundle = Bundle(for: BundleToken.self)
        for font in KeyboardFont.allCases {
            guard let name = font.postScriptName,
                  let url = bundle.url(forResource: name, withExtension: "ttf",
                                       subdirectory: "Fonts")
                        ?? bundle.url(forResource: name, withExtension: "ttf")
            else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()
}

public extension Unicode.Scalar {
    /// Khmer (U+1780–17FF) or Khmer Symbols (U+19E0–19FF).
    var isKhmer: Bool {
        (0x1780...0x17FF).contains(value) || (0x19E0...0x19FF).contains(value)
    }
}
