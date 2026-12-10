import Foundation

/// Well-known macOS keyboard shortcuts, used to name recorded combinations ("⌘C" is "Copy")
/// and as one-click presets in the action picker.
struct MacShortcut: Hashable, Sendable, Identifiable {
    enum Group: String, CaseIterable, Sendable {
        case editing = "Editing"
        case navigation = "Navigation"
        case windows = "Windows & Tabs"
        case system = "System"
    }

    var id: UInt16 { keycode }
    let name: String
    let modifiers: ModifierMask
    let key: UInt8
    let group: Group
    /// Shown in the picker only when set: what the shortcut does where it is not obvious.
    var note: String? = nil

    /// The keycode with the U.S. key (`key`). See `keycode(on:)` for other layouts.
    var keycode: UInt16 { KeyAction.modified(modifiers, key).rawValue }

    /// The key to press for this shortcut with `layout`.
    func key(on layout: KeyboardLayoutMap?) -> UInt8 {
        MacShortcuts.layoutKey(forUSKey: key, on: layout)
    }

    /// The keycode that triggers this shortcut with `layout`: ⌘Z presses the key that types z.
    func keycode(on layout: KeyboardLayoutMap?) -> UInt16 {
        KeyAction.modified(modifiers, key(on: layout)).rawValue
    }

    /// Whether the shortcut can be offered with `layout`: its key (`key(on:)`) must be named as
    /// this shortcut. It isn't where the layout types the shortcut's character only with a
    /// modifier and puts another shortcut's character on the U.S. key: then pressing that key
    /// would trigger the other shortcut.
    func isAvailable(on layout: KeyboardLayoutMap?) -> Bool {
        MacShortcuts.name(modifiers: modifiers, key: key(on: layout), on: layout) == name
    }
}

/// Shortcuts are written here with U.S. keys, as Apple documents them. macOS matches menu
/// shortcuts by the character a key types while ⌘ is held, so with another keyboard layout a
/// shortcut is pressed with the key that types its character there (`shortcutLayout(_:)`): ⌘Z is
/// ⌘ and the U.S. Y key on Swiss German.
/// `layoutKey(forUSKey:on:)` and `usKey(for:on:)` translate between the two. Only keys that type
/// characters move; Space, Tab, the arrows and the keypad stay where they are.
enum MacShortcuts {
    /// The name for a modifier combination, if it is a standard macOS shortcut. With a layout,
    /// the key stands for the U.S. key that types the same character (`usKey(for:on:)`), so on
    /// Swiss German ⌘ with the U.S. Y key is Undo, and ⌘ with the U.S. Z key (which types y) has no
    /// name.
    static func name(modifiers: ModifierMask, key: UInt8, on layout: KeyboardLayoutMap? = nil) -> String? {
        guard let usKey = usKey(for: key, on: layout) else { return nil }
        return byCombination[Combination(modifiers: modifiers.withoutSide, key: usKey)]
    }

    /// The key that presses a shortcut written with the U.S. key `usKey`, with `layout`: the key
    /// that types the same character without modifiers. Keys that type no character stay the
    /// same, and so do keys whose character the layout types only with a modifier or off the
    /// letter, digit and punctuation keys, and every key with layouts for other scripts
    /// (`shortcutLayout(_:)`).
    static func layoutKey(forUSKey usKey: UInt8, on layout: KeyboardLayoutMap?) -> UInt8 {
        guard let layout = shortcutLayout(layout), KeyDescriber.isCharacterKey(usKey) else { return usKey }
        let key = KeyboardLayoutText.layoutKey(forUSKey: usKey, on: layout)
        return KeyDescriber.isCharacterKey(key) ? key : usKey
    }

    /// The U.S. key that `key` stands for in shortcuts with `layout`, the reverse of
    /// `layoutKey(forUSKey:on:)`: the U.S. key that types the same character without modifiers.
    /// A key that types no character, or a character that U.S. keyboards don't type without a
    /// modifier (Ü), stands for the U.S. key in its place. Nil if the layout types that U.S. key's
    /// character with another key: then this key stands for no U.S. key.
    static func usKey(for key: UInt8, on layout: KeyboardLayoutMap?) -> UInt8? {
        guard let layout = shortcutLayout(layout), KeyDescriber.isCharacterKey(key) else { return key }
        if let cap = layout.keyCap(for: key), let usKey = KeyboardLayoutText.usKey(forKeyCap: cap) {
            return usKey
        }
        return layoutKey(forUSKey: key, on: layout) == key ? key : nil
    }

