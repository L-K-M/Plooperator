import AppKit
import XCTest
@testable import Plooperator

/// `QuitReview` with sessions on `FakeVIAFirmware`: which macro drafts Plooperator asks about
/// before quitting, what each question offers, and what the answers leave on the trackball.
/// Expected macro bytes follow QMK's format: characters as ASCII, each macro ended by 0x00.
@MainActor
final class QuitReviewTests: XCTestCase {
    private static let info = HIDDeviceInfo(
        id: 0x1_0000_0A2B, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
        versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
        serialNumber: nil, locationID: nil, transport: "USB")

    /// Identities of the trackball Plooperator is connected to, another plugged-in one, and an
    /// unplugged one.
    private let connected = 0
    private let pluggedIn = 1
    private let unplugged = 2
    /// The stock A+ reports 16 macros; none is stored yet.
    private let noMacros = Array(repeating: Macro(), count: 16)
    /// The macro buffer once the first macro types "hi": h, i, the terminator, then zeros.
    private let hiBuffer: [UInt8] = [0x68, 0x69] + Array(repeating: 0, count: 3905)

    // MARK: What counts as unsaved

    func testADraftThatStoresWhatTheTrackballHoldsIsntAskedAbout() async throws {
        let (session, _, _) = try await startSession()
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        draft.macros[1].append(MacroDraftStep(.text(""))) // An empty step stores nothing.

        var review = makeReview([connected: draft], session: session)

        XCTAssertTrue(review.items.isEmpty)
        XCTAssertEqual(label(review.start()), "quit")
    }

    func testAnEditedDraftIsAskedAboutWithSave() async throws {
        let (session, _, _) = try await startSession()
        var review = makeReview([connected: editedDraft(of: session.macros)], session: session)

        XCTAssertEqual(label(review.start()), "ask Ploopy A+ Trackball: possible")
        let prompt = QuitReview.Prompt(.unsaved(review.items[0]))
        XCTAssertEqual(prompt.message, "Do you want to save your macro changes to “Ploopy A+ Trackball”?")
        XCTAssertEqual(prompt.information, "Your changes will be lost if you don't save them.")
        XCTAssertEqual(prompt.buttons.map(\.title), ["Save", "Cancel", "Don't Save"])
        XCTAssertEqual(prompt.buttons.map(\.answer), [.save, .cancel, .discard])
        XCTAssertEqual(prompt.buttons.map(\.isDestructive), [false, false, false])
    }

    /// Text made only of characters the layout has no keys for stores nothing: the trackball
    /// would hold the same bytes after a save, so quitting loses nothing it could play.
    func testADraftWhoseOnlyEditStoresNothingIsntAskedAbout() async throws {
        let (session, _, _) = try await startSession()
        let untypeable = MacroKeyText(text: "€", layoutID: "test", layoutName: "Test", strokes: [], untypeable: ["€"])
        let draft = editedDraft(of: session.macros, adding: .keyText(untypeable))
        XCTAssertTrue(draft.hasErrors)
        let away = editedDraft(of: noMacros, adding: .keyText(untypeable))

        let review = makeReview([connected: draft, unplugged: away], session: session)

        XCTAssertTrue(review.items.isEmpty)
    }

    /// A shortcut step without a key changes what would be stored, but has an error, so there
    /// is nothing to save until it is fixed.
    func testADraftWithErrorsIsAskedAboutWithoutSave() async throws {
        let (session, firmware, _) = try await startSession()
        let draft = editedDraft(of: session.macros, adding: .shortcut([], 0))
        let review = makeReview([connected: draft], session: session)

        XCTAssertEqual(review.items.map(\.saving), [.hasErrors])
        let prompt = QuitReview.Prompt(.unsaved(review.items[0]))
        XCTAssertEqual(prompt.message, "Your macro changes for “Ploopy A+ Trackball” can't be saved because some steps have errors.")
        XCTAssertEqual(prompt.information, "To keep them, click Cancel, fix the steps marked with errors on the Macros page, and choose Save to Trackball.")
        assertOffersOnlyDiscardOrCancel(prompt)

        // Save isn't offered; an answer that isn't offered keeps Plooperator open.
        let (quits, _) = await run(review, answering: [.save])
        XCTAssertFalse(quits)
        await assertNoMacroWrites(firmware)
    }

