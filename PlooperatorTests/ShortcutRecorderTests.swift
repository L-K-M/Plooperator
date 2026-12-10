import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Plooperator

/// The shortcut recorder: its AppKit view records while it has keyboard focus, and not while
/// SwiftUI has disabled it; its kind decides what the field asks for and keeps.
@MainActor
final class ShortcutRecorderTests: XCTestCase {
    private final class Delegate: ShortcutRecorderViewDelegate {
        var isRecording = false
        var recorded: [RecordedShortcut] = []

        func recorderDidChangeRecording(_ recording: Bool) { isRecording = recording }
        func recorderDidChangeModifiers(_ modifiers: ModifierMask) {}
        func recorderDidRecord(_ shortcut: RecordedShortcut) { recorded.append(shortcut) }
    }

    /// A window that is never shown, with the recorder in it.
    private func makeRecorder() throws -> (NSWindow, ShortcutRecorderView, Delegate) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 40), styleMask: [.titled],
                              backing: .buffered, defer: true)
        let contentView = try XCTUnwrap(window.contentView)
        let view = ShortcutRecorderView(frame: contentView.bounds)
        let delegate = Delegate()
        view.delegate = delegate
        contentView.addSubview(view)
        return (window, view, delegate)
    }

    private func commandKey(_ keyCode: Int, _ character: String, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, characters: character,
                                       charactersIgnoringModifiers: character, isARepeat: false,
                                       keyCode: UInt16(keyCode)))
    }

    /// Lets work the recorder put off until after the current update run.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    func testRecordsTheNextShortcutWhileFocused() throws {
        let (window, view, delegate) = try makeRecorder()
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertTrue(delegate.isRecording)
        XCTAssertTrue(view.performKeyEquivalent(with: try commandKey(kVK_ANSI_Z, "z", in: window)))
        XCTAssertEqual(delegate.recorded, [RecordedShortcut(modifiers: .command, usage: 0x1D)])
        XCTAssertFalse(delegate.isRecording, "a recording ends with the first shortcut")
    }

    func testDisablingStopsARecordingInProgress() throws {
        let (window, view, delegate) = try makeRecorder()
        XCTAssertTrue(window.makeFirstResponder(view))
        view.isEnabled = false
        XCTAssertFalse(view.performKeyEquivalent(with: try commandKey(kVK_ANSI_Z, "z", in: window)))
        XCTAssertEqual(delegate.recorded, [], "keys pressed while disabled aren't recorded")
        drainMainQueue()
        XCTAssertFalse(delegate.isRecording)
        XCTAssertFalse(window.firstResponder === view)
    }

    func testDisabledRecorderDoesNotStartRecording() throws {
        let (window, view, delegate) = try makeRecorder()
        view.isEnabled = false
        XCTAssertFalse(view.acceptsFirstResponder)
        // When the view refuses, the window takes focus itself and still reports success.
        _ = window.makeFirstResponder(view)
        XCTAssertFalse(window.firstResponder === view)
        XCTAssertFalse(delegate.isRecording)
        view.isEnabled = true
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertTrue(delegate.isRecording)
    }

    /// Hold Key Down and Release Key steps keep only the key, so their field asks for a key and
    /// doesn't show held modifiers as if they were part of it.
    func testKeyFieldAsksForAKeyAndKeepsOnlyTheKey() {
        let kind = ShortcutRecorder.Kind.key
        let z = RecordedShortcut(modifiers: [], usage: 0x1D)
        XCTAssertEqual(kind.prompt(isRecording: false, heldModifiers: [], recorded: nil, layout: nil),
                       "Click to record a key")
        XCTAssertEqual(kind.prompt(isRecording: true, heldModifiers: [], recorded: nil, layout: nil), "Press a key…")
        XCTAssertEqual(kind.prompt(isRecording: true, heldModifiers: [.command, .shift], recorded: z, layout: nil),
                       "Press a key…", "held modifiers are left out, so they aren't shown")
        XCTAssertEqual(kind.prompt(isRecording: false, heldModifiers: [], recorded: z, layout: nil), "Z")
        XCTAssertEqual(kind.kept(from: RecordedShortcut(modifiers: .command, usage: 0x1D)), z)
        let shift = RecordedShortcut(modifiers: [], usage: 0xE1)
        XCTAssertEqual(kind.kept(from: shift), shift, "a modifier pressed on its own is the key")
        XCTAssertEqual(kind.accessibilityLabel, "Key recorder")
        XCTAssertEqual(kind.accessibilityHint,
                       "Click, then press the key to record. For a modifier such as Shift, press it on its own. Modifiers you hold with another key are left out.")
    }

    /// The button inspector and Press Shortcut steps keep the modifiers, and show them while held.
    func testShortcutFieldAsksForAKeyOrShortcut() {
        let kind = ShortcutRecorder.Kind.shortcut
        let commandZ = RecordedShortcut(modifiers: .command, usage: 0x1D)
        XCTAssertEqual(kind.prompt(isRecording: false, heldModifiers: [], recorded: nil, layout: nil),
                       "Click to record a shortcut")
        XCTAssertEqual(kind.prompt(isRecording: true, heldModifiers: [], recorded: nil, layout: nil),
                       "Press a key or shortcut…")
        XCTAssertEqual(kind.prompt(isRecording: true, heldModifiers: [.command, .shift], recorded: nil, layout: nil),
                       "⇧⌘ …")
        XCTAssertEqual(kind.prompt(isRecording: false, heldModifiers: [], recorded: commandZ, layout: nil), "⌘Z")
        XCTAssertEqual(kind.kept(from: commandZ), commandZ)
        XCTAssertEqual(kind.accessibilityLabel, "Shortcut recorder")
        XCTAssertEqual(kind.accessibilityHint, "Click, then press the key or shortcut to record.")
    }
}
