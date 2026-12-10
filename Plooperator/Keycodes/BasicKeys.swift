import Foundation

/// A basic keycode (0x04-0xFF) with a Mac-friendly label.
struct BasicKey: Hashable, Sendable, Identifiable {
    enum Group: Hashable, Sendable {
        case letter, digit, punctuation, editing, navigation, function, keypad, modifier, media, system, mouse, international, legacy
    }

    var id: UInt8 { value }
    let value: UInt8
    /// QMK's canonical name (keycodes spec 0.0.8), e.g. `KC_LEFT_BRACKET`.
    let qmkName: String
    /// What a Mac user calls it, e.g. "Left Bracket".
    let title: String
    /// Compact form for tight spaces: a symbol or the key cap, e.g. "[" or "⌫".
    let cap: String
    let group: Group
}

enum BasicKeys {
    static func key(_ value: UInt8) -> BasicKey? { byValue[value] }

    static let byValue: [UInt8: BasicKey] = Dictionary(uniqueKeysWithValues: all.map { ($0.value, $0) })

    static let all: [BasicKey] = letters + digits + named

    private static let letters: [BasicKey] = (0..<26).map { i in
        let letter = String(UnicodeScalar(UInt8(65 + i)))
        return BasicKey(value: UInt8(0x04 + i), qmkName: "KC_\(letter)", title: letter, cap: letter, group: .letter)
    }

    private static let digits: [BasicKey] = (0..<10).map { i in
        let digit = i == 9 ? "0" : String(i + 1)
        return BasicKey(value: UInt8(0x1E + i), qmkName: "KC_\(digit)", title: digit, cap: digit, group: .digit)
    }

    private static func k(_ value: UInt8, _ name: String, _ title: String, _ cap: String? = nil, _ group: BasicKey.Group) -> BasicKey {
        BasicKey(value: value, qmkName: name, title: title, cap: cap ?? title, group: group)
    }

