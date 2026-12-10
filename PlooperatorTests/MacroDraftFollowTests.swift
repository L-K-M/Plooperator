import XCTest
@testable import Plooperator

/// A macro draft follows the trackball's macros until you change it (`MacroDraft.isUnedited`).
/// Macros another app saved can hold steps the editor marks with an error: a tap, press or
/// release of a key macros can't press. A draft with such a step used to count as edited from
/// the moment it was loaded, so it stopped following the trackball: after an undo, a restore, a
/// reload or another app's change the Macros page kept showing the old macros, and quitting or
/// unplugging the trackball called them unsaved changes.
@MainActor
final class MacroDraftFollowTests: XCTestCase {
    /// Macros another app saved: macro 0 taps key 0x03, which macros can't press, then types "ok".
    private static let fromAnotherApp: [UInt8] = [0x01, 0x01, 0x03] + Array("ok".utf8) + [0x00]
    /// The same after another app added macro 1, which types "bye".
    private static let changedByAnotherApp: [UInt8] = fromAnotherApp + Array("bye".utf8) + [0x00]

    private static let info = HIDDeviceInfo(
        id: 0x1_0000_0A2B, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
        versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
        serialNumber: nil, locationID: nil, transport: "USB")

    /// U.S. English, built by hand: every printable ASCII character on the key the firmware
    /// presses for it.
    private static let us: KeyboardLayoutMap = {
        var characters: [LayoutKeyStroke: String] = [:]
        for byte in UInt8(0x20)...0x7E {
            let character = Character(UnicodeScalar(byte))
            if let stroke = KeyboardLayoutText.firmwareStroke(for: character) {
                characters[stroke] = String(character)
            }
        }
        return KeyboardLayoutMap(identifier: "test.us", name: "U.S.", characters: characters)
    }()

    // MARK: Which loaded steps have errors

    /// Everything a macro's bytes can load as, with and without a keyboard layout that reads key
    /// presses as text: only a tap, press or release of a key macros can't press
    /// (`MacroCodec.isMacroKey`: 0x01–0x03, 0xC3–0xCC and 0xE8 up) has an error, alone or in a
    /// shortcut. Text read as key presses never has one. Loaded, none of them is an edit.
    func testOnlyKeysMacrosCantPressLoadWithAnError() throws {
        let typingOK = try MacroCodec.encode(Macro(steps: KeyboardLayoutText.convert("ok", for: Self.us).steps))
        let shift: UInt8 = 0xE1
        for layout in [nil, Self.us] {
            for key in UInt8(1)...0xFF {
                let commands: [(name: String, bytes: [UInt8])] = [
                    ("tap", [0x01, 0x01, key]),
                    ("press", [0x01, 0x02, key]),
                    ("release", [0x01, 0x03, key]),
                    // Loads as one Press Shortcut step, ⇧ and the key, unless the key is a modifier.
                    ("⇧ tap", [0x01, 0x02, shift, 0x01, 0x01, key, 0x01, 0x03, shift]),
                ]
                for command in commands {
                    let draft = Self.loadedDraft(typingOK + command.bytes + [0x00], layout: layout)
                    let what = "\(command.name) of key \(String(format: "0x%02X", key)) with \(layout?.name ?? "no layout")"
                    XCTAssertEqual(draft.hasErrors, !MacroCodec.isMacroKey(key), what)
                    XCTAssertTrue(draft.isUnedited, what)
                }
            }
            // 0x00 ends a macro and 0x01 starts a command. Every other byte is a character: text,
            // or a character code the trackball has no key for.
            for byte in UInt8(2)...0xFF {
                let draft = Self.loadedDraft([byte, 0x00], layout: layout)
                let what = "character \(String(format: "0x%02X", byte)) with \(layout?.name ?? "no layout")"
                XCTAssertFalse(draft.hasErrors, what)
                XCTAssertTrue(draft.isUnedited, what)
            }
            // Waits, the longest one cut to `MacroCodec.maximumDelay`.
            let waits = Self.loadedDraft(Array("\u{01}\u{04}100|\u{01}\u{04}99999999999|\u{01}\u{04}|".utf8) + [0x00],
                                         layout: layout)
            XCTAssertEqual(waits.macros[0].map(\.content), [.delay(100), .delay(MacroCodec.maximumDelay), .delay(0)])
            XCTAssertFalse(waits.hasErrors)
            XCTAssertTrue(waits.isUnedited)
        }

        // With a layout, the taps that type "ok" load as one text step, and the key after them as
        // a step of its own.
        let withLayout = Self.loadedDraft(typingOK + [0x01, 0x01, 0x03, 0x00], layout: Self.us)
        let contents = withLayout.macros[0].map(\.content)
        guard case .keyText(let keyText) = contents.first else { return XCTFail("\(contents)") }
        XCTAssertEqual(keyText.text, "ok")
        XCTAssertEqual(Array(contents.dropFirst()), [.shortcut([], 0x03)])
    }

