import Foundation

/// How the app presents a keycode to a person.
struct KeyDescription: Hashable, Sendable {
    enum Category: String, Hashable, Sendable {
        case nothing, inherited, mouse, device, key, shortcut, media, layer, macro, firmware, unknown
    }

    /// What the button does, in plain words: "Left Click", "Copy", "Hold for Control layer".
    var title: String
    /// Compact secondary text, typically the key combination ("⌘C").
    var caption: String?
    /// A sentence or two of explanation; may be empty.
    var detail: String
    /// SF Symbol name.
    var symbol: String
    /// The keycode's QMK spelling, e.g. `LGUI(KC_C)` or `TG(2)`.
    var qmkName: String
    var category: Category
}

/// Turns keycodes into descriptions, using the device profile for device-specific keycodes
/// and layer names.
struct KeyDescriber {
    var profile: DeviceProfile?
    /// Short summaries of the macros' contents, by macro number.
    var macroSummaries: [Int: String] = [:]
    /// The Mac's keyboard layout. Keys that type characters are labeled as on it, and shortcuts
    /// named by the characters they type with it. Nil labels keys as on a U.S. keyboard. QMK
    /// names never depend on it.
    var layout: KeyboardLayoutMap?

    func macroSummary(_ index: Int) -> String? { macroSummaries[index] }

    func describe(_ keycode: UInt16) -> KeyDescription {
        if let custom = profile?.customKeycode(keycode) {
            return KeyDescription(title: custom.name, caption: nil, detail: custom.detail,
                                  symbol: "smallcircle.filled.circle",
                                  qmkName: custom.firmwareName ?? Self.qmkName(keycode),
                                  category: .device)
        }
        switch KeyAction(rawValue: keycode) {
        case .none:
            return KeyDescription(title: "Nothing", caption: nil, detail: "The button does nothing.",
                                  symbol: "nosign", qmkName: "KC_NO", category: .nothing)
        case .transparent:
            return KeyDescription(title: "Same as layer below", caption: nil,
                                  detail: "The button keeps whatever it does on the next active layer underneath.",
                                  symbol: "arrow.down.to.line", qmkName: "KC_TRNS", category: .inherited)
        case .basic(let usage):
            return describeBasic(usage)
        case .modified(let mods, let usage):
            let combination = Self.combination(mods, usage, on: layout)
            let name = MacShortcuts.name(modifiers: mods, key: usage, on: layout)
            var detail = name == nil ? "Presses \(Self.spokenCombination(mods, usage, on: layout))."
                                     : "Presses \(combination)."
            if mods.contains(.rightSide) && !mods.isEmpty { detail += " Uses the right-hand modifier keys." }
            return KeyDescription(title: name ?? combination, caption: name == nil ? nil : combination,
                                  detail: detail, symbol: "command", qmkName: Self.qmkName(keycode),
                                  category: .shortcut)
        case .modTap(let mods, let usage):
            let key = Self.keyTitle(usage, on: layout)
            return KeyDescription(title: "\(key) · hold for \(mods.symbols)",
                                  caption: nil,
                                  detail: "Tap for \(key); hold to keep \(mods.names.joined(separator: " + ")) pressed.",
                                  symbol: "command", qmkName: Self.qmkName(keycode), category: .shortcut)
        case .layerTap(let layer, let usage):
            let key = Self.keyTitle(usage, on: layout)
            return KeyDescription(title: "\(key) · hold for \(layerLabel(layer))",
                                  caption: nil,
                                  detail: "Tap for \(key); hold to use \(layerReference(layer)).",
                                  symbol: "square.3.layers.3d", qmkName: Self.qmkName(keycode), category: .layer)
        case .layerMod(let layer, let mods):
            return KeyDescription(title: "Hold for \(layerLabel(layer)) + \(mods.symbols)", caption: nil,
                                  detail: "While held, \(layerReference(layer)) is on and \(mods.names.joined(separator: " + ")) is pressed.",
                                  symbol: "square.3.layers.3d", qmkName: Self.qmkName(keycode), category: .layer)
        case .layer(let operation, let layer):
            return describeLayer(operation, layer, keycode: keycode)
        case .oneShotModifiers(let mods):
            return KeyDescription(title: "\(mods.symbols) for next press", caption: nil,
                                  detail: "\(mods.names.joined(separator: " + ")) is added to the next key or click.",
                                  symbol: "command", qmkName: Self.qmkName(keycode), category: .shortcut)
        case .macro(let index):
            let summary = macroSummary(index)
            return KeyDescription(title: "Macro \(index)", caption: summary,
                                  detail: "Plays macro \(index), which is stored on the trackball.",
                                  symbol: "list.bullet.rectangle.portrait", qmkName: Self.qmkName(keycode),
                                  category: .macro)
        case .keyboard(let index):
            return KeyDescription(title: "Custom function \(index)", caption: nil,
                                  detail: "A function defined by the trackball's firmware. Plooperator doesn't know what it does on this device.",
                                  symbol: "cpu", qmkName: Self.qmkName(keycode), category: .firmware)
        case .user(let index):
            return KeyDescription(title: "Keymap function \(index)", caption: nil,
                                  detail: "A function defined by the trackball's keymap. Plooperator doesn't know what it does on this device.",
                                  symbol: "cpu", qmkName: Self.qmkName(keycode), category: .firmware)
        case .other(let value):
            return describeOther(value)
        }
    }

