import Foundation

/// QMK's 5-bit modifier mask, used by modded keys, mod-taps, layer-mods and one-shot mods.
/// Bit 4 selects the right-hand modifiers; QMK cannot mix left and right in one mask.
struct ModifierMask: OptionSet, Hashable, Sendable {
    let rawValue: UInt8
    static let control = ModifierMask(rawValue: 0x01)
    static let shift = ModifierMask(rawValue: 0x02)
    static let option = ModifierMask(rawValue: 0x04)   // QMK: Alt
    static let command = ModifierMask(rawValue: 0x08)  // QMK: GUI
    static let rightSide = ModifierMask(rawValue: 0x10)

    var withoutSide: ModifierMask { subtracting(.rightSide) }
    var isEmpty: Bool { withoutSide.rawValue == 0 }

    /// macOS-style symbols in the canonical order ⌃⌥⇧⌘.
    var symbols: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    var names: [String] {
        var result: [String] = []
        if contains(.control) { result.append("Control") }
        if contains(.option) { result.append("Option") }
        if contains(.shift) { result.append("Shift") }
        if contains(.command) { result.append("Command") }
        return result
    }
}

/// The layer operations QMK encodes as "operation + 5-bit layer number" (keycodes 0x5200-0x52FF).
enum LayerOperation: UInt16, CaseIterable, Hashable, Sendable {
    case to = 0x5200              // TO(n): switch to n, turning other layers off
    case momentary = 0x5220       // MO(n): active while held
    case defaultLayer = 0x5240    // DF(n): set the base layer until replug
    case toggle = 0x5260          // TG(n): toggle on/off
    case oneShot = 0x5280         // OSL(n): active for the next key press
    case tapToggle = 0x52C0       // TT(n): hold = momentary, tap repeatedly = toggle
    case persistentDefault = 0x52E0 // PDF(n): set the base layer and save it

    var qmkName: String {
        switch self {
        case .to: "TO"
        case .momentary: "MO"
        case .defaultLayer: "DF"
        case .toggle: "TG"
        case .oneShot: "OSL"
        case .tapToggle: "TT"
        case .persistentDefault: "PDF"
        }
    }
}

/// A decoded QMK keycode (keycode spec 0.0.x, VIA protocol 12/13).
///
/// `init(rawValue:)` never fails: anything without structure becomes `.other`, so every value
/// read from a device round-trips through `rawValue` unchanged.
enum KeyAction: Hashable, Sendable {
    /// KC_NO (0x0000): the button does nothing.
    case none
    /// KC_TRNS (0x0001): fall through to the next active layer below.
    case transparent
    /// QK_BASIC 0x0002-0x00FF: a key, media key, mouse key or modifier.
    case basic(UInt8)
    /// QK_MODS: a key pressed together with modifiers, e.g. ⌘C.
    case modified(ModifierMask, UInt8)
    /// QK_MOD_TAP: tap for the key, hold for the modifiers.
    case modTap(ModifierMask, UInt8)
    /// QK_LAYER_TAP: tap for the key, hold for the layer (layers 0-15).
    case layerTap(layer: Int, key: UInt8)
    /// QK_LAYER_MOD: hold for the layer plus modifiers (layers 0-15).
    case layerMod(layer: Int, ModifierMask)
    /// TO / MO / DF / TG / OSL / TT / PDF with a layer number (0-31).
    case layer(LayerOperation, Int)
    /// QK_ONE_SHOT_MOD: modifiers apply to the next key press.
    case oneShotModifiers(ModifierMask)
    /// QK_MACRO: run dynamic macro n (VIA's M0, M1, …).
    case macro(Int)
    /// QK_KB: keyboard-level custom keycode n (Ploopy: 0 = DPI cycle, 1 = drag scroll).
    case keyboard(Int)
    /// QK_USER: keymap-level custom keycode n (the A+ keymap's own functions).
    case user(Int)
    /// Everything else (quantum, lighting, magic, …), identified by its raw value.
    case other(UInt16)