    /// The layout that decides which keys press shortcuts: what the keys type while ⌘ is held
    /// with `layout` (`CommandKeyMaps`), which is what macOS matches shortcuts against. Swiss
    /// German keys type the same either way; Russian types QWERTY letters while ⌘ is held, and
    /// Tifinagh - AZERTY types AZERTY letters. For a layout without such a map (built by hand),
    /// `layout` itself if it types every Latin letter without modifiers, and otherwise nil, for
    /// the U.S. keys, as layouts for other scripts mostly have QWERTY letters on ⌘.
    static func shortcutLayout(_ layout: KeyboardLayoutMap?) -> KeyboardLayoutMap? {
        guard let layout else { return nil }
        if let commandKeys = CommandKeyMaps.map(for: layout) { return commandKeys }
        let typesLatinLetters = latinLetters.allSatisfy { letter in
            guard let strokes = layout.strokes(for: letter) else { return false }
            return strokes.count == 1 && strokes[0].modifiers.isEmpty
        }
        return typesLatinLetters ? layout : nil
    }

    private static let latinLetters = "abcdefghijklmnopqrstuvwxyz"

    private struct Combination: Hashable {
        let modifiers: ModifierMask
        let key: UInt8
    }

    private static let byCombination: [Combination: String] = {
        var table: [Combination: String] = [:]
        for shortcut in presets {
            table[Combination(modifiers: shortcut.modifiers, key: shortcut.key)] = shortcut.name
        }
        for (modifiers, key, name) in extraNames {
            table[Combination(modifiers: modifiers, key: key)] = name
        }
        return table
    }()

    // HID usages used below.
    private static let a: UInt8 = 0x04, c: UInt8 = 0x06, f: UInt8 = 0x09, h: UInt8 = 0x0B
    private static let m: UInt8 = 0x10, n: UInt8 = 0x11, o: UInt8 = 0x12, p: UInt8 = 0x13
    private static let q: UInt8 = 0x14, r: UInt8 = 0x15, s: UInt8 = 0x16, t: UInt8 = 0x17
    private static let v: UInt8 = 0x19, w: UInt8 = 0x1A, x: UInt8 = 0x1B, z: UInt8 = 0x1D
    private static let digit3: UInt8 = 0x20, digit4: UInt8 = 0x21, digit5: UInt8 = 0x22, digit0: UInt8 = 0x27
    private static let tab: UInt8 = 0x2B, space: UInt8 = 0x2C, escape: UInt8 = 0x29, backspace: UInt8 = 0x2A
    private static let minus: UInt8 = 0x2D, equal: UInt8 = 0x2E
    private static let leftBracket: UInt8 = 0x2F, rightBracket: UInt8 = 0x30
    private static let grave: UInt8 = 0x35, comma: UInt8 = 0x36
    private static let right: UInt8 = 0x4F, left: UInt8 = 0x50, down: UInt8 = 0x51, up: UInt8 = 0x52

    private static let cmd = ModifierMask.command
    private static let shiftCmd: ModifierMask = [.shift, .command]
    private static let ctrl = ModifierMask.control
    private static let ctrlShift: ModifierMask = [.control, .shift]
    private static let ctrlCmd: ModifierMask = [.control, .command]
    private static let optCmd: ModifierMask = [.option, .command]