    func testAnUnpluggedTrackballsDraftCanOnlyBeDiscarded() async throws {
        var review = makeReview([unplugged: editedDraft(of: noMacros)])

        XCTAssertEqual(label(review.start()), "ask Trackball 2: unplugged")
        let prompt = QuitReview.Prompt(.unsaved(review.items[0]))
        XCTAssertEqual(prompt.message, "Your macro changes for “Trackball 2” can't be saved because the trackball is unplugged.")
        XCTAssertEqual(prompt.information, "To keep them, click Cancel, plug it back in, and choose Save to Trackball on the Macros page.")
        assertOffersOnlyDiscardOrCancel(prompt)
    }

    func testATrackballPlooperatorIsntConnectedToCanOnlyBeDiscarded() async throws {
        let (session, _, _) = try await startSession()
        let review = makeReview([pluggedIn: editedDraft(of: noMacros)], session: session)

        XCTAssertEqual(review.items.map(\.saving), [.notConnected])
        let prompt = QuitReview.Prompt(.unsaved(review.items[0]))
        XCTAssertEqual(prompt.message, "Your macro changes for “Trackball 1” can't be saved because Plooperator isn't connected to the trackball.")
        XCTAssertEqual(prompt.information, "To keep them, click Cancel, connect to it, and choose Save to Trackball on the Macros page.")
        assertOffersOnlyDiscardOrCancel(prompt)
    }

    func testOpeningMacrosAfterAFirmwareChangeKeepsTheDraftUntilReverted() async throws {
        let (session, _, _) = try await startSession(try aplusFirmware(macroCount: 8))
        let draft = editedDraft(of: noMacros)
        let steps = draft.macros

        draft.sync(with: session.macros)
        draft.sync(with: session.macros)
        XCTAssertEqual(draft.macros, steps)
        XCTAssertEqual(makeReview([connected: draft], session: session).items.map(\.saving),
                       [.otherMacroCount(draft: 16, trackball: 8)])
        XCTAssertTrue(draft.canRevert(to: session.macros))

        XCTAssertNil(draft.macrosToSave(on: session.macros))
        draft.sync(with: noMacros)
        XCTAssertEqual(draft.macros, steps)
        XCTAssertNotNil(draft.macrosToSave(on: noMacros))
        draft.revert(to: session.macros)
        XCTAssertEqual(draft.macros.count, 8)
        XCTAssertTrue(draft.isUnedited)
        draft.sync(with: noMacros)
        XCTAssertEqual(draft.macros.count, 16)
    }

    /// The trackball was flashed with firmware for 8 macros while Plooperator kept a draft of 16:
    /// the review keeps the edits and doesn't offer to save them.
    func testAnEditedDraftForAnotherMacroCountIsKeptAndCantBeSaved() async throws {
        let firmware = try aplusFirmware(macroCount: 8)
        let (session, _, _) = try await startSession(firmware)
        let draft = editedDraft(of: noMacros)

        let review = makeReview([connected: draft], session: session)

        XCTAssertEqual(review.items.map(\.saving), [.otherMacroCount(draft: 16, trackball: 8)])
        XCTAssertEqual(draft.macros.count, 16)
        XCTAssertTrue(draft.hasChanges(comparedTo: noMacros))
        let prompt = QuitReview.Prompt(.unsaved(review.items[0]))
        XCTAssertEqual(prompt.message, "Your macro changes for “Ploopy A+ Trackball” can't be saved because the trackball's firmware now has 8 macros instead of 16.")
        XCTAssertEqual(prompt.information, "To keep them, click Cancel, then use firmware with 16 macros to save your changes.")
        assertOffersOnlyDiscardOrCancel(prompt)
    }

