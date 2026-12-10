import Carbon.HIToolbox
import Foundation

/// A key tapped while Shift and/or Option are held, in the terms a macro's tap step uses: a HID
/// usage and QMK modifiers.
struct LayoutKeyStroke: Hashable, Sendable {
    let usage: UInt8
    let modifiers: ModifierMask

    init(_ usage: UInt8, _ modifiers: ModifierMask = []) {
        self.usage = usage
        self.modifiers = modifiers
    }

    /// The macro step that taps this key.
    var step: MacroStep { .tap(modifiers, usage) }

    /// The modifiers keyboard layouts use for typing, cheapest first.
    static let typingModifiers: [ModifierMask] = [[], [.shift], [.option], [.shift, .option]]

    /// Keypad keys type the same characters with every layout, but apps may treat them as keypad
    /// input, so the main keys are preferred.
    var isKeypad: Bool { (0x53...0x63).contains(usage) || usage == 0x67 || usage == 0x85 }

    /// The order for choosing between strokes that type the same character: main keys before the
    /// keypad, then fewer modifiers, then the lower usage, so results never depend on dictionary
    /// order.
    static func isPreferred(_ first: LayoutKeyStroke, over second: LayoutKeyStroke) -> Bool {
        (first.isKeypad ? 1 : 0, first.modifierCost, first.usage)
            < (second.isKeypad ? 1 : 0, second.modifierCost, second.usage)
    }

    private var modifierCost: Int {
        Self.typingModifiers.firstIndex(of: modifiers) ?? Self.typingModifiers.count
    }
}