    /// "Control layer" for named layers, "layer 3" otherwise.
    func layerLabel(_ layer: Int) -> String {
        if let info = profile?.layers[layer] {
            return "\(info.name) layer"
        }
        return "layer \(layer)"
    }

    /// The layer as it reads inside a sentence: "the Control layer", "layer 3".
    func layerReference(_ layer: Int) -> String {
        profile?.layers[layer] != nil ? "the \(layerLabel(layer))" : layerLabel(layer)
    }

    // MARK: - Basic keys

    private func describeBasic(_ usage: UInt8) -> KeyDescription {
        let qmk = Self.qmkName(UInt16(usage))
        guard let key = BasicKeys.key(usage) else {
            return KeyDescription(title: String(format: "Key 0x%02X", usage), caption: nil,
                                  detail: "A keyboard usage without a standard meaning.",
                                  symbol: "questionmark.square.dashed", qmkName: qmk, category: .unknown)
        }
        if let mouse = Self.mouseDetails[usage] {
            return KeyDescription(title: key.title, caption: nil, detail: mouse.detail, symbol: mouse.symbol,
                                  qmkName: qmk, category: .mouse)
        }
        switch key.group {
        case .media, .system:
            let supported = Self.macMediaKeys.contains(usage)
            return KeyDescription(title: key.title, caption: nil,
                                  detail: supported ? "A media key, as on Apple keyboards."
                                                    : "A media or system key. macOS may ignore it.",
                                  symbol: "playpause", qmkName: qmk, category: .media)
        case .modifier:
            return KeyDescription(title: key.title, caption: key.cap,
                                  detail: "Holds \(key.title) while the button is held, for example to ⌘-click.",
                                  symbol: "command", qmkName: qmk, category: .key)
        case .legacy, .international:
            return KeyDescription(title: key.title, caption: nil,
                                  detail: "A key that Mac keyboards don't have. Apps may ignore it.",
                                  symbol: "keyboard", qmkName: qmk, category: .key)
        default:
            let title = Self.keyTitle(usage, on: layout)
            let cap = Self.keyCap(usage, on: layout)
            return KeyDescription(title: title, caption: cap == title ? nil : cap,
                                  detail: "Presses the \(title) key.", symbol: "keyboard",
                                  qmkName: qmk, category: .key)
        }
    }

    /// Media and system usages macOS acts on.
    private static let macMediaKeys: Set<UInt8> = [
        0xA6, 0xA8, 0xA9, 0xAA, 0xAB, 0xAC, 0xAE, 0xB0, 0xBD, 0xBE, 0xC1, 0xC2,
    ]

