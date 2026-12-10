import Foundation

/// One step of a dynamic (VIA) macro, as the editor shows it.
enum MacroStep: Hashable, Sendable {
    /// Types 7-bit ASCII text. The firmware types it with the U.S. keyboard layout.
    case text(String)
    /// Taps a key, holding the modifiers while it is pressed (⌘C, or a plain key or click).
    case tap(ModifierMask, UInt8)
    /// Presses a key and keeps it down.
    case press(UInt8)
    /// Releases a pressed key.
    case release(UInt8)
    /// Waits, in milliseconds.
    case delay(Int)
    /// A character code the firmware can't type: a control character or a byte above 0x7F.
    /// A control character sends nothing. For a byte above 0x7F, QMK's `send_char` reads past
    /// the end of its tables, so it may send a key or modifier nobody chose. Only macros saved by other apps contain these (VIA stores the UTF-8 bytes of an accented
    /// letter, for example). They are kept as they are, so saving doesn't change those macros.
    case rawCharacter(UInt8)
}

struct Macro: Hashable, Sendable {
    var steps: [MacroStep] = []
    var isEmpty: Bool { steps.isEmpty }
}

enum MacroCodecError: LocalizedError, Equatable {
    case unsupportedCharacter(Character)
    case unsupportedKey(UInt8)
    case delayOutOfRange(Int)
    /// 0x00 would end the macro and 0x01 would start a command.
    case unstorableCharacterCode(UInt8)

    var errorDescription: String? {
        switch self {
        case .unsupportedCharacter(let character):
            "“\(character)” can't be typed by a macro. Macros can only type plain ASCII characters (no accents, umlauts or emoji); use a key step instead."
        case .unsupportedKey(let usage):
            String(format: "Key 0x%02X can't be used in a macro.", usage)
        case .delayOutOfRange(let ms):
            "A wait of \(ms.formatted()) ms is out of range (0–\(MacroCodec.maximumDelay.formatted()) ms)."
        case .unstorableCharacterCode(let code):
            String(format: "Character code 0x%02X can't be stored in a macro.", code)
        }
    }
}

/// Encodes and decodes QMK's dynamic macro buffer (`quantum/dynamic_keymap.c`,
/// `quantum/send_string`): macros are stored back to back, each ended by a 0x00 byte. Inside a
/// macro, 0x01 starts a command (0x01 tap, 0x02 down, 0x03 up, each followed by an 8-bit
/// keycode; 0x04 delay followed by ASCII digits and a '|' terminator) and every other byte is a
/// character typed through the firmware's U.S. ASCII table.
enum MacroCodec {
    static let prefix: UInt8 = 0x01
    static let tapCode: UInt8 = 0x01
    static let downCode: UInt8 = 0x02
    static let upCode: UInt8 = 0x03
    static let delayCode: UInt8 = 0x04
    static let delayTerminator = UInt8(ascii: "|")
    /// The longest wait, in milliseconds, that decoding keeps exactly and encoding accepts. The
    /// firmware reads any number of digits (`send_string_with_delay_impl`), so the limit is only
    /// there to keep the number sensible; macros from other apps round-trip up to it.
    static let maximumDelay = 9_999_999

    /// Characters the firmware can type: printable ASCII plus Backspace, Tab, Enter (0x0A),
    /// Escape and Delete.
    static func isTypeable(_ byte: UInt8) -> Bool {
        (0x20...0x7E).contains(byte) || [0x08, 0x09, 0x0A, 0x1B, 0x7F].contains(byte)
    }

    /// 8-bit keycodes the firmware can press from a macro (`register_code` takes a uint8_t):
    /// keys, system and media keys, mouse keys and modifiers.
    static func isMacroKey(_ usage: UInt8) -> Bool {
        (0x04...0xC2).contains(usage) || (0xCD...0xDF).contains(usage) || (0xE0...0xE7).contains(usage)
    }

    static func isModifierKey(_ usage: UInt8) -> Bool { (0xE0...0xE7).contains(usage) }

    // MARK: Decoding

    /// Splits the buffer the way the firmware finds macro n (after the n-th 0x00): the bytes of
    /// each of the first `count` macros, without its terminator. Missing macros are empty.
    static func split(_ buffer: [UInt8], count: Int) -> [ArraySlice<UInt8>] {
        var macros: [ArraySlice<UInt8>] = []
        var start = 0
        for _ in 0..<max(0, count) {
            guard start < buffer.count else {
                macros.append([])
                continue
            }
            let end = buffer[start...].firstIndex(of: 0) ?? buffer.count
            macros.append(buffer[start..<end])
            start = end + 1
        }
        return macros
    }