    func testFirmwareWithoutMacrosKeepsAnEditedDraftAndCancelKeepsPlooperatorOpen() async throws {
        let firmware = try aplusFirmware(macroCount: 0)
        let (session, _, _) = try await startSession(firmware)
        let draft = editedDraft(of: noMacros)

        let (quits, asked) = await run(makeReview([connected: draft], session: session), answering: [.cancel])

        XCTAssertFalse(quits)
        XCTAssertEqual(asked.map(\.message), ["Your macro changes for “Ploopy A+ Trackball” can't be saved because the trackball's firmware has no macros now."])
        XCTAssertTrue(draft.hasChanges(comparedTo: noMacros))
        await assertNoMacroWrites(firmware)
    }

    func testAnUneditedDraftForAnotherMacroCountIsntAskedAbout() async throws {
        let (session, _, _) = try await startSession(try aplusFirmware(macroCount: 8))
        let draft = MacroDraft()
        draft.sync(with: noMacros)

        XCTAssertTrue(makeReview([connected: draft], session: session).items.isEmpty)
    }

    /// A session that has lost its trackball can't save: the draft counts as unplugged, or, once
    /// the trackball is back and Plooperator is reconnecting, as not connected.
    func testASessionThatLostItsTrackballCantSave() async throws {
        let (session, _, connection) = try await startSession()
        let draft = editedDraft(of: session.macros)
        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        XCTAssertEqual(makeReview([connected: draft], session: session, present: [pluggedIn]).items.map(\.saving), [.unplugged])
        XCTAssertEqual(makeReview([connected: draft], session: session, present: [connected]).items.map(\.saving), [.notConnected])
    }

    /// The Macros page brings an unedited draft up to date when it appears; on another page it
    /// may still show macros from before an undo or a restore. Quitting doesn't take that for an
    /// edit.
    func testAnUneditedDraftFollowsTheTrackballsMacros() async throws {
        let (session, _, _) = try await startSession()
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        let written = await session.writeMacros([Macro(steps: [.text("bye")])])
        XCTAssertTrue(written)

        let review = makeReview([connected: draft], session: session)

        XCTAssertTrue(review.items.isEmpty)
        XCTAssertEqual(draft.savedMacros, session.macros)
    }

    func testEditsTheTrackballAlreadyHoldsArentAskedAbout() async throws {
        let (session, _, _) = try await startSession()
        let draft = editedDraft(of: session.macros)
        let written = await session.writeMacros([Macro(steps: [.text("hi")])])
        XCTAssertTrue(written)

        XCTAssertTrue(makeReview([connected: draft], session: session).items.isEmpty)
    }

    /// Drafts of trackballs Plooperator isn't connected to are compared with what the trackball
    /// held when Plooperator last read it.
    func testAnotherTrackballsDraftIsComparedWithWhatItLastHeld() {
        let draft = MacroDraft()
        draft.sync(with: [Macro(steps: [.text("hi")])] + noMacros.dropFirst())

        XCTAssertTrue(makeReview([unplugged: draft]).items.isEmpty)
        draft.macros[0] = []
        XCTAssertEqual(makeReview([unplugged: draft]).items.map(\.saving), [.unplugged])
    }

    func testTheConnectedTrackballComesFirst() async throws {
        let (session, _, _) = try await startSession()
        let drafts = [unplugged: editedDraft(of: noMacros), pluggedIn: editedDraft(of: noMacros),
                      connected: editedDraft(of: session.macros)]

        let review = makeReview(drafts, session: session)

        XCTAssertEqual(review.items.map(\.identity), [connected, pluggedIn, unplugged])
    }

    // MARK: Answers

