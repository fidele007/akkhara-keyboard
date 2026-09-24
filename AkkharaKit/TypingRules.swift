//
//  TypingRules.swift
//  AkkharaKit
//
//  The iOS keyboard's context rules for the English layout: when shift
//  engages by itself, and when a double space becomes ". ". Pure functions of
//  the text before the cursor, so they are testable without a host.
//

import UIKit

enum TypingRules {

    /// Whether shift should be on for the next character, honouring the host
    /// field's capitalisation type like the system keyboard.
    static func autoCapitalizes(before: String, type: UITextAutocapitalizationType) -> Bool {
        switch type {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return before.last?.isWhitespace ?? true
        default: // .sentences
            guard let last = before.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            guard let end = before.trimmingCharacters(in: .whitespacesAndNewlines).last else { return true }
            return ".!?".contains(end)
        }
    }

    /// Whether a space typed now turns the previous one into ". ": the text
    /// ends in exactly one space right after a word.
    static func isPeriodShortcut(before: String) -> Bool {
        guard before.last == " " else { return false }
        let previous = before.dropLast().last
        return previous?.isLetter == true || previous?.isNumber == true
    }
}
