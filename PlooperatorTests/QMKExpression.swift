import Foundation

/// Evaluates QMK keycode expressions such as `LGUI(KC_C)`, `LT(2, KC_SPACE)` or
/// `MT(MOD_LCTL | MOD_LSFT, KC_A)` the way the C compiler would, so tests can state expected
/// keycodes in QMK's own spelling instead of copying numbers from the app.
///
/// The definitions follow `quantum/keycodes.h` (names, via `QMKBasicKeycodes`),
/// `quantum/modifiers.h` (`MOD_*`) and `quantum/quantum_keycodes.h` (the keycode functions),
/// all at the commit the Ploopy A+ firmware is built from.
struct QMKExpression {
    enum Failure: Error, Equatable {
        case unknownName(String)
        case malformed(String)
        case outOfRange(String)
    }

    /// Keymap-level names, e.g. the A+ keymap's `PKC_*` keycodes and `LAYER_*` constants.
    var names: [String: UInt16] = [:]

    /// The 16-bit keycode the expression stands for.
    func evaluate(_ expression: String) throws -> UInt16 {
        var parser = Parser(tokens: try Self.tokens(in: expression), source: expression, resolve: resolve)
        let value = try parser.expression()
        guard parser.isAtEnd else { throw Failure.malformed(expression) }
        guard (0...0xFFFF).contains(value) else { throw Failure.outOfRange(expression) }
        return UInt16(value)
    }

    // MARK: Definitions

    /// `#define LCTL(kc) (QK_LCTL | (kc))` and friends: the modifier bits are or-ed in, unmasked.
    private static let modifierFunctions: [String: Int] = [
        "LCTL": 0x0100, "LSFT": 0x0200, "LALT": 0x0400, "LGUI": 0x0800,
        "RCTL": 0x1100, "RSFT": 0x1200, "RALT": 0x1400, "RGUI": 0x1800,
        "C": 0x0100, "S": 0x0200, "A": 0x0400, "G": 0x0800,
        "LCMD": 0x0800, "LOPT": 0x0400, "RCMD": 0x1800, "ROPT": 0x1400,
        "LCS": 0x0300, "LCA": 0x0500, "LCG": 0x0900, "LSA": 0x0600, "LSG": 0x0A00, "LAG": 0x0C00,
        "LCSG": 0x0B00, "LCAG": 0x0D00, "LSAG": 0x0E00, "MEH": 0x0700, "HYPR": 0x0F00,
    ]

    /// `#define TG(layer) (QK_TOGGLE_LAYER | ((layer) & 0x1F))` and the other 32-layer functions.
    private static let layerFunctions: [String: Int] = [
        "TO": 0x5200, "MO": 0x5220, "DF": 0x5240, "TG": 0x5260, "OSL": 0x5280, "TT": 0x52C0, "PDF": 0x52E0,
    ]

    /// `enum mods_5bit` in `quantum/modifiers.h`, plus `SAFE_RANGE` (= `QK_USER`).
    private static let constants: [String: Int] = [
        "MOD_LCTL": 0x01, "MOD_LSFT": 0x02, "MOD_LALT": 0x04, "MOD_LGUI": 0x08,
        "MOD_RCTL": 0x11, "MOD_RSFT": 0x12, "MOD_RALT": 0x14, "MOD_RGUI": 0x18,
        "MOD_MEH": 0x07, "MOD_HYPR": 0x0F, "SAFE_RANGE": 0x7E40,
    ]

    /// Numbered names: keycodes.h defines `QK_MACRO_0`…`QK_MACRO_31`, `QK_KB_0`…`QK_KB_31` and
    /// `QK_USER_0`…`QK_USER_31`, and nothing beyond 31.
    private static let numberedNames: [(prefix: String, base: Int)] = [
        ("QK_MACRO_", 0x7700), ("QK_KB_", 0x7E00), ("QK_USER_", 0x7E40),
    ]

    private func resolve(_ name: String) -> Int? {
        if let value = names[name] ?? QMKBasicKeycodes.values[name] { return Int(value) }
        if let value = Self.constants[name] { return value }
        for (prefix, base) in Self.numberedNames where name.hasPrefix(prefix) {
            if let index = Int(name.dropFirst(prefix.count)), (0...31).contains(index) { return base + index }
        }
        return nil
    }