    func testSaveWritesTheDraftAndQuits() async throws {
        let (session, firmware, _) = try await startSession()
        let draft = editedDraft(of: session.macros)

        let (quits, asked) = await run(makeReview([connected: draft], session: session), answering: [.save])

        XCTAssertTrue(quits)
        XCTAssertEqual(asked.count, 1)
        let buffer = await firmware.macroBuffer
        XCTAssertEqual(buffer, hiBuffer)
        XCTAssertFalse(draft.hasChanges(comparedTo: session.macros))
    }

    func testDontSaveQuitsWithoutWriting() async throws {
        let (session, firmware, _) = try await startSession()

        let (quits, _) = await run(makeReview([connected: editedDraft(of: session.macros)], session: session),
                                   answering: [.discard])

        XCTAssertTrue(quits)
        await assertNoMacroWrites(firmware)
    }

    func testCancelKeepsPlooperatorOpenAndTheDraft() async throws {
        let (session, firmware, _) = try await startSession()
        let draft = editedDraft(of: session.macros)

        let (quits, _) = await run(makeReview([connected: draft], session: session), answering: [.cancel])

        XCTAssertFalse(quits)
        XCTAssertTrue(draft.hasChanges(comparedTo: session.macros))
        await assertNoMacroWrites(firmware)
    }

    func testSeveralTrackballsAreReviewedOneByOne() async throws {
        let (session, firmware, _) = try await startSession()
        let drafts = [connected: editedDraft(of: session.macros), unplugged: editedDraft(of: noMacros)]

        let (quits, asked) = await run(makeReview(drafts, session: session),
                                       answering: [.reviewChanges, .save, .discard])

        XCTAssertTrue(quits)
        XCTAssertEqual(asked.map(\.message), [
            "You have unsaved macro changes for 2 trackballs. Do you want to review them before quitting?",
            "Do you want to save your macro changes to “Ploopy A+ Trackball”?",
            "Your macro changes for “Trackball 2” can't be saved because the trackball is unplugged.",
        ])
        XCTAssertEqual(asked[0].information, "If you don't review your changes, they will all be lost.")
        XCTAssertEqual(asked[0].buttons.map(\.title), ["Review Changes…", "Cancel", "Discard Changes"])
        XCTAssertEqual(asked[0].buttons.map(\.answer), [.reviewChanges, .cancel, .discard])
        XCTAssertEqual(asked[0].buttons.map(\.isDestructive), [false, false, true])
        let buffer = await firmware.macroBuffer
        XCTAssertEqual(buffer, hiBuffer)
    }

    func testDiscardingThemAllQuitsWithoutWriting() async throws {
        let (session, firmware, _) = try await startSession()
        let drafts = [connected: editedDraft(of: session.macros), pluggedIn: editedDraft(of: noMacros)]

        let (quits, asked) = await run(makeReview(drafts, session: session), answering: [.discard])

        XCTAssertTrue(quits)
        XCTAssertEqual(asked.count, 1)
        await assertNoMacroWrites(firmware)
    }

    /// Cancelling partway keeps what was saved before, as cancelling a review of documents does.
    func testCancellingPartwayKeepsWhatWasSaved() async throws {
        let (session, firmware, _) = try await startSession()
        let drafts = [connected: editedDraft(of: session.macros), unplugged: editedDraft(of: noMacros)]

        let (quits, asked) = await run(makeReview(drafts, session: session),
                                       answering: [.reviewChanges, .save, .cancel])

        XCTAssertFalse(quits)
        XCTAssertEqual(asked.count, 3)
        let buffer = await firmware.macroBuffer
        XCTAssertEqual(buffer, hiBuffer)
    }

    // MARK: Saves that don't work