/// What one keyboard layout types for each key stroke. It is read from macOS once (`current()`),
/// so text can be turned into key presses, and key presses back into text, without asking the
/// system again. Tests build maps by hand.
struct KeyboardLayoutMap: Sendable {
    /// The input source ID, e.g. `com.apple.keylayout.SwissGerman`.
    let identifier: String
    /// The layout's name as macOS shows it, e.g. “Swiss German”.
    let name: String
    /// What each key stroke types on its own. Dead keys, and keys that type no printable text
    /// (Return, arrows, function keys), are left out.
    let characters: [LayoutKeyStroke: String]
    /// Dead keys (such as ^ on Swiss German), with what each following key stroke types after
    /// them.
    let deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]]
    /// Whether text steps come out as written. The firmware types them with U.S.-layout key
    /// presses, so this holds only for layouts that type every printable ASCII character with the
    /// same key as U.S. English, and none of them with a dead key (which would change the next
    /// character, as ' then e types é on U.S. International).
    private(set) var typesUSTextCorrectly = false
    /// The cheapest key strokes for each character: one stroke, or a dead key and the stroke that
    /// completes it.
    private let strokesByCharacter: [Character: [LayoutKeyStroke]]

    init(identifier: String, name: String, characters: [LayoutKeyStroke: String],
         deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]] = [:]) {
        self.identifier = identifier
        self.name = name
        self.characters = characters
        self.deadKeys = deadKeys
        strokesByCharacter = Self.index(characters: characters, deadKeys: deadKeys)
        typesUSTextCorrectly = (0x20...0x7E).allSatisfy { (byte: UInt8) in
            let character = Character(UnicodeScalar(byte))
            guard let stroke = KeyboardLayoutText.firmwareStroke(for: character) else { return false }
            return characters[stroke] == String(character)
        }
    }

    /// The key strokes that type `character`, or nil if the layout can't type it.
    func strokes(for character: Character) -> [LayoutKeyStroke]? {
        if let usage = KeyboardLayoutText.controlKeys[character] { return [LayoutKeyStroke(usage)] }
        return strokesByCharacter[character]
    }

    /// Whether the stroke types text, or starts typing it (a dead key).
    func typesText(_ stroke: LayoutKeyStroke) -> Bool {
        characters[stroke] != nil || deadKeys[stroke] != nil
    }

    /// The text `strokes` type, or nil if one of them types no text (a shortcut, an arrow key) or
    /// they end on a dead key that nothing completes.
    func text(typedBy strokes: [LayoutKeyStroke]) -> String? {
        type(strokes, strict: true)
    }

    /// What `strokes` type, as closely as the layout data tells: strokes that type nothing are
    /// skipped, and a dead key that the next stroke doesn't complete types its accent on its own.
    func approximateText(typedBy strokes: [LayoutKeyStroke]) -> String {
        type(strokes, strict: false) ?? ""
    }

    /// What is printed on a key: the character it types without modifiers, capitalized (“Z”,
    /// “Ü”, “^”), or nil for keys that don't type a visible character.
    func keyCap(for usage: UInt8) -> String? {
        let stroke = LayoutKeyStroke(usage)
        guard let typed = characters[stroke] ?? (deadKeys[stroke] != nil ? accent(of: stroke) : nil),
              typed.contains(where: { !$0.isWhitespace }) else { return nil }
        let capital = typed.uppercased()
        return capital.count == typed.count ? capital : typed
    }

    private func type(_ strokes: [LayoutKeyStroke], strict: Bool) -> String? {
        var text = ""
        var pendingDeadKey: LayoutKeyStroke?
        for stroke in strokes {
            if let deadKey = pendingDeadKey {
                pendingDeadKey = nil
                if let completed = deadKeys[deadKey]?[stroke] {
                    text += completed
                    continue
                }
                if strict { return nil }
                text += accent(of: deadKey)
            }
            if deadKeys[stroke] != nil {
                pendingDeadKey = stroke
            } else if let typed = characters[stroke] ?? KeyboardLayoutText.controlText(for: stroke) {
                text += typed
            } else if strict {
                return nil
            }
        }
        if let deadKey = pendingDeadKey {
            if strict { return nil }
            text += accent(of: deadKey)
        }
        return text
    }

    /// What a dead key types when followed by a space: its accent on its own.
    private func accent(of deadKey: LayoutKeyStroke) -> String {
        deadKeys[deadKey]?[LayoutKeyStroke(KeyboardLayoutText.spaceUsage)] ?? ""
    }

    private static func index(characters: [LayoutKeyStroke: String],
                              deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]]) -> [Character: [LayoutKeyStroke]] {
        var index: [Character: [LayoutKeyStroke]] = [:]
        for stroke in characters.keys.sorted(by: LayoutKeyStroke.isPreferred) {
            if let character = single(characters[stroke]), index[character] == nil {
                index[character] = [stroke]
            }
        }
        for deadKey in deadKeys.keys.sorted(by: LayoutKeyStroke.isPreferred) {
            let completions = deadKeys[deadKey] ?? [:]
            for next in completions.keys.sorted(by: LayoutKeyStroke.isPreferred) {
                if let character = single(completions[next]), index[character] == nil {
                    index[character] = [deadKey, next]
                }
            }
        }
        return index
    }

    private static func single(_ text: String?) -> Character? {
        guard let text, text.count == 1 else { return nil }
        return text.first
    }
}

/// Typing text correctly with keyboard layouts other than U.S. English.
///
/// For a text step, the firmware presses the keys a U.S. keyboard needs for each ASCII character
/// (QMK's `send_string`). macOS reads those keys with the Mac's own layout, so with Swiss German
/// “z” comes out as “y” and most punctuation changes. Typing the text as key presses for the
/// Mac's layout avoids this, at three or more bytes per character instead of one, and only while
/// that layout is the active one.
enum KeyboardLayoutText {
    static let spaceUsage: UInt8 = 0x2C

    /// Text turned into key presses.
    struct Conversion: Equatable, Sendable {
        /// The strokes for every character the layout can type, in order.
        var strokes: [LayoutKeyStroke]
        /// Characters the layout can't type, each listed once, in the order they first appear.
        /// They have no strokes.
        var untypeable: [Character]

