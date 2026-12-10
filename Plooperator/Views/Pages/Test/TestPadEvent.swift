import Foundation

/// Something the test pad noticed, reduced to what the Test Buttons page shows. The pad turns
/// AppKit events into these values, so the code that reads them doesn't depend on AppKit.
struct TestPadEvent: Sendable {
    enum Kind: Sendable {
        /// A mouse button went down or up. Buttons count from 1 (left), like QMK's MS_BTN1.
        case mouseButton(number: Int, isDown: Bool, clickCount: Int, modifiers: ModifierMask)
        case scroll(Scroll)
        /// The pointer moved by `distance` points. `isInside` says whether it is over the pad:
        /// a drag that starts on the pad carries on after leaving it.
        case pointerMoved(distance: Double, isInside: Bool)
        /// A key went down. Key repeats are left out.
        case key(Key)
        /// A key went down that has no USB usage Plooperator knows (key repeats are left out).
        case unknownKey(keyCode: UInt16, modifiers: ModifierMask)
        /// The held modifier keys changed. `changedKey` is the usage of the key that went down
        /// or up, if it has one.
        case modifiers(ModifierMask, changedKey: UInt8?)
        /// The mouse buttons held right now, as in `NSEvent.pressedMouseButtons` (bit 0 = left).
        case pressedButtons(Int)
        case pointerInside(Bool)
        /// The pad gained or lost keyboard focus. `modifiers` are the modifier keys held now.
        case focus(Bool, modifiers: ModifierMask)
    }

    /// One scroll event, in the direction the device sent it: natural scrolling is undone.
    struct Scroll: Sendable {
        /// Positive up, negative down.
        var vertical: Double
        /// Positive right, negative left.
        var horizontal: Double
        /// Trackpads and the Magic Mouse scroll smoothly; wheels, like the A+'s, scroll in steps.
        var isSmooth: Bool
        /// The start of a swipe on a trackpad.
        var beginsGesture: Bool
        /// Inertia that macOS adds after a swipe; the device didn't send it.
        var isMomentum: Bool
    }

    /// A key and the modifier keys held with it.
    struct Key: Hashable, Sendable {
        var modifiers: ModifierMask
        /// The USB HID usage, which is also QMK's basic keycode.
        var usage: UInt8
    }

    let kind: Kind
    /// Seconds since the Mac started, like `NSEvent.timestamp`.
    let timestamp: TimeInterval
}

extension TestPadEvent.Key {
    /// Mac style, with `layout`'s key caps: "⇧⌘Z", "↓", or "⌘" for a modifier key pressed on its
    /// own.
    func combination(on layout: KeyboardLayoutMap?) -> String {
        KeyDescriber.combination(modifiers, usage, on: layout)
    }

    /// The shortcut's name with `layout` ("Redo"), or the key's name where its cap is a symbol
    /// ("Down Arrow").
    func name(on layout: KeyboardLayoutMap?) -> String? {
        if !modifiers.isEmpty {
            return MacShortcuts.name(modifiers: modifiers, key: usage, on: layout)
        }
        let title = KeyDescriber.keyTitle(usage, on: layout)
        return title == KeyDescriber.keyCap(usage, on: layout) ? nil : title
    }

    /// "Shift + Command + Z", for VoiceOver.
    func spoken(on layout: KeyboardLayoutMap?) -> String {
        KeyDescriber.spokenCombination(modifiers, usage, on: layout)
    }

    /// `combination(on:)` with the Mac's current layout.
    @MainActor var combination: String { combination(on: KeyboardLayoutMonitor.shared.layout) }

    /// `name(on:)` with the Mac's current layout.
    @MainActor var name: String? { name(on: KeyboardLayoutMonitor.shared.layout) }

    /// `spoken(on:)` with the Mac's current layout.
    @MainActor var spoken: String { spoken(on: KeyboardLayoutMonitor.shared.layout) }
}