    func testMacrosTooLongForTheTrackballCancelTheQuit() async throws {
        let firmware = try aplusFirmware(macroBufferSize: 2) // "hi" and its end byte need 3.
        let (session, _, _) = try await startSession(firmware)
        let draft = editedDraft(of: session.macros)

        let (quits, asked) = await run(makeReview([connected: draft], session: session), answering: [.save, .ok])

        XCTAssertFalse(quits)
        XCTAssertEqual(asked.count, 2)
        XCTAssertEqual(asked[1].message, "Couldn't Save the Macros to “Ploopy A+ Trackball”")
        XCTAssertEqual(asked[1].information, "The macros need 3 bytes but the trackball only has room for 2. Plooperator didn't quit, so your changes are still there.")
        XCTAssertEqual(asked[1].buttons.map(\.title), ["OK"])
        XCTAssertTrue(draft.hasChanges(comparedTo: session.macros))
        await assertNoMacroWrites(firmware)
    }

    func testFirmwareWithoutRoomForMacrosCancelsTheQuit() async throws {
        let firmware = try aplusFirmware(macroBufferSize: 1)
        let (session, _, _) = try await startSession(firmware)

        let (quits, asked) = await run(makeReview([connected: editedDraft(of: session.macros)], session: session),
                                       answering: [.save, .ok])

        XCTAssertFalse(quits)
        XCTAssertEqual(asked.last?.information, "This firmware doesn't support macros. Plooperator didn't quit, so your changes are still there.")
        await assertNoMacroWrites(firmware)
    }

    func testASaveThatFailsCancelsTheQuit() async throws {
        let (session, firmware, _) = try await startSession()
        await firmware.injectFault(.requestLost, command: 0x0F) // id_dynamic_keymap_macro_set_buffer
        let draft = editedDraft(of: session.macros)

        let (quits, asked) = await run(makeReview([connected: draft], session: session), answering: [.save, .ok])

        XCTAssertFalse(quits)
        let error = try XCTUnwrap(session.lastError)
        XCTAssertEqual(asked.last?.information, "\(error) Plooperator didn't quit, so your changes are still there.")
        XCTAssertTrue(draft.hasChanges(comparedTo: session.macros))
    }

    func testATrackballUnpluggedBeforeTheAnswerCancelsTheQuit() async throws {
        let (session, firmware, connection) = try await startSession()
        var review = makeReview([connected: editedDraft(of: session.macros)], session: session)
        var asked: [QuitReview.Prompt] = []

        let quits = await review.run { prompt in
            asked.append(prompt)
            guard asked.count == 1 else { return .ok }
            connection.unplug()
            await self.waitUntil("the session notices") { session.phase == .disconnected }
            return .save
        }

        XCTAssertFalse(quits)
        XCTAssertEqual(asked.last?.information, "The trackball is not connected. Plooperator didn't quit, so your changes are still there.")
        await assertNoMacroWrites(firmware)
    }

    // MARK: Alert buttons

    func testAlertResponsesMapToTheirButtons() {
        let prompt = QuitReview.Prompt(.several(2))
        XCTAssertEqual(QuitAlert.answer(to: .alertFirstButtonReturn, in: prompt), .reviewChanges)
        XCTAssertEqual(QuitAlert.answer(to: .alertSecondButtonReturn, in: prompt), .cancel)
        XCTAssertEqual(QuitAlert.answer(to: .alertThirdButtonReturn, in: prompt), .discard)
        XCTAssertEqual(QuitAlert.answer(to: .abort, in: prompt), .cancel)
        XCTAssertEqual(QuitAlert.answer(to: NSApplication.ModalResponse(rawValue: 1003), in: prompt), .cancel)
    }

    // MARK: Helpers

    private func startSession(_ firmware: FakeVIAFirmware? = nil, file: StaticString = #filePath, line: UInt = #line)
        async throws -> (DeviceSession, FakeVIAFirmware, FakeDeviceConnection) {
        let firmware = try firmware ?? FakeVIAFirmware.aplus()
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.info, profile: .aplus, connection: connection)
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return (session, firmware, connection)
    }