        var steps: [MacroStep] { strokes.map(\.step) }
    }

    /// The key strokes that type `text` with `layout`, and the characters it can't type.
    static func convert(_ text: String, for layout: KeyboardLayoutMap) -> Conversion {
        var conversion = Conversion(strokes: [], untypeable: [])
        for character in normalizingLineEndings(text) {
            if let strokes = layout.strokes(for: character) {
                conversion.strokes += strokes
            } else if !conversion.untypeable.contains(character) {
                conversion.untypeable.append(character)
            }
        }
        return conversion
    }

    /// Turns Windows and classic Mac line endings into "\n", as the macro codec does.
    static func normalizingLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// Control characters that the same key types with every layout (Return, Tab, Delete,
    /// Escape, Forward Delete), as in the firmware's own table.
    static let controlKeys: [Character: UInt8] = [
        "\n": 0x28, "\t": 0x2B, "\u{08}": 0x2A, "\u{1B}": 0x29, "\u{7F}": 0x4C,
    ]

    private static let controlCharacters: [UInt8: String] = Dictionary(
        uniqueKeysWithValues: controlKeys.map { ($0.value, String($0.key)) })

    /// The control character a stroke types (Return types "\n"), if it is one of `controlKeys`
    /// without modifiers.
    static func controlText(for stroke: LayoutKeyStroke) -> String? {
        stroke.modifiers.isEmpty ? controlCharacters[stroke.usage] : nil
    }

    // MARK: The firmware's U.S. text

