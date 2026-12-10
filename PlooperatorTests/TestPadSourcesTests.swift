import IOKit
import XCTest
@testable import Plooperator

/// `TestPadSources`: the trackball buttons the Test Buttons page names for a click or a key.
/// Sessions run against a stock A+ fake (`FakeVIAFirmware`) with buttons and macros stored the
/// way QMK stores them. What a macro sends follows the firmware (`send_string.c`, `action.c`),
/// and the keys the pad shows follow `ButtonTester`, which logs a modifier key on its own only if
/// it goes down while no other modifier is held and comes up with nothing pressed in between.
final class TestPadSourcesTests: XCTestCase {
    private typealias Output = TestPadSources.Output

    private let qmk = APlusSourceFixtures.qmk

    private static let deviceInfo = HIDDeviceInfo(
        id: 0x1_0000_0A2B, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
        versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
        serialNumber: nil, locationID: nil, transport: "USB")

    /// The last byte of the A+'s 3907-byte macro buffer, which VIA sets while it writes.
    private static let lastMacroByte = 3906

    /// A+ matrix columns (info.json), by the names the profile gives their buttons.
    private static let upperLeft = 1
    private static let topLeft = 2
    private static let topRight = 3
    private static let lowerRight = 5

    private static let rightHanded = DeviceProfile.aplus.startStates[0]
    private static let leftHanded = DeviceProfile.aplus.startStates[1]

    // MARK: Buttons, layers and macros