    /// Decodes the first `count` macros, found as `split(_:count:)` finds them. Missing macros
    /// are empty.
    static func decode(_ buffer: [UInt8], count: Int) -> [Macro] {
        split(buffer, count: count).map { Macro(steps: decodeSteps(Array($0))) }
    }

    /// Decodes one macro's bytes (without its terminator).
    static func decodeSteps(_ bytes: [UInt8]) -> [MacroStep] {
        var raw: [MacroStep] = []
        var text = ""
        func flushText() {
            if !text.isEmpty { raw.append(.text(text)); text = "" }
        }
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte == prefix else {
                if isTypeable(byte) {
                    text.append(Character(UnicodeScalar(byte)))
                } else {
                    flushText()
                    raw.append(.rawCharacter(byte))
                }
                index += 1
                continue
            }
            guard index + 1 < bytes.count else { break }
            let code = bytes[index + 1]
            switch code {
            case tapCode, downCode, upCode:
                guard index + 2 < bytes.count else {
                    index = bytes.count
                    continue
                }
                flushText()
                let key = bytes[index + 2]
                switch code {
                case tapCode: raw.append(.tap([], key))
                case downCode: raw.append(.press(key))
                default: raw.append(.release(key))
                }
                index += 3
            case delayCode:
                flushText()
                var cursor = index + 2
                var ms = 0
                while cursor < bytes.count, (0x30...0x39).contains(bytes[cursor]) {
                    ms = min(ms * 10 + Int(bytes[cursor] - 0x30), maximumDelay)
                    cursor += 1
                }
                raw.append(.delay(ms))
                // The terminator ('|' or any other non-digit) is consumed.
                index = cursor + 1
            default:
                // Unknown sub-codes are consumed and ignored by the firmware.
                index += 2
            }
        }
        flushText()
        return foldShortcuts(raw)
    }

    /// Turns "press modifiers, tap a key, release the same modifiers" into one `.tap` step.
    private static func foldShortcuts(_ steps: [MacroStep]) -> [MacroStep] {
        var result: [MacroStep] = []
        var index = 0
        while index < steps.count {
            if let (step, length) = shortcut(startingAt: index, in: steps) {
                result.append(step)
                index += length
            } else {
                result.append(steps[index])
                index += 1
            }
        }
        return result
    }

    private static func shortcut(startingAt start: Int, in steps: [MacroStep]) -> (MacroStep, Int)? {
        var pressed: [UInt8] = []
        var index = start
        while index < steps.count, case .press(let key) = steps[index], isModifierKey(key), !pressed.contains(key) {
            pressed.append(key)
            index += 1
        }
        guard !pressed.isEmpty, index < steps.count, case .tap(let mods, let key) = steps[index],
              mods.isEmpty, !isModifierKey(key) else { return nil }
        index += 1
        var released: Set<UInt8> = []
        while index < steps.count, released.count < pressed.count, case .release(let key) = steps[index],
              pressed.contains(key), !released.contains(key) {
            released.insert(key)
            index += 1
        }
        guard released.count == pressed.count, let mask = modifierMask(for: pressed) else { return nil }
        return (.tap(mask, key), index - start)
    }

    /// The QMK mask for a set of modifier keys, if they are all on the same side.
    static func modifierMask(for keys: [UInt8]) -> ModifierMask? {
        let right = keys.allSatisfy { $0 >= 0xE4 }
        let left = keys.allSatisfy { $0 <= 0xE3 }
        guard left || right else { return nil }
        var mask: ModifierMask = right ? [.rightSide] : []
        for key in keys {
            switch (key - 0xE0) % 4 {
            case 0: mask.insert(.control)
            case 1: mask.insert(.shift)
            case 2: mask.insert(.option)
            default: mask.insert(.command)
            }
        }
        return mask
    }

    /// The modifier keys (HID usages) for a mask, in the order they are pressed.
    static func modifierKeys(for mask: ModifierMask) -> [UInt8] {
        let base: UInt8 = mask.contains(.rightSide) ? 0xE4 : 0xE0
        var keys: [UInt8] = []
        if mask.contains(.control) { keys.append(base) }
        if mask.contains(.shift) { keys.append(base + 1) }
        if mask.contains(.option) { keys.append(base + 2) }
        if mask.contains(.command) { keys.append(base + 3) }
        return keys
    }

    // MARK: Encoding

    /// Encodes one macro, without its terminator. Never produces a 0x00 byte.
    static func encode(_ macro: Macro) throws -> [UInt8] {
        var bytes: [UInt8] = []
        for step in macro.steps {
            switch step {
            case .text(let text):
                for character in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") {
                    guard let ascii = character.asciiValue, isTypeable(ascii) else {
                        throw MacroCodecError.unsupportedCharacter(character)
                    }
                    bytes.append(ascii)
                }
            case .tap(let mods, let key):
                try check(key)
                let modifiers = modifierKeys(for: mods)
                for modifier in modifiers { bytes += [prefix, downCode, modifier] }
                bytes += [prefix, tapCode, key]
                for modifier in modifiers.reversed() { bytes += [prefix, upCode, modifier] }
            case .press(let key):
                try check(key)
                bytes += [prefix, downCode, key]
            case .release(let key):
                try check(key)
                bytes += [prefix, upCode, key]
            case .delay(let ms):
                guard (0...maximumDelay).contains(ms) else { throw MacroCodecError.delayOutOfRange(ms) }
                bytes += [prefix, delayCode] + Array(String(ms).utf8) + [delayTerminator]
            case .rawCharacter(let code):
                guard code != 0, code != prefix else { throw MacroCodecError.unstorableCharacterCode(code) }
                bytes.append(code)
            }
        }
        return bytes
    }

    /// Encodes all macros back to back, each with its 0x00 terminator. Trailing empty macros
    /// need no bytes: missing terminators read as empty macros.
    static func encode(_ macros: [Macro]) throws -> [UInt8] {
        guard let lastUsed = macros.lastIndex(where: { !$0.isEmpty }) else { return [] }
        var bytes: [UInt8] = []
        for macro in macros[...lastUsed] {
            bytes += try encode(macro)
            bytes.append(0)
        }
        return bytes
    }

    /// The bytes macros take in the buffer, as `encode(_:)` stores them: every macro up to the
    /// last one that isn't empty, each with the 0x00 that ends it. Empty macros after that one
    /// take nothing, because unused bytes are 0x00 already. The Macros page and Settings & Info
    /// both count macro space with this.
    ///
    /// - Parameter sizes: Each macro's size in bytes, without its terminator, in macro order.
    static func storedSize(ofMacrosSized sizes: [Int]) -> Int {
        guard let last = sizes.lastIndex(where: { $0 > 0 }) else { return 0 }
        return sizes[...last].reduce(0, +) + last + 1
    }

    /// The bytes that `bytes`, stored from the start of the buffer, take there, counted as
    /// `storedSize(ofMacrosSized:)` counts macros: up to the last byte that isn't 0x00, and the
    /// 0x00 after it that ends the last macro. Zeros after that take nothing.
    static func storedSize(of bytes: [UInt8]) -> Int {
        guard let last = bytes.lastIndex(where: { $0 != 0 }) else { return 0 }
        return last + 2
    }

    private static func check(_ key: UInt8) throws {
        guard isMacroKey(key) else { throw MacroCodecError.unsupportedKey(key) }
    }

    // MARK: Presentation

    /// A one-line summary, e.g. “Hello” ⌘C wait 100 ms.
    static func summary(_ macro: Macro, limit: Int = 48) -> String? {
        guard !macro.isEmpty else { return nil }
        var parts: [String] = []
        for step in macro.steps {
            switch step {
            case .text(let text):
                let visible = text.replacingOccurrences(of: "\n", with: "↩").replacingOccurrences(of: "\t", with: "⇥")
                parts.append("“\(visible)”")
            case .tap(let mods, let key):
                parts.append(mods.isEmpty ? KeyDescriber.keyCap(key) : KeyDescriber.combination(mods, key))
            case .press(let key):
                parts.append("hold \(KeyDescriber.keyCap(key))")
            case .release(let key):
                parts.append("release \(KeyDescriber.keyCap(key))")
            case .delay(let ms):
                parts.append("wait \(formatDelay(ms))")
            case .rawCharacter(let code):
                parts.append(String(format: "character 0x%02X", code))
            }
        }
        let joined = parts.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }

    static func formatDelay(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        let seconds = Double(ms) / 1000
        return seconds.formatted(.number.precision(.fractionLength(0...2))) + " s"
    }
}
