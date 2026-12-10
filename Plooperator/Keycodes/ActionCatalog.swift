import Foundation

/// One entry in the action picker.
struct ActionChoice: Identifiable, Hashable {
    var id: UInt16 { keycode }
    let keycode: UInt16
    let title: String
    var subtitle: String? = nil
    /// Right-aligned hint, e.g. the key combination.
    var trailing: String? = nil
    var symbol: String? = nil
    /// The row's tooltip, for what the title and subtitle leave out.
    var help: String? = nil
}

/// The picker's categories.
enum ActionCategory: String, CaseIterable, Identifiable {
    case mouse, keyboard, media, device, layers, macros, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mouse: "Mouse"
        case .keyboard: "Keyboard"
        case .media: "Media"
        case .device: "Trackball"
        case .layers: "Layers"
        case .macros: "Macros"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .mouse: "computermouse"
        case .keyboard: "command"
        case .media: "playpause"
        case .device: "smallcircle.filled.circle"
        case .layers: "square.3.layers.3d"
        case .macros: "list.bullet.rectangle.portrait"
        case .other: "ellipsis.circle"
        }
    }

    /// The category button's tooltip: what the category holds.
    var help: String {
        switch self {
        case .mouse: "Mouse: clicks, scrolling and pointer movement"
        case .keyboard: "Keyboard: keys, Mac shortcuts and modifier keys"
        case .media: "Media: playback, volume, brightness and other system keys"
        case .device: "Trackball: special functions of this device's firmware"
        case .layers: "Layers: hold, toggle or switch to another set of button functions"
        case .macros: "Macros: play text and key presses stored on the trackball"
        case .other:
            "Other: turning the button off, restarting the trackball, firmware update mode and QMK keycodes"
        }
    }

    /// The category a keycode belongs to, so the picker opens where the current action is.
    static func of(_ keycode: UInt16, profile: DeviceProfile?) -> ActionCategory {
        if profile?.customKeycode(keycode) != nil { return .device }
        switch KeyAction(rawValue: keycode) {
        case .basic(let usage):
            if (0xCD...0xDF).contains(usage) { return .mouse }
            if let key = BasicKeys.key(usage), key.group == .media || key.group == .system { return .media }
            return .keyboard
        case .modified, .modTap, .oneShotModifiers: return .keyboard
        case .layer, .layerTap, .layerMod: return .layers
        case .macro: return .macros
        default: return .other
        }
    }
}

enum ActionCatalog {
    static let mouseButtons: [ActionChoice] = [
        choice(0xD1, subtitle: "Mouse button 1"),
        choice(0xD2, subtitle: "Mouse button 2"),
        choice(0xD3, subtitle: "Mouse button 3"),
        choice(0xD4, subtitle: "Mouse button 4", help: .detail),
        choice(0xD5, subtitle: "Mouse button 5", help: .detail),
        choice(0xD6, subtitle: nil, help: .detail),
        choice(0xD7, subtitle: nil, help: .detail),
        choice(0xD8, subtitle: nil, help: .detail),
    ]

    static let scrolling: [ActionChoice] = [0xD9, 0xDA, 0xDB, 0xDC].map { choice($0, subtitle: nil) }

    static let pointer: [ActionChoice] = [0xCD, 0xCE, 0xCF, 0xD0, 0xDD, 0xDE, 0xDF]
        .map { choice($0, subtitle: nil, help: pointerSpeedHelp[$0].map(Help.text)) }

    static let media: [ActionChoice] = [0xAE, 0xAB, 0xAC, 0xA9, 0xAA, 0xA8, 0xBD, 0xBE, 0xC1, 0xC2, 0xB0, 0xA6]
        .map { choice($0, subtitle: nil, symbol: mediaSymbols[$0]) }

    static let moreMedia: [ActionChoice] = [0xBB, 0xBC, 0xAD, 0xA5, 0xA7, 0xB4, 0xB2]
        .map { choice($0, subtitle: nil, symbol: mediaSymbols[$0]) }