    /// The key the firmware presses for a character of a text step, from QMK's U.S. tables
    /// (`ascii_to_keycode_lut` and `ascii_to_shift_lut` in `send_string.c`). Nil for characters
    /// it can't type.
    static func firmwareStroke(for character: Character) -> LayoutKeyStroke? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case 0x61...0x7A: return LayoutKeyStroke(0x04 + (ascii - 0x61))
        case 0x41...0x5A: return LayoutKeyStroke(0x04 + (ascii - 0x41), [.shift])
        case 0x31...0x39: return LayoutKeyStroke(0x1E + (ascii - 0x31))
        case 0x30: return LayoutKeyStroke(0x27)
        default: return controlKeys[character].map { LayoutKeyStroke($0) } ?? usSymbols[character]
        }
    }

    private static let usSymbols: [Character: LayoutKeyStroke] = [
        " ": .init(0x2C), "!": .init(0x1E, [.shift]), "\"": .init(0x34, [.shift]),
        "#": .init(0x20, [.shift]), "$": .init(0x21, [.shift]), "%": .init(0x22, [.shift]),
        "&": .init(0x24, [.shift]), "'": .init(0x34), "(": .init(0x26, [.shift]),
        ")": .init(0x27, [.shift]), "*": .init(0x25, [.shift]), "+": .init(0x2E, [.shift]),
        ",": .init(0x36), "-": .init(0x2D), ".": .init(0x37), "/": .init(0x38),
        ":": .init(0x33, [.shift]), ";": .init(0x33), "<": .init(0x36, [.shift]),
        "=": .init(0x2E), ">": .init(0x37, [.shift]), "?": .init(0x38, [.shift]),
        "@": .init(0x1F, [.shift]), "[": .init(0x2F), "\\": .init(0x31), "]": .init(0x30),
        "^": .init(0x23, [.shift]), "_": .init(0x2D, [.shift]), "`": .init(0x35),
        "{": .init(0x2F, [.shift]), "|": .init(0x31, [.shift]), "}": .init(0x30, [.shift]),
        "~": .init(0x35, [.shift]),
    ]

    /// The character a U.S. keyboard types with a key and no modifiers: “z” for the Z key.
    static func usCharacter(for usage: UInt8) -> Character? { usCharacters[usage] }

    private static let usCharacters: [UInt8: Character] = {
        var result: [UInt8: Character] = [:]
        for byte in UInt8(0x20)...0x7E {
            let character = Character(UnicodeScalar(byte))
            if let stroke = firmwareStroke(for: character), stroke.modifiers.isEmpty {
                result[stroke.usage] = character
            }
        }
        return result
    }()

    /// The U.S. key with the cap `cap`, written as `KeyboardLayoutMap.keyCap(for:)` writes caps: the
    /// key that types the character, in lowercase, without modifiers (“Z” is the Z key, “-” the
    /// Minus key). Nil for characters a U.S. keyboard types only with Shift (“+”) or not at all
    /// (“Ü”).
    static func usKey(forKeyCap cap: String) -> UInt8? {
        guard cap.count == 1, let character = cap.lowercased().first,
              let stroke = firmwareStroke(for: character), stroke.modifiers.isEmpty else { return nil }
        return stroke.usage
    }

    /// The key that types, with `layout`, what a U.S. key types. Mac shortcuts go by the character
    /// a key types, so ⌘Z must press the key that types z: the U.S. Y key on Swiss German. Keys
    /// that type no character, or whose character needs a modifier with `layout`, stay the same.
    static func layoutKey(forUSKey usage: UInt8, on layout: KeyboardLayoutMap?) -> UInt8 {
        guard let layout, let character = usCharacter(for: usage), let strokes = layout.strokes(for: character),
              strokes.count == 1, strokes[0].modifiers.isEmpty else { return usage }
        return strokes[0].usage
    }

    /// What a text step types with `layout`: the firmware's U.S. key presses, read with that
    /// layout. Characters the firmware can't type are left out.
    static func firmwareOutput(_ text: String, on layout: KeyboardLayoutMap) -> String {
        layout.approximateText(typedBy: normalizingLineEndings(text).compactMap(firmwareStroke(for:)))
    }

    /// A few characters that text steps type differently with `layout`, familiar ones first, with
    /// what comes out instead. A character the layout types with a dead key is shown with an “e”
    /// after it, which the dead key changes.
    static func mismatches(on layout: KeyboardLayoutMap, limit: Int = 3) -> [(written: String, typed: String)] {
        let candidates = "zyqawm@-/:;'\"()[]{}?=+*&_|\\#~`^$%!<>.,0123456789bcdefghijklnoprstuvx"
        var result: [(written: String, typed: String)] = []
        for character in candidates where result.count < limit {
            var written = String(character)
            if let stroke = firmwareStroke(for: character), layout.deadKeys[stroke] != nil {
                written += "e"
            }
            let typed = firmwareOutput(written, on: layout)
            if typed != written { result.append((written, typed)) }
        }
        return result
    }

    // MARK: Reading key presses as text

    /// A decoded macro step, or a run of taps that types text with the layout.
    enum Segment: Equatable, Sendable {
        case step(MacroStep)
        case text(String, [LayoutKeyStroke])
    }

    /// Splits decoded steps for the editor: a run of two or more taps that types printable text
    /// with `layout` becomes one `.text` segment, which is how text converted to key presses comes
    /// back from the trackball. Everything else stays as it is.
    static func segments(of steps: [MacroStep], on layout: KeyboardLayoutMap) -> [Segment] {
        var segments: [Segment] = []
        var run: [LayoutKeyStroke] = []
        func endRun() {
            if run.count >= 2, let text = layout.text(typedBy: run), text.contains(where: { !$0.isWhitespace }) {
                segments.append(.text(text, run))
            } else {
                segments += run.map { Segment.step($0.step) }
            }
            run.removeAll()
        }
        for step in steps {
            if case .tap(let modifiers, let usage) = step, layout.typesText(LayoutKeyStroke(usage, modifiers)) {
                run.append(LayoutKeyStroke(usage, modifiers))
            } else {
                endRun()
                segments.append(.step(step))
            }
        }
        endRun()
        return segments
    }
}

// MARK: - Reading layouts from macOS