    private static let mouseDetails: [UInt8: (detail: String, symbol: String)] = [
        0xD1: ("The primary mouse button.", "cursorarrow.click"),
        0xD2: ("The secondary button, for context menus.", "contextualmenu.and.cursorarrow"),
        0xD3: ("In browsers it opens links in a new tab and closes tabs.", "cursorarrow.click.2"),
        0xD4: ("Mouse button 4. Chrome, Firefox and many other apps go back; Safari and Finder ignore it, so use the ⌘[ shortcut there.", "chevron.backward.circle"),
        0xD5: ("Mouse button 5. Chrome, Firefox and many other apps go forward; Safari and Finder ignore it, so use the ⌘] shortcut there.", "chevron.forward.circle"),
        0xD6: ("An extra mouse button. Apps that let you assign mouse buttons can use it.", "computermouse"),
        0xD7: ("An extra mouse button. Apps that let you assign mouse buttons can use it.", "computermouse"),
        0xD8: ("An extra mouse button. Apps that let you assign mouse buttons can use it.", "computermouse"),
        0xD9: ("Scrolls up by one step per press; hold to keep scrolling.", "arrow.up.circle"),
        0xDA: ("Scrolls down by one step per press; hold to keep scrolling.", "arrow.down.circle"),
        0xDB: ("Scrolls left by one step per press; hold to keep scrolling.", "arrow.left.circle"),
        0xDC: ("Scrolls right by one step per press; hold to keep scrolling.", "arrow.right.circle"),
        0xCD: ("Moves the pointer up while held.", "arrow.up"),
        0xCE: ("Moves the pointer down while held.", "arrow.down"),
        0xCF: ("Moves the pointer left while held.", "arrow.left"),
        0xD0: ("Moves the pointer right while held.", "arrow.right"),
        0xDD: ("While held, button-driven pointer movement and scrolling are slow.", "tortoise"),
        0xDE: ("While held, button-driven pointer movement and scrolling are medium speed.", "hare"),
        0xDF: ("While held, button-driven pointer movement and scrolling are fast.", "hare.fill"),
    ]

    // MARK: - Layers

    private func describeLayer(_ operation: LayerOperation, _ layer: Int, keycode: UInt16) -> KeyDescription {
        let label = layerLabel(layer)
        let reference = layerReference(layer)
        let title: String
        let detail: String
        switch operation {
        case .momentary:
            title = "Hold for \(label)"
            detail = "\(reference.capitalizedFirst) is on while the button is held."
        case .toggle:
            title = "Toggle \(label)"
            detail = "Each press switches \(reference) on or off."
        case .to:
            title = "Switch to \(label)"
            detail = "Turns on \(reference) and turns off every other layer except the base layer."
        case .oneShot:
            title = "\(label.capitalizedFirst) for one press"
            // QMK ends a one-shot layer at the next press whose action isn't a modifier's, or,
            // if the OSL button is still held then, when it is let go (action.c, process_action
            // and OP_ONESHOT); `LayerActionNote` covers the other corners.
            detail = "A tap turns on \(reference) until your next press of another button. Modifier keys such as Shift don't count. If you hold the button while you press others, \(reference) stays on until you let go."
        case .tapToggle:
            title = "Hold or tap-toggle \(label)"
            detail = "Works like a hold while held; tapping it several times in a row (5 by default) leaves \(reference) on."
        case .defaultLayer:
            title = "Make \(label) the base"
            detail = "Uses \(reference) as the base layer until the trackball is unplugged."
        case .persistentDefault:
            title = "Make \(label) the base (saved)"
            detail = "Uses \(reference) as the base layer, also after unplugging."
        }
        return KeyDescription(title: title, caption: nil, detail: detail, symbol: "square.3.layers.3d",
                              qmkName: Self.qmkName(keycode), category: .layer)
    }

    // MARK: - Everything else