    private func aplusFirmware(macroCount: Int = 16, macroBufferSize: Int = 3907) throws -> FakeVIAFirmware {
        FakeVIAFirmware(layerCount: APlusSourceFixtures.layerCount, rows: APlusSourceFixtures.rows,
                        columns: APlusSourceFixtures.columns, keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder(),
                        macroCount: macroCount, macroBufferSize: macroBufferSize)
    }

    /// A draft of `macros` with a step added to the first macro: by default, text that types "hi".
    private func editedDraft(of macros: [Macro], adding content: MacroDraftStep.Content = .text("hi")) -> MacroDraft {
        let draft = MacroDraft()
        draft.sync(with: macros)
        draft.macros[0].append(MacroDraftStep(content))
        return draft
    }

    /// A review in which `session`, if any, is connected to trackball 0, and trackballs 0 and 1
    /// are plugged in unless `present` says otherwise.
    private func makeReview(_ drafts: [Int: MacroDraft], session: DeviceSession? = nil,
                            present: Set<Int>? = nil) -> QuitReview {
        QuitReview(drafts: drafts, connected: session.map { (session: $0, identity: connected) },
                   present: present ?? [connected, pluggedIn]) { identity in
            identity == connected ? "Ploopy A+ Trackball" : "Trackball \(identity)"
        }
    }

    /// Runs the review, giving `answers` in order, and returns whether Plooperator quits and the
    /// questions asked.
    private func run(_ review: QuitReview, answering answers: [QuitReview.Answer],
                     file: StaticString = #filePath, line: UInt = #line) async -> (quits: Bool, asked: [QuitReview.Prompt]) {
        var review = review
        var answers = answers
        var asked: [QuitReview.Prompt] = []
        let quits = await review.run { prompt in
            asked.append(prompt)
            return answers.isEmpty ? .cancel : answers.removeFirst()
        }
        XCTAssertEqual(answers, [], "answers left over", file: file, line: line)
        return (quits, asked)
    }

    private func label(_ step: QuitReview.Step) -> String {
        switch step {
        case .quit: "quit"
        case .stay: "stay"
        case .save(let item): "save \(item.name)"
        case .ask(.several(let count)): "ask about \(count)"
        case .ask(.unsaved(let item)): "ask \(item.name): \(item.saving)"
        case .ask(.saveFailed(let item, let reason)): "failed \(item.name): \(reason)"
        }
    }

    private func assertOffersOnlyDiscardOrCancel(_ prompt: QuitReview.Prompt, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(prompt.buttons.map(\.title), ["Discard Changes", "Cancel"], file: file, line: line)
        XCTAssertEqual(prompt.buttons.map(\.answer), [.discard, .cancel], file: file, line: line)
        XCTAssertEqual(prompt.buttons.map(\.isDestructive), [true, false], file: file, line: line)
    }

    /// Neither `id_dynamic_keymap_macro_set_buffer` (0x0F) nor `id_dynamic_keymap_macro_reset`
    /// (0x10) reached the firmware.
    private func assertNoMacroWrites(_ firmware: FakeVIAFirmware, file: StaticString = #filePath, line: UInt = #line) async {
        let requests = await firmware.requests
        XCTAssertFalse(requests.contains { [0x0F, 0x10].contains($0.first) }, "macros were written", file: file, line: line)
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

/// Unsaved macros of an unplugged trackball are asked about by its name.
final class DeviceIdentitiesLookupTests: XCTestCase {
    func testAnUnpluggedDeviceIsStillKnownByItsIdentity() {
        let trackball = HIDDeviceInfo(id: 1, vendorID: 0x5043, productID: 0x81DB, versionNumber: 0x0100,
                                      product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
                                      serialNumber: nil, locationID: nil, transport: "USB")
        var identities = DeviceIdentities()
        identities.update(present: [trackball])
        let identity = identities.identity(of: trackball)
        identities.update(present: [])

        XCTAssertEqual(identities.device(withIdentity: identity), trackball)
        XCTAssertNil(identities.device(withIdentity: identity + 1))
    }
}