    /// Modifier keys to hold, for ⌘-click, ⇧-click and so on.
    static let modifiers: [ActionChoice] = [
        ActionChoice(keycode: 0xE3, title: "Command", subtitle: "Hold for ⌘-click", trailing: "⌘", symbol: "command"),
        ActionChoice(keycode: 0xE1, title: "Shift", subtitle: "Hold for ⇧-click", trailing: "⇧", symbol: "shift"),
        ActionChoice(keycode: 0xE2, title: "Option", subtitle: "Hold for ⌥-click", trailing: "⌥", symbol: "option"),
        ActionChoice(keycode: 0xE0, title: "Control", subtitle: "Hold for ⌃-click", trailing: "⌃", symbol: "control"),
    ]

    static let specialKeys: [ActionChoice] = [
        0x29, 0x28, 0x2B, 0x2C, 0x2A, 0x4C, 0x52, 0x51, 0x50, 0x4F, 0x4B, 0x4E, 0x4A, 0x4D,
    ].map { usage in
        let key = BasicKeys.key(UInt8(usage))!
        return ActionChoice(keycode: UInt16(usage), title: key.title, trailing: key.cap == key.title ? nil : key.cap)
    }

    static let functionKeys: [ActionChoice] = (Array(0x3A...0x45) + Array(0x68...0x6F)).map { usage in
        let key = BasicKeys.key(UInt8(usage))!
        return ActionChoice(keycode: UInt16(usage), title: key.title)
    }

    /// The shortcut presets in `group` for the Mac's keyboard layout: each presses the key that
    /// types the shortcut's character with `layout` (⌘Z is ⌘ and the U.S. Y key on Swiss German),
    /// labeled as the layout labels it. Presets the layout can't press are left out
    /// (`MacShortcut.isAvailable(on:)`).
    static func shortcuts(in group: MacShortcut.Group, on layout: KeyboardLayoutMap?) -> [ActionChoice] {
        MacShortcuts.presets.filter { $0.group == group && $0.isAvailable(on: layout) }.map {
            ActionChoice(keycode: $0.keycode(on: layout), title: $0.name, subtitle: $0.note,
                         trailing: KeyDescriber.combination($0.modifiers, $0.key(on: layout), on: layout))
        }
    }

    static let firmware: [ActionChoice] = [
        ActionChoice(keycode: KeyDescriber.reboot, title: "Restart Trackball", symbol: "arrow.clockwise"),
        ActionChoice(keycode: KeyDescriber.bootloader, title: "Firmware Update Mode",
                     subtitle: "Stops working as a mouse until unplugged", symbol: "arrow.down.doc",
                     help: "Restarts the trackball in bootloader mode so you can install new firmware. It stops working as a mouse until you install firmware or unplug it."),
    ]

    private static let mediaSymbols: [UInt16: String] = [
        0xAE: "playpause.fill", 0xAB: "forward.end.fill", 0xAC: "backward.end.fill",
        0xA9: "speaker.wave.3.fill", 0xAA: "speaker.wave.1.fill", 0xA8: "speaker.slash.fill",
        0xBD: "sun.max.fill", 0xBE: "sun.min.fill", 0xC1: "rectangle.3.group", 0xC2: "square.grid.3x3.fill",
        0xB0: "eject.fill", 0xA6: "moon.fill", 0xBB: "forward.fill", 0xBC: "backward.fill", 0xAD: "stop.fill",
        0xA5: "power", 0xA7: "sunrise", 0xB4: "magnifyingglass", 0xB2: "plusminus",
    ]

    /// Tooltips for the Pointer Speed rows, whose names suggest they change the ball's speed.
    private static let pointerSpeedHelp: [UInt16: String] = [
        0xDD: "While held, other buttons that move the pointer or scroll do so slowly. The ball's speed stays the same.",
        0xDE: "While held, other buttons that move the pointer or scroll do so at medium speed. The ball's speed stays the same.",
        0xDF: "While held, other buttons that move the pointer or scroll do so fast. The ball's speed stays the same.",
    ]

    /// Where a row's tooltip comes from.
    private enum Help {
        /// The action's description (`KeyDescription.detail`).
        case detail
        case text(String)
    }

    private static func choice(_ keycode: UInt16, subtitle: String?, symbol: String? = nil,
                               help: Help? = nil) -> ActionChoice {
        let description = KeyDescriber().describe(keycode)
        let helpText: String? = switch help {
        case .detail: description.detail
        case .text(let text): text
        case nil: nil
        }
        return ActionChoice(keycode: keycode, title: description.title, subtitle: subtitle,
                            symbol: symbol ?? description.symbol, help: helpText)
    }
}