extension KeyboardLayoutMap {
    /// The keyboard layout macOS types with now (for an input method, the layout underneath it),
    /// or nil if macOS has no key layout data for it. Text Input Sources calls belong on the main
    /// thread.
    @MainActor
    static func current() -> KeyboardLayoutMap? {
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let layout = KeyboardLayoutMap(source: source) {
            return layout
        }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return nil
        }
        return KeyboardLayoutMap(source: source)
    }

    /// Reads a layout by asking macOS (`UCKeyTranslate`) what every key, virtual key codes 0–127,
    /// types with no modifier, Shift, Option and Shift-Option, and then what every key types after
    /// each dead key. Virtual key codes become HID usages through `MacKeyMapping`, like recorded
    /// shortcuts, so the keys are identified by position.
    @MainActor
    init?(source: TISInputSource) {
        guard let layoutData = Self.data(of: source) else { return nil }
        let identifier = Self.string(kTISPropertyInputSourceID, of: source) ?? "unknown"
        let name = Self.string(kTISPropertyLocalizedName, of: source) ?? identifier
        let keyboardType = UInt32(LMGetKbdType())
        let keys: [(code: UInt16, usage: UInt8)] = (0..<128).compactMap { (code: UInt16) in
            guard let usage = MacKeyMapping.hidUsage(forVirtualKey: code), !MacroCodec.isModifierKey(usage),
                  usage != 0x39 /* Caps Lock */ else { return nil }
            return (code, usage)
        }
        var characters: [LayoutKeyStroke: String] = [:]
        var deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]] = [:]
        let didRead = layoutData.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) -> Bool in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return false }
            func translate(_ code: UInt16, _ modifiers: ModifierMask, _ deadKeyState: inout UInt32) -> String? {
                var length = 0
                var units = [UniChar](repeating: 0, count: 8)
                let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), Self.carbonModifierState(modifiers),
                                            keyboardType, OptionBits(0), &deadKeyState, 8, &length, &units)
                guard status == OSStatus(noErr) else { return nil }
                return String(decoding: units.prefix(length), as: UTF16.self)
            }
            var deadKeyStates: [LayoutKeyStroke: UInt32] = [:]
            for key in keys {
                for modifiers in LayoutKeyStroke.typingModifiers {
                    var state: UInt32 = 0
                    guard let typed = translate(key.code, modifiers, &state) else { continue }
                    let stroke = LayoutKeyStroke(key.usage, modifiers)
                    if typed.isEmpty {
                        if state != 0 { deadKeyStates[stroke] = state }
                    } else if Self.isPrintable(typed) {
                        characters[stroke] = typed
                    }
                }
            }
            for (deadKey, deadState) in deadKeyStates {
                var completions: [LayoutKeyStroke: String] = [:]
                for key in keys {
                    for modifiers in LayoutKeyStroke.typingModifiers {
                        let stroke = LayoutKeyStroke(key.usage, modifiers)
                        // A second dead key starts a new accent; leave those sequences out.
                        guard deadKeyStates[stroke] == nil else { continue }
                        var state = deadState
                        if let typed = translate(key.code, modifiers, &state), Self.isPrintable(typed) {
                            completions[stroke] = typed
                        }
                    }
                }
                deadKeys[deadKey] = completions
            }
            return true
        }
        guard didRead else { return nil }
        self.init(identifier: identifier, name: name, characters: characters, deadKeys: deadKeys)
    }

    private static func data(of source: TISInputSource) -> Data? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
    }

    private static func string(_ key: CFString, of source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    /// The modifier state `UCKeyTranslate` expects: Carbon's event modifiers, shifted right by 8.
    private static func carbonModifierState(_ modifiers: ModifierMask) -> UInt32 {
        var flags = 0
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.option) { flags |= optionKey }
        return UInt32((flags >> 8) & 0xFF)
    }

    /// Text without control characters or the private-use characters macOS uses for function keys.
    private static func isPrintable(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            scalar.properties.generalCategory != .control && !(0xE000...0xF8FF).contains(scalar.value)
        }
    }
}