    /// Text read from the trackball as key presses for the Mac's layout never loads with an
    /// error: a layout read from macOS types only with keys `MacKeyMapping` knows, and macros
    /// can press every one of them.
    func testLayoutsFromMacOSTypeOnlyWithKeysMacrosCanPress() {
        let usages = (UInt16(0)..<128).compactMap { MacKeyMapping.hidUsage(forVirtualKey: $0) }
        XCTAssertFalse(usages.isEmpty)
        XCTAssertEqual(usages.filter { !MacroCodec.isMacroKey($0) }, [])
    }

    // MARK: Following the trackball

    func testADraftLoadedWithAnErrorFollowsTheTrackball() {
        let before = MacroCodec.decode(Self.fromAnotherApp, count: 2)
        let after = MacroCodec.decode(Self.changedByAnotherApp, count: 2)
        for layout in [nil, Self.us] {
            let draft = Self.loadedDraft(Self.fromAnotherApp, layout: layout)
            XCTAssertTrue(draft.hasErrors, "macros can't press key 0x03")
            XCTAssertTrue(draft.isUnedited)

            draft.sync(with: after)
            XCTAssertEqual(draft.savedMacros, after, "the draft shows the trackball's new macros")
            XCTAssertFalse(draft.hasChanges(comparedTo: after))

            draft.sync(with: before) // An Undo, say.
            XCTAssertEqual(draft.savedMacros, before)
        }
    }

    func testEditingADraftLoadedWithAnErrorStopsItFollowing() throws {
        let before = MacroCodec.decode(Self.fromAnotherApp, count: 2)
        let after = MacroCodec.decode(Self.changedByAnotherApp, count: 2)

        let added = Self.loadedDraft(Self.fromAnotherApp)
        added.macros[1].append(MacroDraftStep(.text("hi")))
        XCTAssertFalse(added.isUnedited)
        added.sync(with: after)
        XCTAssertEqual(added.savedMacros, [before[0], Macro(steps: [.text("hi")])], "the edit is kept")
        XCTAssertTrue(added.hasChanges(comparedTo: after))

        // The step with the error, changed but still with an error.
        let changed = Self.loadedDraft(Self.fromAnotherApp)
        let id = try XCTUnwrap(changed.macros[0].first?.id)
        changed.macros[0][0].content = .shortcut(.command, 0x03)
        XCTAssertNotNil(changed.statuses(inMacro: 0)[id]?.error, "macros still can't press key 0x03")
        XCTAssertFalse(changed.isUnedited)
        // Put back as it was loaded, the step is no edit.
        changed.macros[0][0].content = .shortcut([], 0x03)
        XCTAssertTrue(changed.isUnedited)
        changed.macros[0][0].content = .shortcut(.command, 0x03)
        changed.sync(with: after)
        XCTAssertEqual(changed.macros[0].first?.content, .shortcut(.command, 0x03), "the edit is kept")
        XCTAssertEqual(changed.macros[1], [], "and the trackball's new macro 1 isn't loaded over it")
    }

