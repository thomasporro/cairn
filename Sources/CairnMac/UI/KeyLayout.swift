import Carbon
import SwiftUI

/// Shortcuts bound to the key the current keyboard layout types, so menus show what to press.
/// Italian: ⌘= becomes ⌘+ (= is ⇧0), ⌘[ becomes ⌥⌘È, ⌃` becomes ⌃⌥\.
/// shortcut: read on each menu build; a layout switched while Cairn runs shows on the next rebuild.
enum KeyLayout {
    static func shortcut(_ character: Character, _ modifiers: SwiftUI.EventModifiers) -> KeyboardShortcut {
        let (key, extra) = resolve(character)
        return KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers.union(extra), localization: .custom)
    }

    /// The same shortcut as text, for help tags: "⌥⌘È".
    static func label(_ character: Character, _ modifiers: SwiftUI.EventModifiers) -> String {
        let (key, extra) = resolve(character)
        let all = modifiers.union(extra)
        let symbols: [(SwiftUI.EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { all.contains($0.0) }.map(\.1).joined() + String(key).uppercased()
    }

    static func resolve(_ character: Character) -> (Character, SwiftUI.EventModifiers) {
        let keys = typedKeys()
        if keys.plain.isEmpty || keys.plain.contains(character) { return (character, []) }
        if character == "=", keys.plain.contains("+") { return ("+", []) }  // Zoom In convention
        if let key = keys.withOption[character] { return (key, .option) }
        return (character, [])
    }

    /// Characters the main keys type alone, and those typed with ⌥ mapped to the key's own character.
    private static func typedKeys() -> (plain: Set<Character>, withOption: [Character: Character]) {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return ([], [:]) }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return ([], [:]) }
            func typed(_ code: UInt16, _ modifiers: Int) -> Character? {
                var dead: UInt32 = 0, length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), UInt32(modifiers >> 8) & 0xFF,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
                let text = String(utf16CodeUnits: chars, count: length)
                return text.count == 1 ? text.first : nil
            }
            var plain: Set<Character> = []
            var withOption: [Character: Character] = [:]
            for code in UInt16(0)...50 {  // main keys only; the keypad's + and = would hide the gap
                guard let own = typed(code, 0) else { continue }
                plain.insert(own)
                if let option = typed(code, optionKey), withOption[option] == nil { withOption[option] = own }
            }
            return (plain, withOption)
        }
    }
}