    static let presets: [MacShortcut] = [
        MacShortcut(name: "Copy", modifiers: cmd, key: c, group: .editing),
        MacShortcut(name: "Paste", modifiers: cmd, key: v, group: .editing),
        MacShortcut(name: "Cut", modifiers: cmd, key: x, group: .editing),
        MacShortcut(name: "Undo", modifiers: cmd, key: z, group: .editing),
        MacShortcut(name: "Redo", modifiers: shiftCmd, key: z, group: .editing),
        MacShortcut(name: "Select All", modifiers: cmd, key: a, group: .editing),
        MacShortcut(name: "Find", modifiers: cmd, key: f, group: .editing),
        MacShortcut(name: "Save", modifiers: cmd, key: s, group: .editing),
        MacShortcut(name: "Print", modifiers: cmd, key: p, group: .editing),
        MacShortcut(name: "Move to Trash", modifiers: cmd, key: backspace, group: .editing, note: "In Finder"),

        MacShortcut(name: "Back", modifiers: cmd, key: leftBracket, group: .navigation,
                    note: "Works in Safari and Finder, which ignore the mouse Back button"),
        MacShortcut(name: "Forward", modifiers: cmd, key: rightBracket, group: .navigation,
                    note: "Works in Safari and Finder, which ignore the mouse Forward button"),
        MacShortcut(name: "Reload", modifiers: cmd, key: r, group: .navigation),
        MacShortcut(name: "Zoom In", modifiers: cmd, key: equal, group: .navigation),
        MacShortcut(name: "Zoom Out", modifiers: cmd, key: minus, group: .navigation),
        MacShortcut(name: "Actual Size", modifiers: cmd, key: digit0, group: .navigation),
        MacShortcut(name: "Open", modifiers: cmd, key: o, group: .navigation),

        MacShortcut(name: "New Tab", modifiers: cmd, key: t, group: .windows),
        MacShortcut(name: "Reopen Closed Tab", modifiers: shiftCmd, key: t, group: .windows),
        MacShortcut(name: "Close Tab or Window", modifiers: cmd, key: w, group: .windows),
        MacShortcut(name: "Next Tab", modifiers: ctrl, key: tab, group: .windows),
        MacShortcut(name: "Previous Tab", modifiers: ctrlShift, key: tab, group: .windows),
        MacShortcut(name: "New Window", modifiers: cmd, key: n, group: .windows),
        MacShortcut(name: "Next Window of App", modifiers: cmd, key: grave, group: .windows),
        MacShortcut(name: "Minimize Window", modifiers: cmd, key: m, group: .windows),
        MacShortcut(name: "Full Screen", modifiers: ctrlCmd, key: f, group: .windows),
        MacShortcut(name: "Hide App", modifiers: cmd, key: h, group: .windows),
        MacShortcut(name: "Quit App", modifiers: cmd, key: q, group: .windows),
        MacShortcut(name: "Switch Apps", modifiers: cmd, key: tab, group: .windows),

        MacShortcut(name: "Mission Control", modifiers: ctrl, key: up, group: .system),
        MacShortcut(name: "App Windows", modifiers: ctrl, key: down, group: .system),
        MacShortcut(name: "Previous Desktop", modifiers: ctrl, key: left, group: .system),
        MacShortcut(name: "Next Desktop", modifiers: ctrl, key: right, group: .system),
        MacShortcut(name: "Spotlight", modifiers: cmd, key: space, group: .system),
        MacShortcut(name: "Screenshot", modifiers: shiftCmd, key: digit3, group: .system),
        MacShortcut(name: "Screenshot of Selection", modifiers: shiftCmd, key: digit4, group: .system),
        MacShortcut(name: "Screenshot & Recording", modifiers: shiftCmd, key: digit5, group: .system),
        MacShortcut(name: "Emoji & Symbols", modifiers: ctrlCmd, key: space, group: .system),
        MacShortcut(name: "Settings", modifiers: cmd, key: comma, group: .system, note: "Of the frontmost app"),
        MacShortcut(name: "Force Quit", modifiers: optCmd, key: escape, group: .system),
        MacShortcut(name: "Lock Screen", modifiers: ctrlCmd, key: q, group: .system),
    ]

    /// Names for common combinations that are not offered as presets.
    private static let extraNames: [(ModifierMask, UInt8, String)] = [
        (shiftCmd, rightBracket, "Next Tab"),
        (shiftCmd, leftBracket, "Previous Tab"),
        (cmd, up, "Top of Document"),
        (cmd, down, "End of Document"),
        (cmd, left, "Start of Line"),
        (cmd, right, "End of Line"),
        (ModifierMask.option, left, "Previous Word"),
        (ModifierMask.option, right, "Next Word"),
    ]
}
