import AppKit
import SwiftUI

/// The area that catches what the trackball sends: clicks, scrolling and movement while the
/// pointer is over it and, once it has been clicked, keys and shortcuts. It draws nothing; the
/// page draws the pad around it.
struct TestPad: NSViewRepresentable {
    let onEvent: @MainActor (TestPadEvent) -> Void

    func makeNSView(context: Context) -> TestPadEventView {
        let view = TestPadEventView()
        view.onEvent = onEvent
        return view
    }

    func updateNSView(_ view: TestPadEventView, context: Context) {
        view.onEvent = onEvent
    }
}

/// Turns AppKit events into `TestPadEvent`s. AppKit delivers events on the main thread and
/// NSView is main-actor isolated, so `onEvent` runs on the main actor.
final class TestPadEventView: NSView {
    var onEvent: (@MainActor (TestPadEvent) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // Follows the visible part of the view by itself. Active even while Plooperator is in the
        // background, as clicks and scrolling are.
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Test pad")
        setAccessibilityHelp("Clicks, scrolling and pointer movement over the pad are shown as they happen. Press the pad to show keys and shortcuts as well, and Escape to stop.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Focus

    override var acceptsFirstResponder: Bool { true }
    /// Tab never moves into the pad: once it has focus, it keeps every key but Esc, Tab included.
    override var canBecomeKeyView: Bool { false }
    /// The page shows focus around the whole pad.
    override var focusRingType: NSFocusRingType {
        get { .none }
        set {}
    }

    /// The click that brings the window forward counts too.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        send(.focus(true, modifiers: Self.heldModifiers))
        return true
    }

    override func resignFirstResponder() -> Bool {
        // Reported a moment later, as this can happen while SwiftUI updates its views.
        Task { [weak self] in
            guard let self else { return }
            self.send(.focus(self.window?.firstResponder === self, modifiers: Self.heldModifiers))
        }
        return true
    }

    /// The modifier keys held right now. Their changes only reach the pad while it has focus.
    private static var heldModifiers: ModifierMask {
        MacKeyMapping.modifiers(from: NSEvent.modifierFlags)
    }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self) ?? false
    }

    // MARK: Mouse buttons

    override func mouseDown(with event: NSEvent) { button(event, isDown: true) }
    override func mouseUp(with event: NSEvent) { button(event, isDown: false) }
    // Not passed on, so no context menu opens.
    override func rightMouseDown(with event: NSEvent) { button(event, isDown: true) }
    override func rightMouseUp(with event: NSEvent) { button(event, isDown: false) }
    override func otherMouseDown(with event: NSEvent) { button(event, isDown: true) }
    override func otherMouseUp(with event: NSEvent) { button(event, isDown: false) }

    /// Control-click asks for a context menu here; there is none.
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    private func button(_ event: NSEvent, isDown: Bool) {
        if isDown, window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        // `buttonNumber` counts from 0 (left); QMK and the page count from 1.
        send(.mouseButton(number: event.buttonNumber + 1, isDown: isDown, clickCount: event.clickCount,
                          modifiers: MacKeyMapping.modifiers(from: event.modifierFlags)),
             at: event.timestamp)
    }

    // MARK: Pointer

    override func mouseMoved(with event: NSEvent) {
        moved(event)
        // AppKit only sends plain moves while no button is down, so this clears releases the
        // pad missed (a button let go outside the window, say).
        send(.pressedButtons(NSEvent.pressedMouseButtons))
    }

    override func mouseDragged(with event: NSEvent) { moved(event) }
    override func rightMouseDragged(with event: NSEvent) { moved(event) }
    override func otherMouseDragged(with event: NSEvent) { moved(event) }

    override func mouseEntered(with event: NSEvent) {
        send(.pointerInside(true), at: event.timestamp)
    }

    override func mouseExited(with event: NSEvent) {
        send(.pointerInside(false), at: event.timestamp)
        send(.pressedButtons(NSEvent.pressedMouseButtons))
    }

    private func moved(_ event: NSEvent) {
        // Drags keep coming here after the pointer leaves the pad, so check where it is.
        let isInside = visibleRect.contains(convert(event.locationInWindow, from: nil))
        send(.pointerMoved(distance: hypot(event.deltaX, event.deltaY), isInside: isInside), at: event.timestamp)
    }

    // MARK: Scrolling

    // Not passed on, so a wheel turned over the pad doesn't scroll the page.
    override func scrollWheel(with event: NSEvent) {
        // AppKit's deltas are positive toward the top and the left of a document, and natural
        // scrolling flips both. Undo the flip to get the direction the device sent.
        let flip: CGFloat = event.isDirectionInvertedFromDevice ? -1 : 1
        let scroll = TestPadEvent.Scroll(vertical: event.scrollingDeltaY * flip,
                                         horizontal: -event.scrollingDeltaX * flip,
                                         isSmooth: event.hasPreciseScrollingDeltas,
                                         beginsGesture: event.phase.contains(.began),
                                         isMomentum: !event.momentumPhase.isEmpty)
        send(.scroll(scroll), at: event.timestamp)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) { key(event) }

    /// Shortcuts reach the views in the window before the menu bar, so while the pad has focus it
    /// takes them, and testing ⌘Z or ⌘R doesn't undo or reload anything. Only ⌘Q and ⌘W go on,
    /// so Plooperator can still be quit and its window closed.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.firstResponder === self, !Self.quitsOrCloses(event) else {
            return super.performKeyEquivalent(with: event)
        }
        key(event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        send(.modifiers(MacKeyMapping.modifiers(from: event.modifierFlags),
                        changedKey: MacKeyMapping.hidUsage(forVirtualKey: event.keyCode)),
             at: event.timestamp)
    }

    private func key(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        let modifiers = MacKeyMapping.modifiers(from: event.modifierFlags)
        guard let usage = MacKeyMapping.hidUsage(forVirtualKey: event.keyCode) else {
            send(.unknownKey(keyCode: event.keyCode, modifiers: modifiers), at: event.timestamp)
            return
        }
        send(.key(TestPadEvent.Key(modifiers: modifiers, usage: usage)), at: event.timestamp)
        // Esc on its own is shown too, then hands the keyboard back, so focus can't get stuck
        // here: the pad keeps every other key, Tab included.
        if usage == Self.escape, modifiers.isEmpty {
            window?.makeFirstResponder(nil)
        }
    }

    /// HID usage of the Esc key.
    private static let escape: UInt8 = 0x29

    /// ⌘Q or ⌘W, matched by character as the menu bar matches them.
    private static func quitsOrCloses(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
              let character = event.charactersIgnoringModifiers?.lowercased() else { return false }
        return character == "q" || character == "w"
    }

    private func send(_ kind: TestPadEvent.Kind, at timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        onEvent?(TestPadEvent(kind: kind, timestamp: timestamp))
    }
}