    static let modsBase: UInt16 = 0x0100
    static let modTapBase: UInt16 = 0x2000
    static let layerTapBase: UInt16 = 0x4000
    static let layerModBase: UInt16 = 0x5000
    static let oneShotModBase: UInt16 = 0x52A0
    static let macroBase: UInt16 = 0x7700
    static let macroLast: UInt16 = 0x777F
    static let keyboardBase: UInt16 = 0x7E00
    static let keyboardLast: UInt16 = 0x7E3F
    static let userBase: UInt16 = 0x7E40
    static let userLast: UInt16 = 0x7FFF

    init(rawValue value: UInt16) {
        switch value {
        case 0x0000:
            self = .none
        case 0x0001:
            self = .transparent
        case 0x0002...0x00FF:
            self = .basic(UInt8(value))
        case 0x0100...0x1FFF:
            self = .modified(ModifierMask(rawValue: UInt8((value >> 8) & 0x1F)), UInt8(value & 0xFF))
        case 0x2000...0x3FFF:
            self = .modTap(ModifierMask(rawValue: UInt8((value >> 8) & 0x1F)), UInt8(value & 0xFF))
        case 0x4000...0x4FFF:
            self = .layerTap(layer: Int((value >> 8) & 0x0F), key: UInt8(value & 0xFF))
        case 0x5000...0x51FF:
            self = .layerMod(layer: Int((value >> 5) & 0x0F), ModifierMask(rawValue: UInt8(value & 0x1F)))
        case 0x52A0...0x52BF:
            self = .oneShotModifiers(ModifierMask(rawValue: UInt8(value & 0x1F)))
        case 0x5200...0x52FF:
            let operation = LayerOperation(rawValue: value & 0xFFE0)!
            self = .layer(operation, Int(value & 0x1F))
        case Self.macroBase...Self.macroLast:
            self = .macro(Int(value - Self.macroBase))
        case Self.keyboardBase...Self.keyboardLast:
            self = .keyboard(Int(value - Self.keyboardBase))
        case Self.userBase...Self.userLast:
            self = .user(Int(value - Self.userBase))
        default:
            self = .other(value)
        }
    }

    /// The 16-bit keycode. Arguments are masked to their field widths.
    var rawValue: UInt16 {
        switch self {
        case .none: 0x0000
        case .transparent: 0x0001
        case .basic(let key): UInt16(key)
        case .modified(let mods, let key):
            // QK_MODS is "mask << 8 | key" (LCTL = 0x0100 … RGUI = 0x1800). A mask without
            // modifier bits would decode as a basic key, so encode it as one.
            mods.rawValue & 0x1F == 0 ? UInt16(key) : UInt16(mods.rawValue & 0x1F) << 8 | UInt16(key)
        case .modTap(let mods, let key):
            Self.modTapBase | UInt16(mods.rawValue & 0x1F) << 8 | UInt16(key)
        case .layerTap(let layer, let key):
            Self.layerTapBase | UInt16(layer & 0x0F) << 8 | UInt16(key)
        case .layerMod(let layer, let mods):
            Self.layerModBase | UInt16(layer & 0x0F) << 5 | UInt16(mods.rawValue & 0x1F)
        case .layer(let operation, let layer):
            operation.rawValue | UInt16(layer & 0x1F)
        case .oneShotModifiers(let mods):
            Self.oneShotModBase | UInt16(mods.rawValue & 0x1F)
        case .macro(let index):
            Self.macroBase + UInt16(clamping: max(0, min(index, Int(Self.macroLast - Self.macroBase))))
        case .keyboard(let index):
            Self.keyboardBase + UInt16(clamping: max(0, min(index, Int(Self.keyboardLast - Self.keyboardBase))))
        case .user(let index):
            Self.userBase + UInt16(clamping: max(0, min(index, Int(Self.userLast - Self.userBase))))
        case .other(let value): value
        }
    }

    /// The layer this action switches to or holds, if any.
    var targetLayer: Int? {
        switch self {
        case .layer(_, let layer), .layerTap(let layer, _), .layerMod(let layer, _): layer
        default: nil
        }
    }
}