    private func describeOther(_ value: UInt16) -> KeyDescription {
        let qmk = Self.qmkName(value)
        if let special = Self.firmwareDetails[value] {
            return KeyDescription(title: special.title, caption: nil, detail: special.detail, symbol: "cpu",
                                  qmkName: qmk, category: .firmware)
        }
        if let entry = QMKKeycodeTable.entry(value) {
            return KeyDescription(title: entry.label ?? entry.alias ?? entry.name, caption: nil,
                                  detail: "A QMK function (\(entry.group.replacingOccurrences(of: "_", with: " "))). It only works if the trackball's firmware includes that feature.",
                                  symbol: "cpu", qmkName: qmk, category: .firmware)
        }
        return KeyDescription(title: String(format: "Keycode 0x%04X", value), caption: nil,
                              detail: "Plooperator doesn't recognise this keycode.",
                              symbol: "questionmark.square.dashed", qmkName: qmk, category: .unknown)
    }

    static let bootloader: UInt16 = 0x7C00
    static let reboot: UInt16 = 0x7C01
    static let clearEEPROM: UInt16 = 0x7C03

    private static let firmwareDetails: [UInt16: (title: String, detail: String)] = [
        bootloader: ("Firmware Update Mode",
                     "Restarts the trackball into its bootloader, where it appears as a drive for installing new firmware. It stops working as a mouse until it is unplugged."),
        reboot: ("Restart Trackball", "Restarts the trackball. Your settings are kept."),
        clearEEPROM: ("Erase Trackball Settings",
                      "Erases everything stored on the trackball (buttons, macros, DPI and other settings) and restarts it with factory defaults."),
    ]

    // MARK: - Names

    /// What a person calls a key: "Z", "Return", "Left Bracket". With a layout, a key that types
    /// characters is named by what it types there: the U.S. Y key is "Z" on Swiss German, and the
    /// U.S. [ key "Ü". A key that types what a U.S. key types gets that key's name ("-" is
    /// "Minus" wherever it is).
    static func keyTitle(_ usage: UInt8, on layout: KeyboardLayoutMap? = nil) -> String {
        if let cap = layoutCap(usage, on: layout), cap != BasicKeys.key(usage)?.cap {
            return KeyboardLayoutText.usKey(forKeyCap: cap).flatMap { BasicKeys.key($0)?.title } ?? cap
        }
        return BasicKeys.key(usage)?.title ?? String(format: "Key 0x%02X", usage)
    }

    /// What is printed on a key: "Z", "↩". With a layout, keys that type characters show what they
    /// type there ("Z" for the U.S. Y key on Swiss German).
    static func keyCap(_ usage: UInt8, on layout: KeyboardLayoutMap? = nil) -> String {
        layoutCap(usage, on: layout) ?? BasicKeys.key(usage)?.cap ?? String(format: "0x%02X", usage)
    }

    /// "⇧⌘Z" style, with the layout's key caps (`labelLayout(for:_:)`).
    static func combination(_ mods: ModifierMask, _ usage: UInt8, on layout: KeyboardLayoutMap? = nil) -> String {
        mods.symbols + keyCap(usage, on: labelLayout(for: mods, layout))
    }

    /// "Shift + Command + Z" style, for sentences.
    static func spokenCombination(_ mods: ModifierMask, _ usage: UInt8, on layout: KeyboardLayoutMap? = nil) -> String {
        (mods.names + [keyTitle(usage, on: labelLayout(for: mods, layout))]).joined(separator: " + ")
    }

    /// The layout whose caps label a key pressed with `mods`. With ⌘, by what the key types while
    /// ⌘ is held, which is how macOS reads shortcuts (`MacShortcuts.shortcutLayout`): with
    /// Russian, ⌘ and the U.S. C key is ⌘C, not ⌘С. Otherwise by what the key types.
    static func labelLayout(for mods: ModifierMask, _ layout: KeyboardLayoutMap?) -> KeyboardLayoutMap? {
        mods.contains(.command) ? MacShortcuts.shortcutLayout(layout) : layout
    }

    /// Whether a key types characters: a letter, digit or punctuation key. These are labeled as
    /// the layout labels them, and shortcuts with them follow the layout. Other keys (Space,
    /// Return, arrows, function keys, the keypad, media and mouse keys) keep their names.
    static func isCharacterKey(_ usage: UInt8) -> Bool {
        guard let group = BasicKeys.key(usage)?.group else { return false }
        return characterGroups.contains(group)
    }