    private static let named: [BasicKey] = [
        k(0x28, "KC_ENTER", "Return", "↩", .editing),
        k(0x29, "KC_ESCAPE", "Escape", "⎋", .editing),
        k(0x2A, "KC_BACKSPACE", "Delete", "⌫", .editing),
        k(0x2B, "KC_TAB", "Tab", "⇥", .editing),
        k(0x2C, "KC_SPACE", "Space", "␣", .editing),
        k(0x2D, "KC_MINUS", "Minus", "-", .punctuation),
        k(0x2E, "KC_EQUAL", "Equals", "=", .punctuation),
        k(0x2F, "KC_LEFT_BRACKET", "Left Bracket", "[", .punctuation),
        k(0x30, "KC_RIGHT_BRACKET", "Right Bracket", "]", .punctuation),
        k(0x31, "KC_BACKSLASH", "Backslash", "\\", .punctuation),
        k(0x32, "KC_NONUS_HASH", "ISO #", "#", .punctuation),
        k(0x33, "KC_SEMICOLON", "Semicolon", ";", .punctuation),
        k(0x34, "KC_QUOTE", "Quote", "'", .punctuation),
        k(0x35, "KC_GRAVE", "Grave Accent", "`", .punctuation),
        k(0x36, "KC_COMMA", "Comma", ",", .punctuation),
        k(0x37, "KC_DOT", "Period", ".", .punctuation),
        k(0x38, "KC_SLASH", "Slash", "/", .punctuation),
        k(0x39, "KC_CAPS_LOCK", "Caps Lock", "⇪", .editing),
        k(0x3A, "KC_F1", "F1", nil, .function), k(0x3B, "KC_F2", "F2", nil, .function),
        k(0x3C, "KC_F3", "F3", nil, .function), k(0x3D, "KC_F4", "F4", nil, .function),
        k(0x3E, "KC_F5", "F5", nil, .function), k(0x3F, "KC_F6", "F6", nil, .function),
        k(0x40, "KC_F7", "F7", nil, .function), k(0x41, "KC_F8", "F8", nil, .function),
        k(0x42, "KC_F9", "F9", nil, .function), k(0x43, "KC_F10", "F10", nil, .function),
        k(0x44, "KC_F11", "F11", nil, .function), k(0x45, "KC_F12", "F12", nil, .function),
        k(0x46, "KC_PRINT_SCREEN", "Print Screen", "PrtSc", .legacy),
        k(0x47, "KC_SCROLL_LOCK", "Scroll Lock", "ScrLk", .legacy),
        k(0x48, "KC_PAUSE", "Pause", nil, .legacy),
        k(0x49, "KC_INSERT", "Insert / Help", "Ins", .navigation),
        k(0x4A, "KC_HOME", "Home", "↖", .navigation),
        k(0x4B, "KC_PAGE_UP", "Page Up", "⇞", .navigation),
        k(0x4C, "KC_DELETE", "Forward Delete", "⌦", .editing),
        k(0x4D, "KC_END", "End", "↘", .navigation),
        k(0x4E, "KC_PAGE_DOWN", "Page Down", "⇟", .navigation),
        k(0x4F, "KC_RIGHT", "Right Arrow", "→", .navigation),
        k(0x50, "KC_LEFT", "Left Arrow", "←", .navigation),
        k(0x51, "KC_DOWN", "Down Arrow", "↓", .navigation),
        k(0x52, "KC_UP", "Up Arrow", "↑", .navigation),
        k(0x53, "KC_NUM_LOCK", "Clear (Num Lock)", "⌧", .keypad),
        k(0x54, "KC_KP_SLASH", "Keypad /", "KP /", .keypad),
        k(0x55, "KC_KP_ASTERISK", "Keypad *", "KP *", .keypad),
        k(0x56, "KC_KP_MINUS", "Keypad -", "KP -", .keypad),
        k(0x57, "KC_KP_PLUS", "Keypad +", "KP +", .keypad),
        k(0x58, "KC_KP_ENTER", "Keypad Enter", "⌤", .keypad),
        k(0x59, "KC_KP_1", "Keypad 1", "KP 1", .keypad), k(0x5A, "KC_KP_2", "Keypad 2", "KP 2", .keypad),
        k(0x5B, "KC_KP_3", "Keypad 3", "KP 3", .keypad), k(0x5C, "KC_KP_4", "Keypad 4", "KP 4", .keypad),
        k(0x5D, "KC_KP_5", "Keypad 5", "KP 5", .keypad), k(0x5E, "KC_KP_6", "Keypad 6", "KP 6", .keypad),
        k(0x5F, "KC_KP_7", "Keypad 7", "KP 7", .keypad), k(0x60, "KC_KP_8", "Keypad 8", "KP 8", .keypad),
        k(0x61, "KC_KP_9", "Keypad 9", "KP 9", .keypad), k(0x62, "KC_KP_0", "Keypad 0", "KP 0", .keypad),
        k(0x63, "KC_KP_DOT", "Keypad .", "KP .", .keypad),
        k(0x64, "KC_NONUS_BACKSLASH", "ISO § / \\", "§", .punctuation),
        k(0x65, "KC_APPLICATION", "Context Menu", "▤", .legacy),
        k(0x66, "KC_KB_POWER", "Keyboard Power", "Pwr", .legacy),
        k(0x67, "KC_KP_EQUAL", "Keypad =", "KP =", .keypad),
        k(0x68, "KC_F13", "F13", nil, .function), k(0x69, "KC_F14", "F14", nil, .function),
        k(0x6A, "KC_F15", "F15", nil, .function), k(0x6B, "KC_F16", "F16", nil, .function),
        k(0x6C, "KC_F17", "F17", nil, .function), k(0x6D, "KC_F18", "F18", nil, .function),
        k(0x6E, "KC_F19", "F19", nil, .function), k(0x6F, "KC_F20", "F20", nil, .function),
        k(0x70, "KC_F21", "F21", nil, .function), k(0x71, "KC_F22", "F22", nil, .function),
        k(0x72, "KC_F23", "F23", nil, .function), k(0x73, "KC_F24", "F24", nil, .function),
        k(0x74, "KC_EXECUTE", "Execute", nil, .legacy),
        k(0x75, "KC_HELP", "Help", nil, .legacy),
        k(0x76, "KC_MENU", "Menu", nil, .legacy),
        k(0x77, "KC_SELECT", "Select", nil, .legacy),
        k(0x78, "KC_STOP", "Stop", nil, .legacy),
        k(0x79, "KC_AGAIN", "Again", nil, .legacy),
        k(0x7A, "KC_UNDO", "Undo Key", nil, .legacy),
        k(0x7B, "KC_CUT", "Cut Key", nil, .legacy),
        k(0x7C, "KC_COPY", "Copy Key", nil, .legacy),
        k(0x7D, "KC_PASTE", "Paste Key", nil, .legacy),
        k(0x7E, "KC_FIND", "Find Key", nil, .legacy),
        k(0x7F, "KC_KB_MUTE", "Keyboard Mute", nil, .legacy),
        k(0x80, "KC_KB_VOLUME_UP", "Keyboard Volume Up", nil, .legacy),
        k(0x81, "KC_KB_VOLUME_DOWN", "Keyboard Volume Down", nil, .legacy),
        k(0x82, "KC_LOCKING_CAPS_LOCK", "Locking Caps Lock", nil, .legacy),
        k(0x83, "KC_LOCKING_NUM_LOCK", "Locking Num Lock", nil, .legacy),
        k(0x84, "KC_LOCKING_SCROLL_LOCK", "Locking Scroll Lock", nil, .legacy),
        k(0x85, "KC_KP_COMMA", "Keypad ,", "KP ,", .keypad),
        k(0x86, "KC_KP_EQUAL_AS400", "Keypad = (AS/400)", nil, .legacy),
        k(0x87, "KC_INTERNATIONAL_1", "International 1 (JIS _)", "Int1", .international),
        k(0x88, "KC_INTERNATIONAL_2", "International 2", "Int2", .international),
        k(0x89, "KC_INTERNATIONAL_3", "International 3 (JIS ¥)", "Int3", .international),
        k(0x8A, "KC_INTERNATIONAL_4", "International 4", "Int4", .international),
        k(0x8B, "KC_INTERNATIONAL_5", "International 5", "Int5", .international),
        k(0x8C, "KC_INTERNATIONAL_6", "International 6", "Int6", .international),
        k(0x8D, "KC_INTERNATIONAL_7", "International 7", "Int7", .international),
        k(0x8E, "KC_INTERNATIONAL_8", "International 8", "Int8", .international),
        k(0x8F, "KC_INTERNATIONAL_9", "International 9", "Int9", .international),
        k(0x90, "KC_LANGUAGE_1", "Language 1 (Kana)", "Lang1", .international),
        k(0x91, "KC_LANGUAGE_2", "Language 2 (Eisū)", "Lang2", .international),
        k(0x92, "KC_LANGUAGE_3", "Language 3", "Lang3", .international),
        k(0x93, "KC_LANGUAGE_4", "Language 4", "Lang4", .international),
        k(0x94, "KC_LANGUAGE_5", "Language 5", "Lang5", .international),
        k(0x95, "KC_LANGUAGE_6", "Language 6", "Lang6", .international),
        k(0x96, "KC_LANGUAGE_7", "Language 7", "Lang7", .international),
        k(0x97, "KC_LANGUAGE_8", "Language 8", "Lang8", .international),
        k(0x98, "KC_LANGUAGE_9", "Language 9", "Lang9", .international),
        k(0x99, "KC_ALTERNATE_ERASE", "Alternate Erase", nil, .legacy),
        k(0x9A, "KC_SYSTEM_REQUEST", "System Request", nil, .legacy),
        k(0x9B, "KC_CANCEL", "Cancel", nil, .legacy),
        k(0x9C, "KC_CLEAR", "Clear", nil, .legacy),
        k(0x9D, "KC_PRIOR", "Prior", nil, .legacy),
        k(0x9E, "KC_RETURN", "Return (legacy)", nil, .legacy),
        k(0x9F, "KC_SEPARATOR", "Separator", nil, .legacy),
        k(0xA0, "KC_OUT", "Out", nil, .legacy),
        k(0xA1, "KC_OPER", "Oper", nil, .legacy),
        k(0xA2, "KC_CLEAR_AGAIN", "Clear/Again", nil, .legacy),
        k(0xA3, "KC_CRSEL", "CrSel", nil, .legacy),
        k(0xA4, "KC_EXSEL", "ExSel", nil, .legacy),
        k(0xA5, "KC_SYSTEM_POWER", "Power", "⏻", .system),
        k(0xA6, "KC_SYSTEM_SLEEP", "Sleep", "☾", .system),
        k(0xA7, "KC_SYSTEM_WAKE", "Wake", nil, .system),
        k(0xA8, "KC_AUDIO_MUTE", "Mute", "🔇", .media),
        k(0xA9, "KC_AUDIO_VOL_UP", "Volume Up", "🔊", .media),
        k(0xAA, "KC_AUDIO_VOL_DOWN", "Volume Down", "🔉", .media),
        k(0xAB, "KC_MEDIA_NEXT_TRACK", "Next Track", "⏭", .media),
        k(0xAC, "KC_MEDIA_PREV_TRACK", "Previous Track", "⏮", .media),
        k(0xAD, "KC_MEDIA_STOP", "Stop Media", "⏹", .media),
        k(0xAE, "KC_MEDIA_PLAY_PAUSE", "Play/Pause", "⏯", .media),
        k(0xAF, "KC_MEDIA_SELECT", "Media Select", nil, .media),
        k(0xB0, "KC_MEDIA_EJECT", "Eject", "⏏", .media),
        k(0xB1, "KC_MAIL", "Mail", nil, .system),
        k(0xB2, "KC_CALCULATOR", "Calculator", nil, .system),
        k(0xB3, "KC_MY_COMPUTER", "My Computer", nil, .system),
        k(0xB4, "KC_WWW_SEARCH", "Browser Search", nil, .system),
        k(0xB5, "KC_WWW_HOME", "Browser Home", nil, .system),
        k(0xB6, "KC_WWW_BACK", "Browser Back", nil, .system),
        k(0xB7, "KC_WWW_FORWARD", "Browser Forward", nil, .system),
        k(0xB8, "KC_WWW_STOP", "Browser Stop", nil, .system),
        k(0xB9, "KC_WWW_REFRESH", "Browser Refresh", nil, .system),
        k(0xBA, "KC_WWW_FAVORITES", "Browser Favorites", nil, .system),
        k(0xBB, "KC_MEDIA_FAST_FORWARD", "Fast Forward", "⏩", .media),
        k(0xBC, "KC_MEDIA_REWIND", "Rewind", "⏪", .media),
        k(0xBD, "KC_BRIGHTNESS_UP", "Brightness Up", "☀︎", .media),
        k(0xBE, "KC_BRIGHTNESS_DOWN", "Brightness Down", "☼", .media),
        k(0xBF, "KC_CONTROL_PANEL", "Control Panel", nil, .system),
        k(0xC0, "KC_ASSISTANT", "Assistant", nil, .system),
        k(0xC1, "KC_MISSION_CONTROL", "Mission Control", nil, .media),
        k(0xC2, "KC_LAUNCHPAD", "Launchpad", nil, .media),
        k(0xCD, "MS_UP", "Pointer Up", nil, .mouse),
        k(0xCE, "MS_DOWN", "Pointer Down", nil, .mouse),
        k(0xCF, "MS_LEFT", "Pointer Left", nil, .mouse),
        k(0xD0, "MS_RGHT", "Pointer Right", nil, .mouse),
        k(0xD1, "MS_BTN1", "Left Click", nil, .mouse),
        k(0xD2, "MS_BTN2", "Right Click", nil, .mouse),
        k(0xD3, "MS_BTN3", "Middle Click", nil, .mouse),
        k(0xD4, "MS_BTN4", "Back", nil, .mouse),
        k(0xD5, "MS_BTN5", "Forward", nil, .mouse),
        k(0xD6, "MS_BTN6", "Mouse Button 6", "Button 6", .mouse),
        k(0xD7, "MS_BTN7", "Mouse Button 7", "Button 7", .mouse),
        k(0xD8, "MS_BTN8", "Mouse Button 8", "Button 8", .mouse),
        k(0xD9, "MS_WHLU", "Scroll Up", nil, .mouse),
        k(0xDA, "MS_WHLD", "Scroll Down", nil, .mouse),
        k(0xDB, "MS_WHLL", "Scroll Left", nil, .mouse),
        k(0xDC, "MS_WHLR", "Scroll Right", nil, .mouse),
        k(0xDD, "MS_ACL0", "Pointer Speed 0", nil, .mouse),
        k(0xDE, "MS_ACL1", "Pointer Speed 1", nil, .mouse),
        k(0xDF, "MS_ACL2", "Pointer Speed 2", nil, .mouse),
        k(0xE0, "KC_LEFT_CTRL", "Control", "⌃", .modifier),
        k(0xE1, "KC_LEFT_SHIFT", "Shift", "⇧", .modifier),
        k(0xE2, "KC_LEFT_ALT", "Option", "⌥", .modifier),
        k(0xE3, "KC_LEFT_GUI", "Command", "⌘", .modifier),
        k(0xE4, "KC_RIGHT_CTRL", "Right Control", "R⌃", .modifier),
        k(0xE5, "KC_RIGHT_SHIFT", "Right Shift", "R⇧", .modifier),
        k(0xE6, "KC_RIGHT_ALT", "Right Option", "R⌥", .modifier),
        k(0xE7, "KC_RIGHT_GUI", "Right Command", "R⌘", .modifier),
    ]
}