    /// Top right plays macro 0, which types "hi".
    @MainActor
    func testButtonPlayingAMacroIsFoundForTheKeysItTypes() async throws {
        let macro = try qmk.evaluate("QK_MACRO_0")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(macro, layer: 0, row: 0, column: Self.topRight)
            await firmware.storeMacroBytes(Array("hi".utf8) + [0x00])
        }
        let page = sources(session)
        XCTAssertEqual(page.sources(for: key(0x0C)), ["Macro 0 on Top right"]) // KC_I
        XCTAssertEqual(page.sources(for: key(0x0B)), ["Macro 0 on Top right"]) // KC_H
        XCTAssertEqual(page.sources(for: key(0x0C, .shift)), [], "the macro types a lowercase i")
    }

    /// Left GUI down, tap C, tap V, Left GUI up. The codec keeps the four steps, because two keys
    /// are tapped while ⌘ is held.
    @MainActor
    func testMacroShortcutsCarryTheModifierItHolds() async throws {
        let macro = try qmk.evaluate("QK_MACRO_0")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(macro, layer: 0, row: 0, column: Self.topRight)
            await firmware.storeMacroBytes([0x01, 0x02, 0xE3, 0x01, 0x01, 0x06, 0x01, 0x01, 0x19, 0x01, 0x03, 0xE3, 0x00])
        }
        let page = sources(session)
        XCTAssertEqual(page.sources(for: key(0x19, .command)), ["Macro 0 on Top right"])
        XCTAssertEqual(page.sources(for: key(0x06, .command)), ["Macro 0 on Top right"])
        XCTAssertEqual(page.sources(for: key(0x19)), [])
        XCTAssertEqual(page.sources(for: key(0xE3)), [], "keys went down while ⌘ was held, so the pad never logs ⌘ alone")
    }

    /// Left Shift down, "aBc", Left Shift up. The firmware presses Left Shift for B and lets go of
    /// it afterwards (`send_char_with_delay`), so c comes out unshifted.
    @MainActor
    func testMacroHoldingShiftIsNamedOnlyForWhatItTypes() async throws {
        let macro = try qmk.evaluate("QK_MACRO_0")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(macro, layer: 0, row: 0, column: Self.topRight)
            await firmware.storeMacroBytes([0x01, 0x02, 0xE1, 0x61, 0x42, 0x63, 0x01, 0x03, 0xE1, 0x00])
        }
        let page = sources(session)
        XCTAssertEqual(page.sources(for: key(0x06)), ["Macro 0 on Top right"])
        XCTAssertEqual(page.sources(for: key(0x06, .shift)), [])
        XCTAssertEqual(page.sources(for: key(0x05, .shift)), ["Macro 0 on Top right"])
    }

    /// Upper left plays macro 1, which types "hi" and then taps MS_BTN6.
    @MainActor
    func testMacroClickIsFoundUnderItsMouseButton() async throws {
        let macro = try qmk.evaluate("QK_MACRO_1")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(macro, layer: 0, row: 0, column: Self.upperLeft)
            await firmware.storeMacroBytes(Array("hi".utf8) + [0x00, 0x01, 0x01, 0xD6, 0x00])
        }
        let page = sources(session)
        XCTAssertEqual(page.buttons(forMouseButton: 6), ["Macro 1 on Upper left"])
        XCTAssertEqual(page.buttons(forMouseButton: 4), [], "Upper left no longer clicks Back")
    }

    /// Upper left holds layer 3 on, where Lower right sends ⌘C. Layer 3's KC_X is on the button
    /// held to keep the layer on, so nothing sends it.
    @MainActor
    func testButtonOnALayerYouSwitchToIsNamedWithTheLayer() async throws {
        let momentary = try qmk.evaluate("MO(3)")
        let copy = try qmk.evaluate("LGUI(KC_C)")
        let x = try qmk.evaluate("KC_X")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(momentary, layer: 0, row: 0, column: Self.upperLeft)
            await firmware.storeKeycode(copy, layer: 3, row: 0, column: Self.lowerRight)
            await firmware.storeKeycode(x, layer: 3, row: 0, column: Self.upperLeft)
        }
        let rightHanded = sources(session, mode: Self.rightHanded)
        XCTAssertEqual(rightHanded.sources(for: key(0x06, .command)), ["Lower right on layer 3"])
        XCTAssertEqual(rightHanded.sources(for: key(0x1B)), [])
        let leftHanded = sources(session, mode: Self.leftHanded)
        XCTAssertEqual(leftHanded.sources(for: key(0x06, .command)), [], "layer 1's Right Click covers MO(3)")
    }

    /// Upper left holds layer 3 on and ⌘ down (LM), so Lower right's KC_C on layer 3 comes out as
    /// ⌘C, which takes both buttons, and never as a plain C.
    @MainActor
    func testButtonOnALayerHeldWithModifiersIsLeftOut() async throws {
        let layerMod = try qmk.evaluate("LM(3, MOD_LGUI)")
        let c = try qmk.evaluate("KC_C")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(layerMod, layer: 0, row: 0, column: Self.upperLeft)
            await firmware.storeKeycode(c, layer: 3, row: 0, column: Self.lowerRight)
        }
        let page = sources(session)
        XCTAssertEqual(page.sources(for: key(0x06)), [])
        XCTAssertEqual(page.sources(for: key(0x06, .command)), [], "buttons pressed together aren't combined")
        XCTAssertEqual(page.sources(for: key(0xE3)), ["Upper left"], "held on its own, it presses ⌘")
    }

    @MainActor
    func testTapHoldKeysAndModifiedClicksAreFound() async throws {
        let layerTap = try qmk.evaluate("LT(3, KC_ESCAPE)")
        let modTap = try qmk.evaluate("MT(MOD_LCTL, KC_A)")
        let commandClick = try qmk.evaluate("LGUI(MS_BTN1)")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(layerTap, layer: 0, row: 0, column: Self.upperLeft)
            await firmware.storeKeycode(modTap, layer: 0, row: 0, column: Self.lowerRight)
            await firmware.storeKeycode(commandClick, layer: 0, row: 0, column: Self.topLeft)
        }
        let page = sources(session)
        XCTAssertEqual(page.sources(for: key(0x29)), ["Upper left"])
        XCTAssertEqual(page.sources(for: key(0x04)), ["Lower right"])
        // Held on its own, the mod-tap presses left Control, which the pad logs by itself.
        XCTAssertEqual(page.sources(for: key(0xE0)), ["Lower right"])
        XCTAssertEqual(page.buttons(forMouseButton: 1), ["Top left", "Lower left"], "in the profile's order")
    }

    /// Each mode names its own buttons. Toggle Left-Handed Mode on the Control layer switches to
    /// the other mode, so the layer it turns on isn't followed: the page's mode picker chooses.
    @MainActor
    func testStockKeymapNamesOnlyTheChosenModesButtons() async throws {
        let session = try await startSession()
        let rightHanded = sources(session, mode: Self.rightHanded)
        XCTAssertEqual(rightHanded.buttons(forMouseButton: 1), ["Lower left"])
        XCTAssertEqual(rightHanded.buttons(forMouseButton: 6), [])
        XCTAssertEqual(rightHanded.sources(for: key(0x4F, .control)), ["Gesture with Left wheel (press)"])
        let leftHanded = sources(session, mode: Self.leftHanded)
        XCTAssertEqual(leftHanded.buttons(forMouseButton: 1), ["Lower right"])
        XCTAssertEqual(leftHanded.buttons(forMouseButton: 6), [])
        XCTAssertEqual(leftHanded.sources(for: key(0x4F, .control)), ["Gesture with Right wheel (press)"])
    }

    /// While the write-in-progress marker is set, the firmware plays no macro
    /// (`dynamic_keymap_macro_send`).
    @MainActor
    func testMacrosAreLeftOutWhileASaveIsInterrupted() async throws {
        let macro = try qmk.evaluate("QK_MACRO_0")
        let session = try await startSession { firmware in
            await firmware.storeKeycode(macro, layer: 0, row: 0, column: Self.topRight)
            await firmware.storeMacroBytes(Array("hi".utf8) + [0x00])
            await firmware.storeMacroBytes([0xFF], at: Self.lastMacroByte)
        }
        XCTAssertTrue(session.macroWriteWasInterrupted)
        XCTAssertEqual(sources(session).sources(for: key(0x0C)), [])
    }

    /// A save fails at its first write, and reading the macros back fails too, so Plooperator's
    /// copy may not match the trackball. The page names macros again once a reload shows what
    /// the trackball holds.
    @MainActor
    func testMacrosAreLeftOutWhileTheCopyMayBeOutOfDate() async throws {
        let firmware = try await firmwarePlayingHiOnTopRight()
        let session = await startSession(on: firmware)
        XCTAssertEqual(sources(session).sources(for: key(0x0C)), ["Macro 0 on Top right"])
        await firmware.injectFault(.requestLost, command: 0x0F) // the save fails at its first write
        await firmware.injectFault(.requestLost, command: 0x0E) // and reading the macros back fails

        let written = await session.writeMacros(Self.otherMacros)

        XCTAssertFalse(written)
        XCTAssertTrue(session.macrosMayBeStale)
        XCTAssertEqual(sources(session).sources(for: key(0x0C)), [])
        await session.reload()
        XCTAssertEqual(sources(session).sources(for: key(0x0C)), ["Macro 0 on Top right"])
    }

    /// A save sets the write-in-progress marker, then its next write, the write that would put
    /// the old macros back, and reading them back are all lost. The trackball then plays no
    /// macro, while Plooperator's copy still has the old macros and no marker.
    @MainActor
    func testMacrosAreLeftOutWhileTheTrackballMayHoldAnInterruptedSave() async throws {
        let firmware = try await firmwarePlayingHiOnTopRight()
        let session = await startSession(on: firmware)
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 1, count: 2)
        await firmware.injectFault(.requestLost, command: 0x0E)

        let written = await session.writeMacros(Self.otherMacros)

        XCTAssertFalse(written)
        let lastByte = await firmware.macroBuffer[Self.lastMacroByte]
        XCTAssertEqual(lastByte, 0xFF, "the trackball plays no macro")
        XCTAssertFalse(session.macroWriteWasInterrupted, "the copy doesn't show the marker")
        XCTAssertEqual(sources(session).sources(for: key(0x0C)), [])
    }

    /// Column 2 of a 1×3 matrix holds TG(1), and column 1 sends C only on layer 1. Where the
    /// definition's layout has no key at column 2, no button turns layer 1 on, so column 1 isn't
    /// named for C. The layer warnings still press every matrix position (`LayerAnalysis`).
    @MainActor
    func testKeycodeWhereTheLayoutHasNoKeyTurnsNoLayerOn() async throws {
        let keymap = try ["KC_A", "KC_B", "TG(1)", "_______", "KC_C", "_______"].map(qmk.evaluate)
        for (columns, found) in [([0, 1], [String]()), ([0, 1, 2], ["Key 0,1 on layer 1"])] {
            let profile = try Self.profile(withKeysAtColumns: columns)
            let firmware = FakeVIAFirmware(layerCount: 2, rows: 1, columns: 3, keymap: keymap)
            let session = await startSession(on: firmware, profile: profile)
            let page = TestPadSources(session: session, mode: profile.startStates[0])
            XCTAssertEqual(page.sources(for: key(0x06)), found, "keys at columns \(columns)")
            XCTAssertEqual(session.layerWarnings, [], "keys at columns \(columns)")
        }
    }

    /// The Keys panel's tip, which is also its accessibility hint, says which buttons aren't
    /// listed. Buttons pressed together are listed when one holds a layer on for the other
    /// (`testButtonOnALayerYouSwitchToIsNamedWithTheLayer`), but a modifier on one button and a
    /// key on another aren't combined (`testButtonOnALayerHeldWithModifiersIsLeftOut`).
    @MainActor
    func testKeysPanelTipLeavesOutOnlyShortcutsMadeOnTwoButtons() {
        XCTAssertFalse(TestKeyPanel.info.contains("pressed together"), TestKeyPanel.info)
        XCTAssertTrue(TestKeyPanel.info.contains("A modifier on one button and a key on another, such as Command and C, aren't listed for the shortcut they make together."),
                      TestKeyPanel.info)
    }

    // MARK: What keycodes and macros send

    /// Macro steps as the firmware runs them (`send_string.c`, `action.c`), and their keys as the
    /// pad logs them (`ButtonTester`).
    func testMacroOutputFollowsTheFirmwareAndThePad() {
        func output(_ steps: MacroStep...) -> Output {
            TestPadSources.output(of: Macro(steps: steps))
        }
        // send_string's U.S. table types H and ! as shifted KC_H and KC_1.
        XCTAssertEqual(output(.text("Hi!")), Output(keys: [key(0x0B, .shift), key(0x0C), key(0x1E, .shift)]))
        // A modifier key goes down and up with nothing in between, so the pad logs it on its own.
        XCTAssertEqual(output(.tap([], 0xE3)), Output(keys: [key(0xE3)]))
        XCTAssertEqual(output(.press(0xE1), .delay(100), .release(0xE1)), Output(keys: [key(0xE1)]))
        // Keys tapped while ⌘ is held carry it, and ⌘ doesn't show up on its own.
        XCTAssertEqual(output(.press(0xE3), .tap([], 0x06), .tap([], 0x19), .release(0xE3)),
                       Output(keys: [key(0x06, .command), key(0x19, .command)]))
        // ⇧ goes down while ⌘ is held, so neither shows up on its own.
        XCTAssertEqual(output(.press(0xE3), .press(0xE1), .release(0xE1), .release(0xE3)), Output())
        XCTAssertEqual(output(.tap(.command, 0xD1)), Output(mouseButtons: [1]))
        // A pointer key only moves the pointer.
        XCTAssertEqual(output(.tap([], 0xCD)), Output())
        // A control character the firmware's table has no key for sends nothing (KC_NO), so ⇧ is
        // still pressed and let go on its own.
        XCTAssertEqual(output(.press(0xE1), .rawCharacter(0x02), .release(0xE1)), Output(keys: [key(0xE1)]))
        // For a byte from 0x80 up, send_char_with_delay reads past the end of its tables, so what
        // it sends isn't known and nothing is named for it. It may press and let go of Left Shift,
        // Right Alt or another modifier key, letting go of one a step holds, so if one is held,
        // nothing after it is named either.
        XCTAssertEqual(output(.rawCharacter(0x80)), Output())
        XCTAssertEqual(output(.press(0xE3), .rawCharacter(0x80), .tap([], 0x06), .release(0xE3)), Output())
        XCTAssertEqual(output(.press(0xE1), .rawCharacter(0xC3), .release(0xE1)), Output(),
                       "a key may come in between, so ⇧ may not show up on its own")
        XCTAssertEqual(output(.rawCharacter(0xC3), .text("a")), Output(keys: [key(0x04)]),
                       "with nothing held, what comes after still counts")

        // send_char presses Left Shift for B and lets go of it afterwards, though a step holds it.
        XCTAssertEqual(output(.press(0xE1), .text("aBc"), .release(0xE1)),
                       Output(keys: [key(0x04, .shift), key(0x05, .shift), key(0x06)]))
        // Right Shift isn't the one send_char lets go of.
        XCTAssertEqual(output(.press(0xE5), .text("Bc"), .release(0xE5)),
                       Output(keys: [key(0x05, .shift), key(0x06, .shift)]))
        // A tap lets go of its own modifier keys, even one a step holds.
        XCTAssertEqual(output(.press(0xE3), .tap(.command, 0x06), .tap([], 0x19), .release(0xE3)),
                       Output(keys: [key(0x06, .command), key(0x19)]))
        // Letting go of Left Shift leaves Right Shift down.
        XCTAssertEqual(output(.press(0xE1), .press(0xE5), .release(0xE1), .tap([], 0x04), .release(0xE5)),
                       Output(keys: [key(0x04, .shift)]))
    }

    func testKeycodeOutput() throws {
        func output(_ keycode: String) throws -> Output {
            try TestPadSources.output(of: KeyAction(rawValue: qmk.evaluate(keycode)))
        }
        XCTAssertEqual(try output("MT(MOD_LCTL, KC_A)"), Output(keys: [key(0x04), key(0xE0)]))
        // Two modifier keys never show up on their own.
        XCTAssertEqual(try output("MT(MOD_LCTL | MOD_LSFT, KC_A)"), Output(keys: [key(0x04)]))
        XCTAssertEqual(try output("LM(2, MOD_RGUI)"), Output(keys: [key(0xE7)]))
        XCTAssertEqual(try output("LT(3, KC_ESCAPE)"), Output(keys: [key(0x29)]))
        XCTAssertEqual(try output("LGUI(MS_BTN1)"), Output(mouseButtons: [1]))
        // Pointer, layer and macro keys send no key or click themselves. What a macro sends is looked
        // up by its number.
        for keycode in ["MS_UP", "TG(2)", "QK_MACRO_0"] {
            XCTAssertEqual(try output(keycode), Output(), keycode)
        }
    }

    // MARK: Helpers

    /// What the Test Buttons page builds for `session` in `mode`.
    @MainActor
    private func sources(_ session: DeviceSession, mode: StartState = DeviceProfile.aplus.startStates[0]) -> TestPadSources {
        TestPadSources(session: session, mode: mode)
    }

    private func key(_ usage: UInt8, _ modifiers: ModifierMask = []) -> TestPadEvent.Key {
        TestPadEvent.Key(modifiers: modifiers, usage: usage)
    }

    /// A session on a stock A+ fake, started. `prepare` changes what the fake stores first.
    @MainActor
    private func startSession(
        file: StaticString = #filePath, line: UInt = #line,
        _ prepare: @MainActor (FakeVIAFirmware) async throws -> Void = { _ in }
    ) async throws -> DeviceSession {
        let firmware = try FakeVIAFirmware.aplus()
        try await prepare(firmware)
        return await startSession(on: firmware, file: file, line: line)
    }

    /// A session on `firmware`, read with `profile`, started.
    @MainActor
    private func startSession(on firmware: FakeVIAFirmware, profile: DeviceProfile = .aplus,
                              file: StaticString = #filePath, line: UInt = #line) async -> DeviceSession {
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.deviceInfo, profile: profile, connection: connection)
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return session
    }

    /// A stock A+ fake whose Top right plays macro 0, which types "hi".
    @MainActor
    private func firmwarePlayingHiOnTopRight() async throws -> FakeVIAFirmware {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.storeKeycode(try qmk.evaluate("QK_MACRO_0"), layer: 0, row: 0, column: Self.topRight)
        await firmware.storeMacroBytes(Array("hi".utf8) + [0x00])
        return firmware
    }

    /// Macros a test saves in place of the ones on the trackball.
    private static let otherMacros = [Macro(steps: [.text("x")])]

    /// A device with a 1×3 matrix whose VIA definition has keys only at `columns` of row 0.
    private static func profile(withKeysAtColumns columns: [Int]) throws -> DeviceProfile {
        let keys = columns.map { "\"0,\($0)\"" }.joined(separator: ", ")
        let definition = """
            {"name": "Test", "vendorId": "0xFEED", "productId": "0x0001",
             "matrix": {"rows": 1, "cols": 3}, "layouts": {"keymap": [[\(keys)]]}}
            """
        return try VIADefinitionParser.profile(fromJSON: Data(definition.utf8))
    }
}