    private static let characterGroups: Set<BasicKey.Group> = [.letter, .digit, .punctuation]

    /// The cap `layout` gives a key that types characters, if it gives one.
    private static func layoutCap(_ usage: UInt8, on layout: KeyboardLayoutMap?) -> String? {
        guard let layout, isCharacterKey(usage) else { return nil }
        return layout.keyCap(for: usage)
    }

    static func basicQMKName(_ usage: UInt8) -> String {
        switch usage {
        case 0x00: "KC_NO"
        case 0x01: "KC_TRNS"
        default: BasicKeys.key(usage)?.qmkName ?? String(format: "0x%02X", usage)
        }
    }

    /// keycodes.h names macro, QK_KB and QK_USER keycodes up to 31 (`QK_MACRO_31`), although the
    /// ranges hold more.
    private static let lastNumberedName = 31

    /// `QK_RMODS_MIN` in quantum_keycodes.h: the right-hand flag of a modified key (0x1000).
    private static let rightModifiersFlag = "QK_RMODS_MIN"

    private static func modifierFunctionNames(_ mods: ModifierMask) -> [String] {
        let side = mods.contains(.rightSide) ? "R" : "L"
        var names: [String] = []
        if mods.contains(.control) { names.append("\(side)CTL") }
        if mods.contains(.shift) { names.append("\(side)SFT") }
        if mods.contains(.option) { names.append("\(side)ALT") }
        if mods.contains(.command) { names.append("\(side)GUI") }
        return names
    }

    /// A 5-bit mask as `MOD_*` constants. QMK has no constant for the right-hand flag on its own,
    /// so that mask is written as its value.
    private static func modifierConstants(_ mods: ModifierMask) -> String {
        if mods == .rightSide { return String(format: "0x%02X", mods.rawValue) }
        let names = modifierFunctionNames(mods).map { "MOD_\($0)" }
        return names.isEmpty ? "0" : names.joined(separator: " | ")
    }

    /// The QMK spelling of a keycode, e.g. `LGUI(KC_C)`, `LT(2, KC_SPACE)`, `QK_BOOT`: an
    /// expression that QMK's headers evaluate to the keycode, or the keycode in hex where QMK has
    /// no name for it.
    static func qmkName(_ keycode: UInt16) -> String {
        let hex = String(format: "0x%04X", keycode)
        switch KeyAction(rawValue: keycode) {
        case .none: return "KC_NO"
        case .transparent: return "KC_TRNS"
        case .basic(let usage): return basicQMKName(usage)
        case .modified(let mods, let usage):
            // QK_MODS with only the right-hand flag has no modifier function, e.g. 0x1004.
            if mods == .rightSide { return "\(rightModifiersFlag) | \(basicQMKName(usage))" }
            return modifierFunctionNames(mods).reversed().reduce(basicQMKName(usage)) { "\($1)(\($0))" }
        case .modTap(let mods, let usage):
            return "MT(\(modifierConstants(mods)), \(basicQMKName(usage)))"
        case .layerTap(let layer, let usage):
            return "LT(\(layer), \(basicQMKName(usage)))"
        case .layerMod(let layer, let mods):
            return "LM(\(layer), \(modifierConstants(mods)))"
        case .layer(let operation, let layer):
            return "\(operation.qmkName)(\(layer))"
        case .oneShotModifiers(let mods):
            return "OSM(\(modifierConstants(mods)))"
        case .macro(let index):
            return index <= lastNumberedName ? "QK_MACRO_\(index)" : hex
        case .keyboard(let index):
            return index <= lastNumberedName ? "QK_KB_\(index)" : hex
        case .user(let index):
            return index <= lastNumberedName ? "QK_USER_\(index)" : hex
        case .other(let value):
            if let entry = QMKKeycodeTable.entry(value) { return entry.alias ?? entry.name }
            return hex
        }
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