    /// Steps you add that have an error still count as edits, even when they store nothing.
    func testStepsYouAddWithAnErrorStillCount() {
        let before = MacroCodec.decode(Self.fromAnotherApp, count: 2)
        let after = MacroCodec.decode(Self.changedByAnotherApp, count: 2)

        let untypeable = MacroKeyText(text: "€", layoutID: "test", layoutName: "Test", strokes: [], untypeable: ["€"])
        let text = Self.loadedDraft(Self.fromAnotherApp)
        text.macros[1].append(MacroDraftStep(.keyText(untypeable)))
        XCTAssertFalse(text.hasChanges(comparedTo: before), "the step stores nothing")
        XCTAssertFalse(text.isUnedited)
        text.sync(with: after)
        XCTAssertEqual(text.macros[1].map(\.content), [.keyText(untypeable)], "the edit is kept")

        let shortcut = Self.loadedDraft(Self.fromAnotherApp)
        shortcut.addStep(.shortcut, toMacro: 1, after: nil) // No shortcut recorded yet.
        XCTAssertFalse(shortcut.isUnedited)
        shortcut.sync(with: after)
        XCTAssertEqual(shortcut.macros[1].map(\.content), [.shortcut([], 0)], "the edit is kept")
    }

    /// Revert shows the macros on the trackball again. A step loaded with an error would come
    /// back as it is, so on its own it leaves nothing to revert, while a step you added with an
    /// error goes, even one that stores nothing.
    func testRevertIsOfferedOnlyForYourChanges() {
        let device = MacroCodec.decode(Self.fromAnotherApp, count: 2)
        let draft = Self.loadedDraft(Self.fromAnotherApp)
        XCTAssertTrue(draft.hasErrors, "the loaded tap of key 0x03 has an error")
        XCTAssertFalse(draft.canRevert(to: device), "reverting would load the same steps")

        let untypeable = MacroKeyText(text: "€", layoutID: "test", layoutName: "Test", strokes: [], untypeable: ["€"])
        draft.macros[1].append(MacroDraftStep(.keyText(untypeable)))
        XCTAssertFalse(draft.hasChanges(comparedTo: device), "the step stores nothing")
        XCTAssertTrue(draft.canRevert(to: device), "the step you added goes")

        draft.revert(to: device)
        XCTAssertFalse(draft.canRevert(to: device))
        XCTAssertFalse(draft.macros[0].isEmpty)
        draft.macros[0].removeFirst()
        XCTAssertTrue(draft.canRevert(to: device), "the loaded step you removed comes back")
    }

    /// An unedited draft is loaded again for a new keyboard layout, so key presses read as text
    /// with it.
    func testALayoutChangeReloadsADraftLoadedWithAnError() {
        let device = [Macro(steps: KeyboardLayoutText.convert("hello", for: Self.us).steps + [.tap([], 0x03)]), Macro()]
        let draft = MacroDraft()
        draft.setLayout(nil, device: device)
        draft.sync(with: device)
        XCTAssertEqual(draft.macros[0].count, 6, "without a layout, each key press is a step of its own")

        draft.setLayout(Self.us, device: device)

        let contents = draft.macros[0].map(\.content)
        guard case .keyText(let keyText) = contents.first else { return XCTFail("not loaded again: \(contents)") }
        XCTAssertEqual(keyText.text, "hello")
        XCTAssertEqual(Array(contents.dropFirst()), [.shortcut([], 0x03)])
    }

    /// `MacroDraftStore` keeps drafts of unplugged trackballs only if they have edits.
    func testTheStoreLetsGoOfADraftLoadedWithAnError() {
        let store = MacroDraftStore()
        let draft = store.draft(for: 0, present: [0, 1])
        draft.sync(with: MacroCodec.decode(Self.fromAnotherApp, count: 2))
        _ = store.draft(for: 1, present: [0, 1])
        // Trackball 0 is unplugged while the page shows trackball 1.
        _ = store.draft(for: 1, present: [1])
        XCTAssertNil(store.drafts[0])
    }

    // MARK: Quitting and unplugging

