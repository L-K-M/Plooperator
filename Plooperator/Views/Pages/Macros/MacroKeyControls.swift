import SwiftUI

/// Toggle buttons for ⌃ ⌥ ⇧ ⌘, in the Mac's usual order.
struct MacroModifierToggles: View {
    @Binding var modifiers: ModifierMask

    private static let all: [(flag: ModifierMask, symbol: String, name: String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Self.all, id: \.name) { modifier in
                Toggle(isOn: Binding {
                    modifiers.contains(modifier.flag)
                } set: { isOn in
                    if isOn { modifiers.insert(modifier.flag) } else { modifiers.remove(modifier.flag) }
                }) {
                    Text(modifier.symbol)
                        .frame(minWidth: 14)
                }
                .toggleStyle(.button)
                .help(modifier.name)
                .accessibilityLabel(modifier.name)
            }
        }
    }
}

/// A menu of the keys a macro can press, grouped like a keyboard, with common Mac shortcuts
/// first if asked for. Keys are named as on a U.S. keyboard; with another layout, a key that
/// types a character picks the key that types that character with the layout, so that “Undo
/// (⌘Z)” presses ⌘ and the key that types z. Keys whose character needs a modifier with the
/// layout stay as they are, and their titles say what they type. Shortcuts pick their keys as
/// the button inspector's presets do (`MacShortcut.key(on:)`), and the ones the layout can't
/// press are left out.
struct MacroKeyMenu: View {
    let title: String
    var includesShortcuts = false
    var layout: KeyboardLayoutMap?
    /// The modifiers a plain key from the menu is pressed with. With ⌘, keys are picked by what
    /// they type while ⌘ is held, as shortcuts are.
    var modifiers: ModifierMask = []
    /// Called with the shortcut's modifiers (nil for a plain key) and the key.
    let onPick: (ModifierMask?, UInt8) -> Void

    var body: some View {
        Menu(title) {
            if includesShortcuts {
                ForEach(MacShortcut.Group.allCases, id: \.self) { group in
                    Menu(group.rawValue) {
                        ForEach(MacShortcuts.presets.filter { $0.group == group && $0.isAvailable(on: layout) }) { shortcut in
                            let key = shortcut.key(on: layout)
                            let written = KeyDescriber.combination(shortcut.modifiers, shortcut.key)
                            let pressed = KeyDescriber.combination(shortcut.modifiers, key, on: layout)
                            Button(itemTitle("\(shortcut.name) (\(written))", typing: pressed == written ? nil : pressed)) {
                                onPick(shortcut.modifiers, key)
                            }
                        }
                    }
                }
                Divider()
            }
            ForEach(Self.groups, id: \.title) { group in
                Menu(group.title) {
                    ForEach(group.keys) { key in
                        let picked = Self.choice(for: key.value, modifiers: modifiers, layout: layout)
                        Button(itemTitle(key.cap == key.title ? key.title : "\(key.title) (\(key.cap))", typing: picked.cap)) {
                            onPick(nil, picked.usage)
                        }
                    }
                }
            }
        }
        .fixedSize()
        .help(includesShortcuts ? "Choose a common shortcut or a key" : "Choose a key")
    }

    /// The key to press for a U.S. key: the one that types the same character with the layout
    /// (while ⌘ is held, if `modifiers` has ⌘: `MacShortcuts.layoutKey(forUSKey:on:)`), or else
    /// the key itself, with what it types when that differs.
    static func choice(for usage: UInt8, modifiers: ModifierMask,
                       layout: KeyboardLayoutMap?) -> (usage: UInt8, cap: String?) {
        let withCommand = modifiers.contains(.command)
        let translated = withCommand ? MacShortcuts.layoutKey(forUSKey: usage, on: layout)
                                     : KeyboardLayoutText.layoutKey(forUSKey: usage, on: layout)
        let keys = KeyDescriber.labelLayout(for: modifiers, layout)
        guard translated == usage, let cap = keys?.keyCap(for: usage), cap != KeyDescriber.keyCap(usage) else {
            return (translated, nil)
        }
        return (usage, cap)
    }

    /// A menu item's title, followed by what the key types with the layout when that isn't what
    /// the title says: “Left Bracket ([) – Ü with Swiss German”.
    private func itemTitle(_ title: String, typing cap: String?) -> String {
        guard let cap, let layout else { return title }
        return "\(title) – \(cap) with \(layout.name)"
    }

    /// The keys a macro can press (`MacroCodec.isMacroKey`), by group.
    private static let groups: [(title: String, keys: [BasicKey])] = {
        let order: [(BasicKey.Group, String)] = [
            (.letter, "Letters"), (.digit, "Numbers"), (.punctuation, "Punctuation"), (.editing, "Editing"),
            (.navigation, "Navigation"), (.function, "Function Keys"), (.modifier, "Modifier Keys"),
            (.keypad, "Keypad"), (.media, "Media"), (.system, "System"), (.mouse, "Mouse"),
            (.international, "International"), (.legacy, "Other Keys"),
        ]
        return order.compactMap { group, title in
            let keys = BasicKeys.all.filter { $0.group == group && MacroCodec.isMacroKey($0.value) }
            return keys.isEmpty ? nil : (title, keys)
        }
    }()
}

/// Describes keys the way the Mac's keyboard layout labels them, where that differs from the
/// U.S. key names the macro menus use: the key a U.S. keyboard calls Z is Y on Swiss German.
enum MacroKeyDescription {
    /// What a shortcut step does: the text a typing key types, or the combination as the layout
    /// labels it and its name.
    static func shortcut(modifiers: ModifierMask, usage: UInt8, layout: KeyboardLayoutMap?) -> String? {
        guard usage != 0 else { return nil }
        if let layout {
            if LayoutKeyStroke.typingModifiers.contains(modifiers),
               let typed = layout.text(typedBy: [LayoutKeyStroke(usage, modifiers)]),
               typed.contains(where: { !$0.isWhitespace }) {
                // A plain letter or digit needs no explanation.
                if modifiers.isEmpty, typed.uppercased() == KeyDescriber.keyCap(usage) { return nil }
                return "Types “\(typed)” with \(layout.name)"
            }
            let cap = KeyDescriber.keyCap(usage, on: KeyDescriber.labelLayout(for: modifiers, layout))
            if cap != KeyDescriber.keyCap(usage) {
                let name = MacShortcuts.name(modifiers: modifiers, key: usage, on: layout)
                return "\(modifiers.symbols)\(cap) with \(layout.name)" + (name.map { " · \($0)" } ?? "")
            }
        }
        return MacShortcuts.name(modifiers: modifiers, key: usage, on: layout)
    }

    /// The key as the layout labels it, where that differs from its U.S. name.
    static func key(usage: UInt8, layout: KeyboardLayoutMap?) -> String? {
        guard usage != 0, let layout, let cap = layout.keyCap(for: usage), cap != KeyDescriber.keyCap(usage) else {
            return nil
        }
        return "The \(cap) key with \(layout.name)"
    }
}