    fileprivate static func apply(_ function: String, _ arguments: [Int], source: String) throws -> Int {
        func requireCount(_ count: Int) throws {
            guard arguments.count == count else { throw Failure.malformed(source) }
        }
        if let bits = modifierFunctions[function] {
            try requireCount(1)
            return bits | arguments[0]
        }
        if let base = layerFunctions[function] {
            try requireCount(1)
            return base | (arguments[0] & 0x1F)
        }
        switch function {
        case "LT":  // LT(layer, kc) (QK_LAYER_TAP | (((layer) & 0xF) << 8) | ((kc) & 0xFF))
            try requireCount(2)
            return 0x4000 | (arguments[0] & 0xF) << 8 | (arguments[1] & 0xFF)
        case "MT":  // MT(mod, kc) (QK_MOD_TAP | (((mod) & 0x1F) << 8) | ((kc) & 0xFF))
            try requireCount(2)
            return 0x2000 | (arguments[0] & 0x1F) << 8 | (arguments[1] & 0xFF)
        case "LM":  // LM(layer, mod) (QK_LAYER_MOD | (((layer) & 0xF) << 5) | ((mod) & 0x1F))
            try requireCount(2)
            return 0x5000 | (arguments[0] & 0xF) << 5 | (arguments[1] & 0x1F)
        case "OSM":  // OSM(mod) (QK_ONE_SHOT_MOD | ((mod) & 0x1F))
            try requireCount(1)
            return 0x52A0 | (arguments[0] & 0x1F)
        default:
            throw Failure.unknownName(function)
        }
    }

    // MARK: Parsing

    fileprivate enum Token: Equatable {
        case word(String)
        case open, close, comma, bar
    }

    private static func tokens(in expression: String) throws -> [Token] {
        var tokens: [Token] = []
        var word = ""
        func flush() {
            if !word.isEmpty { tokens.append(.word(word)); word = "" }
        }
        for character in expression {
            switch character {
            case "(": flush(); tokens.append(.open)
            case ")": flush(); tokens.append(.close)
            case ",": flush(); tokens.append(.comma)
            case "|": flush(); tokens.append(.bar)
            case " ": flush()
            case "_", "a"..."z", "A"..."Z", "0"..."9": word.append(character)
            default: throw Failure.malformed(expression)
            }
        }
        flush()
        return tokens
    }

    /// expression := term ('|' term)* ; term := number | name | function '(' expression (',' expression)* ')'
    private struct Parser {
        let tokens: [Token]
        let source: String
        let resolve: (String) -> Int?
        var position = 0

        init(tokens: [Token], source: String, resolve: @escaping (String) -> Int?) {
            self.tokens = tokens
            self.source = source
            self.resolve = resolve
        }

        var isAtEnd: Bool { position == tokens.count }

        mutating func expression() throws -> Int {
            var value = try term()
            while position < tokens.count, tokens[position] == .bar {
                position += 1
                value |= try term()
            }
            return value
        }

        private mutating func term() throws -> Int {
            guard position < tokens.count, case .word(let word) = tokens[position] else {
                throw Failure.malformed(source)
            }
            position += 1
            if position < tokens.count, tokens[position] == .open {
                position += 1
                var arguments = [try expression()]
                while position < tokens.count, tokens[position] == .comma {
                    position += 1
                    arguments.append(try expression())
                }
                guard position < tokens.count, tokens[position] == .close else { throw Failure.malformed(source) }
                position += 1
                return try QMKExpression.apply(word, arguments, source: source)
            }
            if let number = Self.number(word) { return number }
            guard let value = resolve(word) else { throw Failure.unknownName(word) }
            return value
        }

        private static func number(_ word: String) -> Int? {
            guard let first = word.first, first.isNumber else { return nil }
            if word.lowercased().hasPrefix("0x") { return Int(word.dropFirst(2), radix: 16) }
            return Int(word)
        }
    }
}