    func testQuittingDoesntAskAboutMacrosLoadedWithAnError() async throws {
        let (session, firmware, connection) = try await startSession(storing: Self.fromAnotherApp)
        let draft = MacroDraft()
        draft.sync(with: session.macros) // The Macros page appears.
        XCTAssertTrue(draft.hasErrors)
        XCTAssertTrue(review(draft, session: session).items.isEmpty)

        // Another app changes the macros, and Reload from Trackball reads them while the Macros
        // page shows.
        await firmware.storeMacroBytes(Self.changedByAnotherApp)
        await session.reload()
        draft.sync(with: session.macros)
        XCTAssertEqual(draft.savedMacros, session.macros, "the Macros page shows the new macros")
        XCTAssertTrue(review(draft, session: session).items.isEmpty)

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }
        XCTAssertTrue(review(draft, session: session, present: []).items.isEmpty, "nor once it is unplugged")
    }

    /// Once you change such a draft, quitting asks about it. The step loaded with the error keeps
    /// the macros from being saved.
    func testQuittingAsksAboutEditsToMacrosLoadedWithAnError() async throws {
        let (session, _, _) = try await startSession(storing: Self.fromAnotherApp)
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        draft.macros[1].append(MacroDraftStep(.text("hi")))

        XCTAssertEqual(review(draft, session: session).items.map(\.saving), [.hasErrors])
    }

    /// The trackball was flashed with firmware for 8 macros while Plooperator kept an unedited
    /// draft of 16.
    func testQuittingDoesntAskAboutADraftLoadedWithAnErrorForAnotherMacroCount() async throws {
        let firmware = FakeVIAFirmware(layerCount: APlusSourceFixtures.layerCount, rows: APlusSourceFixtures.rows,
                                       columns: APlusSourceFixtures.columns,
                                       keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder(), macroCount: 8)
        let (session, _, _) = try await startSession(firmware, storing: Self.fromAnotherApp)
        let draft = MacroDraft()
        draft.sync(with: MacroCodec.decode(Self.fromAnotherApp, count: 16))
        XCTAssertTrue(draft.hasErrors)

        XCTAssertTrue(review(draft, session: session).items.isEmpty)
    }

    func testTheDisconnectNoticeDoesntCallMacrosLoadedWithAnErrorUnsaved() async throws {
        let (session, firmware, connection) = try await startSession(storing: Self.fromAnotherApp)
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        await firmware.storeMacroBytes(Self.changedByAnotherApp)
        await session.reload()
        draft.sync(with: session.macros)

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        XCTAssertFalse(draft.hasUnsavedEdits(comparedTo: session.macros))
        XCTAssertEqual(DisconnectNotice(session: session, draft: draft).message,
                       "Plug the trackball back in to continue. Your buttons and macros are saved on it, just as Plooperator shows them.")
    }

    // MARK: Helpers

    /// A draft that has loaded what a trackball with `bytes` in its macro buffer holds, with
    /// `layout` as the Mac's keyboard layout.
    private static func loadedDraft(_ bytes: [UInt8], count: Int = 2, layout: KeyboardLayoutMap? = nil) -> MacroDraft {
        let device = MacroCodec.decode(bytes, count: count)
        let draft = MacroDraft()
        draft.setLayout(layout, device: device)
        draft.sync(with: device)
        return draft
    }

    /// A session on `firmware` (a stock A+ fake by default) whose macro buffer starts with `bytes`.
    private func startSession(_ firmware: FakeVIAFirmware? = nil, storing bytes: [UInt8],
                              file: StaticString = #filePath, line: UInt = #line)
        async throws -> (DeviceSession, FakeVIAFirmware, FakeDeviceConnection) {
        let firmware = try firmware ?? FakeVIAFirmware.aplus()
        await firmware.storeMacroBytes(bytes)
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.info, profile: .aplus, connection: connection)
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return (session, firmware, connection)
    }

    /// What quitting asks about `draft`, the draft of trackball 0, while Plooperator has
    /// `session` open for it.
    private func review(_ draft: MacroDraft, session: DeviceSession, present: Set<Int> = [0]) -> QuitReview {
        QuitReview(drafts: [0: draft], connected: (session: session, identity: 0), present: present) { _ in
            "Ploopy A+ Trackball"
        }
    }

    private func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                return XCTFail("Timed out waiting until \(what).", file: file, line: line)
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }
}
