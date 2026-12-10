import IOKit
import Observation
import os
import XCTest
@testable import Plooperator

/// `DeviceSession` against `FakeVIAFirmware`, which stores what it is sent the way QMK does on
/// the stock A+: what loading reads, what each write leaves on the device, Undo and Redo through
/// a real `UndoManager`, queued operations, failures and unplugging. Expected device contents
/// come from the A+ firmware sources (`APlusSourceFixtures`) and QMK's macro format, not from
/// the app.
final class DeviceSessionTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk

    private static let deviceInfo = HIDDeviceInfo(
        id: 0x1_0000_0A2B, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
        versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
        serialNumber: nil, locationID: nil, transport: "USB")

    /// The macro buffer size the A+ reports, and its last byte, which VIA sets while it writes
    /// (`dynamic_keymap_macro_send` plays nothing while it isn't zero).
    private static let macroBufferSize = 3907
    private static let lastMacroByte = 3906

    /// Three macros in the firmware's format (`send_string`): characters as ASCII; 0x01 followed
    /// by 0x02, 0x01 or 0x03 and a keycode presses, taps or releases a key; 0x01 0x04, digits and
    /// '|' wait that many milliseconds; 0x00 ends a macro.
    private static let oldMacroBytes: [UInt8] = {
        var bytes = Array("Hello, world".utf8) + [0x00]
        bytes += [0x01, 0x02, 0xE3, 0x01, 0x01, 0x06, 0x01, 0x03, 0xE3, 0x00] // Left GUI down, tap C, up
        bytes += Array("bye".utf8) + [0x01, 0x04] + Array("100|".utf8) + [0x00]
        return bytes
    }()
    private static let oldMacros = [
        Macro(steps: [.text("Hello, world")]),
        Macro(steps: [.tap(.command, 0x06)]),
        Macro(steps: [.text("bye"), .delay(100)]),
    ]
    /// One macro that types "hi", shorter than the three above.
    private static let newMacros = [Macro(steps: [.text("hi")])]
    private static let newMacroBytes: [UInt8] = [0x68, 0x69, 0x00]

    /// Buttons changed from the stock keymap.
    private static let customKeys = [
        (layer: 0, column: 4, keycode: "KC_A"),
        (layer: 3, column: 1, keycode: "KC_B"),
        (layer: 7, column: 6, keycode: "LGUI(KC_C)"),
    ]

    // MARK: Used length of the macro buffer

    // `DeviceSession.usedLength(of:)`: the part of the macro buffer that holds macros. Bytes after
    // the last non-zero byte are unused (dynamic_keymap.c reads them as empty macros), and the
    // buffer's last byte is non-zero while VIA marks a write in progress.

    @MainActor
    func testUsedLengthOfEmptyBuffers() {
        XCTAssertEqual(DeviceSession.usedLength(of: []), 0)
        XCTAssertEqual(DeviceSession.usedLength(of: [UInt8](repeating: 0, count: 3907)), 0)
    }

    @MainActor
    func testUsedLengthEndsAtTheLastNonZeroByte() throws {
        XCTAssertEqual(DeviceSession.usedLength(of: [0x61, 0x00, 0x00]), 1)
        XCTAssertEqual(DeviceSession.usedLength(of: [0x00, 0x00, 0x63, 0x00, 0x00]), 3)
        let macros = try MacroCodec.encode([Macro(steps: [.text("a")]), Macro(steps: [.tap(.command, 0x06)])])
        let buffer = macros + [UInt8](repeating: 0, count: 100)
        // The last macro's terminator is a 0x00 too, so it isn't counted.
        XCTAssertEqual(DeviceSession.usedLength(of: buffer), macros.count - 1)
    }

    @MainActor
    func testUsedLengthCountsAWriteInProgressMarker() {
        var buffer = [UInt8](repeating: 0, count: 3907)
        buffer[0] = 0x61
        buffer[3906] = 0xFF
        XCTAssertEqual(DeviceSession.usedLength(of: buffer), 3907)
        XCTAssertEqual(DeviceSession.usedLength(of: [UInt8](repeating: 0x41, count: 28)), 28)
    }

    // MARK: Loading

    /// Loading reads everything over VIA and sends nothing that changes the device.
    @MainActor
    func testStartReadsTheDeviceWithoutWritingToIt() async throws {
        let customKey = try qmk.evaluate("LGUI(KC_C)")
        let (session, firmware, connection) = try await startSession { firmware in
            await firmware.storeKeycode(customKey, layer: 2, row: 0, column: 3)
            await firmware.storeMacroBytes(Self.oldMacroBytes)
        }
        var keymap = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        keymap[index(layer: 2, column: 3)] = customKey

        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.protocolVersion, 0x000D) // VIA_PROTOCOL_VERSION
        XCTAssertEqual(session.keycodesVersion, 0x0000_0008) // QMK keycodes 0.0.8
        XCTAssertEqual(session.layerCount, APlusSourceFixtures.layerCount)
        XCTAssertEqual(session.keymap, keymap)
        XCTAssertEqual(session.macroCount, 16)
        XCTAssertEqual(session.macroBufferSize, Self.macroBufferSize)
        XCTAssertEqual(session.macroBuffer, macroBuffer(Self.oldMacroBytes))
        XCTAssertEqual(session.macros, Self.oldMacros + Array(repeating: Macro(), count: 13))
        XCTAssertNil(session.lastError)
        XCTAssertFalse(session.isBusy)
        XCTAssertEqual(session.saveCounter, 0)
        XCTAssertEqual(connection.openCalls, 1)
        XCTAssertEqual(connection.state, .open)

        let requests = await firmware.requests
        XCTAssertEqual(requests.first, [0x01], "the protocol version is checked before anything else")
        // Protocol version, keyboard value, layer count, keymap buffer, macro count, size, buffer.
        XCTAssertEqual(Set(requests.map { $0[0] }), [0x01, 0x02, 0x11, 0x12, 0x0C, 0x0D, 0x0E])
    }

    @MainActor
    func testStartReportsATrackballThatCantBeOpened() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let error = HIDConnectionError.openFailed(kIOReturnExclusiveAccess)
        let connection = FakeDeviceConnection(firmware: firmware, openError: error)
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus, connection: connection)

        await session.start()

        XCTAssertEqual(session.phase, .failed(error.localizedDescription))
        XCTAssertEqual(connection.closeCalls, 1)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [])
    }

    @MainActor
    func testStartReportsAReadThatFailsAndCloses() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.injectFault(.requestLost, command: 0x12)
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus, connection: connection)

        await session.start()

        XCTAssertEqual(session.phase, .failed(HIDConnectionError.timedOut.localizedDescription))
        XCTAssertEqual(connection.state, .closed(.closed))
        let requests = await firmware.requests
        XCTAssertEqual(Set(requests.map { $0[0] }), [0x01, 0x02, 0x11, 0x12], "nothing but reads, up to the keymap")
    }

    /// Protocol 11 numbers macro and custom keycodes differently, so Plooperator reads nothing
    /// more.
    @MainActor
    func testStartRefusesFirmwareWithAnOlderProtocol() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.setProtocolVersion(0x000B)
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus, connection: connection)

        await session.start()

        XCTAssertEqual(session.phase, .failed(SessionError.unsupportedProtocol(0x000B).localizedDescription))
        XCTAssertEqual(connection.state, .closed(.closed))
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x01]])
    }

    /// Firmware built without dynamic macros answers the macro commands with 0xFF: the session
    /// loads without macros and doesn't try to write any.
    @MainActor
    func testFirmwareWithoutMacros() async throws {
        let (session, firmware, _) = try await startSession { await $0.injectFault(.unhandled, command: 0x0C) }
        XCTAssertEqual(session.macroCount, 0)
        XCTAssertEqual(session.macroBufferSize, 0)
        XCTAssertEqual(session.macroBuffer, [])
        let start = await firmware.requests.count

        let written = await session.writeMacros(Self.newMacros)

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, "This firmware doesn't support macros.")
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
    }

    // MARK: Buttons

    @MainActor
    func testAssignWritesTheKeycodeAndUndoAndRedoWriteItAgain() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 3)
        let original = try stockKeycode(layer: 2, column: 3)
        let changed = try qmk.evaluate("LGUI(KC_C)")
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        await grouped(undoManager) {
            await session.assign(changed, layer: 2, position: position, undoManager: undoManager)
        }
        var stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, changed)
        XCTAssertEqual(session.keycode(layer: 2, position: position), changed)
        XCTAssertNil(session.lastError)
        XCTAssertEqual(undoManager.undoActionName, "Change Button")

        await undo(undoManager, in: session)
        stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, original)
        XCTAssertEqual(session.keycode(layer: 2, position: position), original)
        XCTAssertTrue(undoManager.canRedo, "Undo leaves a Redo")
        XCTAssertEqual(undoManager.redoActionName, "Change Button")

        await redo(undoManager, in: session)
        stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, changed)
        XCTAssertEqual(session.keycode(layer: 2, position: position), changed)
        XCTAssertTrue(undoManager.canUndo, "Redo leaves an Undo")

        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [keyWrite(changed, layer: 2, column: 3), keyWrite(original, layer: 2, column: 3),
                              keyWrite(changed, layer: 2, column: 3)])
    }

    @MainActor
    func testAssigningTheCurrentKeycodeWritesAndRegistersNothing() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 4)
        let current = try stockKeycode(layer: 0, column: 4)
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        await grouped(undoManager) {
            await session.assign(current, layer: 0, position: position, undoManager: undoManager)
        }

        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(session.saveCounter, 0)
        // The group is empty: undoing it runs no handler, so nothing lands on the redo stack.
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo)
    }

    /// Two clicks on one button before the first write is answered: the device ends with the
    /// second keycode, and each write's Undo puts back what the button had when that write ran.
    @MainActor
    func testQueuedAssignsToOneButtonUndoOneAtATime() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 0)
        let original = try stockKeycode(layer: 1, column: 0)
        let first = try qmk.evaluate("KC_A")
        let second = try qmk.evaluate("KC_B")
        let undoManager = makeUndoManager()

        // The fake holds each request until the test lets it through, so the test can close the
        // first click's undo group before the second write registers, as two events would.
        await firmware.holdRequests()
        undoManager.beginUndoGrouping()
        let firstClick = await launch {
            await session.assign(first, layer: 1, position: position, undoManager: undoManager)
        }
        await waitForHeldRequest(firmware)
        let secondClick = await launch {
            await session.assign(second, layer: 1, position: position, undoManager: undoManager)
        }
        await firmware.releaseHeldRequests()
        // The second write goes out only once the first has finished and registered its undo.
        await waitForHeldRequest(firmware)
        undoManager.endUndoGrouping()
        undoManager.beginUndoGrouping()
        await firmware.stopHoldingRequests()
        try await firstClick.value
        try await secondClick.value
        undoManager.endUndoGrouping()

        var stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, second)
        XCTAssertEqual(session.keycode(layer: 1, position: position), second)

        await undo(undoManager, in: session)
        stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, first, "undoing the second write puts back the first keycode, not the original")
        await undo(undoManager, in: session)
        stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, original)
        await redo(undoManager, in: session)
        stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, first)
        await redo(undoManager, in: session)
        stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, second)
        XCTAssertEqual(session.keycode(layer: 1, position: position), second)
    }

    /// Clicking the button's original action again before the first change is answered.
    @MainActor
    func testQueuedAssignBackToTheOriginalKeycodeIsWritten() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 0)
        let original = try stockKeycode(layer: 1, column: 0)
        let changed = try qmk.evaluate("KC_A")

        await firmware.holdRequests()
        let change = await launch { await session.assign(changed, layer: 1, position: position, undoManager: nil) }
        await waitForHeldRequest(firmware)
        let changeBack = await launch { await session.assign(original, layer: 1, position: position, undoManager: nil) }
        await firmware.stopHoldingRequests()
        try await change.value
        try await changeBack.value

        let stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, original, "the device ends with the keycode asked for last")
        XCTAssertEqual(session.keycode(layer: 1, position: position), stored, "Plooperator shows what the device stores")
    }

    // MARK: Macros

    @MainActor
    func testWriteMacrosStoresTheEncodingAndUndoAndRedoWriteTheBytesAgain() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let written = await grouped(undoManager) {
            await session.writeMacros(Self.newMacros, undoManager: undoManager)
        }

        XCTAssertTrue(written)
        var stored = await firmware.macroBuffer
        XCTAssertEqual(stored, macroBuffer(Self.newMacroBytes), "the older, longer macros are zeroed")
        XCTAssertEqual(session.macroBuffer, stored)
        XCTAssertEqual(session.macros, Self.newMacros + Array(repeating: Macro(), count: 15))
        XCTAssertEqual(undoManager.undoActionName, "Edit Macros")
        // VIA's write-in-progress marker: the buffer's last byte is set first and cleared last.
        let bufferWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x0F }
        XCTAssertEqual(bufferWrites.first, [0x0F, 0x0F, 0x42, 0x01, 0xFF]) // offset 3906
        XCTAssertEqual(bufferWrites.last, [0x0F, 0x0F, 0x42, 0x01, 0x00])

        await undo(undoManager, in: session)
        stored = await firmware.macroBuffer
        XCTAssertEqual(stored, macroBuffer(Self.oldMacroBytes), "Undo puts back the old bytes exactly")
        XCTAssertEqual(session.macroBuffer, stored)
        XCTAssertTrue(undoManager.canRedo)

        await redo(undoManager, in: session)
        stored = await firmware.macroBuffer
        XCTAssertEqual(stored, macroBuffer(Self.newMacroBytes))
        XCTAssertEqual(session.macroBuffer, stored)
        XCTAssertTrue(undoManager.canUndo)
    }

    @MainActor
    func testQueuedMacroWritesLeaveNothingOfTheLongerFirstOne() async throws {
        let (session, firmware, _) = try await startSession()
        let long = [Macro(steps: [.text(String(repeating: "long ", count: 20))]), Macro(steps: [.tap(.command, 0x06)])]

        await firmware.holdRequests()
        let first = await launch { await session.writeMacros(long) }
        await waitForHeldRequest(firmware)
        let second = await launch { await session.writeMacros(Self.newMacros) }
        await firmware.stopHoldingRequests()
        let firstWritten = try await first.value
        let secondWritten = try await second.value

        XCTAssertTrue(firstWritten)
        XCTAssertTrue(secondWritten)
        let stored = await firmware.macroBuffer
        XCTAssertEqual(stored, macroBuffer(Self.newMacroBytes), "no byte of the first write survives")
        XCTAssertEqual(MacroCodec.decode(stored, count: 16), Self.newMacros + Array(repeating: Macro(), count: 15))
        XCTAssertEqual(session.macroBuffer, stored)
    }

    /// Settings & Info's Macro space and the Macros page gauge count the same bytes: one macro
    /// that types "abc" takes four.
    @MainActor
    func testMacroSpaceUsedCountsLikeTheMacrosPage() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Array("abc".utf8) + [0x00]) }
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        XCTAssertEqual(draft.usedBytes, 4, "a, b, c and the end byte")
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)
        XCTAssertEqual(session.usedMacroBytes, Array("abc".utf8), "a backup still leaves the last end byte out")

        await firmware.storeMacroBytes(Self.oldMacroBytes)
        await session.reload()
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macroSpaceUsed, Self.oldMacroBytes.count) // 33: three macros, each with its end byte
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)

        // VIA accepts macros as long as the whole buffer: the last one then ends on its last byte.
        await firmware.storeMacroBytes([UInt8](repeating: UInt8(ascii: "x"), count: Self.lastMacroByte))
        await session.reload()
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macroSpaceUsed, Self.macroBufferSize) // 3,907: one more than the space
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)
    }

    /// A save that didn't finish leaves the buffer's last byte set, and the firmware plays no
    /// macro until it is cleared (`dynamic_keymap_macro_send`). The macros still take their bytes
    /// in the macro space, which ends before that byte: the marker is no character of a macro,
    /// and the count is what it would be with the marker cleared.
    @MainActor
    func testMacroSpaceUsedLeavesOutTheWriteInProgressMarker() async throws {
        let (session, firmware, _) = try await startSession { firmware in
            await firmware.storeMacroBytes(Self.oldMacroBytes)
            await firmware.storeMacroBytes([0xFF], at: Self.lastMacroByte)
        }
        XCTAssertTrue(session.macroWriteWasInterrupted)
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macroSpaceUsed, Self.oldMacroBytes.count) // 33: three macros, each with its end byte
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)

        // A save cut off before its last request can leave macros that run up to the marker, with
        // no end byte before it. Cleared, the marker would end the last one, as it ends VIA's
        // macros that fill the whole buffer.
        let fullSpace = [UInt8](repeating: UInt8(ascii: "x"), count: Self.lastMacroByte)
        await firmware.storeMacroBytes(fullSpace)
        await session.reload()
        XCTAssertTrue(session.macroWriteWasInterrupted)
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macros.first, Macro(steps: [.text(String(repeating: "x", count: Self.lastMacroByte))]),
                       "the marker isn't a character the last macro types")
        XCTAssertEqual(session.macroSpaceUsed, Self.macroBufferSize) // 3,907, as with the marker cleared
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)
    }

    /// The A+ has 16 macros, and the firmware plays none with a higher number
    /// (`dynamic_keymap_macro_send` returns at once), so bytes after the 16th macro take no macro
    /// space, though they are in the buffer and a backup keeps them.
    @MainActor
    func testMacroSpaceUsedIgnoresBytesAfterTheLastMacro() async throws {
        // Seventeen one-letter strings, "a" to "q", each with its end byte.
        let strings = (0..<17).flatMap { [UInt8(ascii: "a") + UInt8($0), 0x00] }
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(strings) }
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macroSpaceUsed, 32) // "a" to "p", each with its end byte
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)
        XCTAssertEqual(session.usedMacroBytes, Array(strings.dropLast()), "a backup keeps the 17th string")

        // With the 16th macro empty, the space the macros take ends with the 15th's end byte.
        await firmware.storeMacroBytes(Array(strings.prefix(30)) + [0x00] + Array("q".utf8) + [0x00])
        await session.reload()
        draft.sync(with: session.macros)
        XCTAssertEqual(session.macroSpaceUsed, 30) // "a" to "o", each with its end byte
        XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes)
    }

    /// Firmware built with `DYNAMIC_KEYMAP_MACRO_COUNT` 0 can still report a macro buffer
    /// (`dynamic_keymap_macro_get_buffer_size` doesn't look at the count), but
    /// `dynamic_keymap_macro_send` plays nothing for any macro number, so no bytes are taken by
    /// macros, whatever the buffer holds. Plooperator doesn't read it, and Settings & Info says
    /// macros aren't supported.
    @MainActor
    func testFirmwareThatReportsNoMacrosHasNoMacroSpaceUsed() async throws {
        let firmware = FakeVIAFirmware(layerCount: APlusSourceFixtures.layerCount, rows: APlusSourceFixtures.rows,
                                       columns: APlusSourceFixtures.columns,
                                       keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder(), macroCount: 0)
        await firmware.storeMacroBytes(Self.oldMacroBytes)
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus,
                                    connection: FakeDeviceConnection(firmware: firmware))

        await session.start()

        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.macroCount, 0)
        XCTAssertEqual(session.macroBufferSize, Self.macroBufferSize)
        let requests = await firmware.requests
        XCTAssertFalse(requests.contains { $0[0] == 0x0E }, "the macro buffer isn't read") // id_dynamic_keymap_macro_get_buffer
        XCTAssertEqual(session.macros, [])
        XCTAssertEqual(session.macroSpaceUsed, 0)
        XCTAssertFalse(session.mayHoldMacros)
        XCTAssertFalse(session.macroWriteWasInterrupted)
    }

    // MARK: Backups and resets

    @MainActor
    func testRestoreWritesTheBackupAndUndoAndRedoSwapIt() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: Self.newMacroBytes)
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let restored = try await grouped(undoManager) {
            try await session.restore(backup, undoManager: undoManager)
        }

        XCTAssertTrue(restored)
        var keymap = await firmware.keymap
        var macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "the older, longer macros are zeroed")
        XCTAssertTrue(session.differences(from: backup).isEmpty)
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites.count, Self.customKeys.count, "only the buttons that differ are written")
        XCTAssertEqual(undoManager.undoActionName, "Restore Backup")

        await undo(undoManager, in: session)
        keymap = await firmware.keymap
        macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes))
        XCTAssertEqual(session.keymap, stock)
        XCTAssertEqual(session.macroBuffer, macros)
        XCTAssertTrue(undoManager.canRedo)

        await redo(undoManager, in: session)
        keymap = await firmware.keymap
        macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes))
        XCTAssertTrue(session.differences(from: backup).isEmpty)
    }

    @MainActor
    func testRestoringAnUnchangedBackupWritesAndRegistersNothing() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let backup = try session.makeBackup()
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let restored = try await grouped(undoManager) {
            try await session.restore(backup, undoManager: undoManager)
        }

        XCTAssertTrue(restored)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(session.saveCounter, 0)
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "nothing was registered")
    }

    @MainActor
    func testRestoreRefusesABackupWithOtherLayersAndWritesNothing() async throws {
        let (session, firmware, _) = try await startSession()
        var backup = try session.makeBackup()
        backup.layerCount = 4
        backup.layers = Array(backup.layers.prefix(4))
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        do {
            _ = try await grouped(undoManager) { try await session.restore(backup, undoManager: undoManager) }
            XCTFail("expected the backup to be refused")
        } catch {
            XCTAssertEqual(error as? BackupError, .differentLayerCount(backup: 4, device: 8))
        }

        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "nothing was registered")
    }

    @MainActor
    func testRestoreFactoryButtonsResetsTheKeymapAndUndoAndRedoSwapIt() async throws {
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let (session, firmware, _) = try await startSession { firmware in
            await firmware.storeKeymap(custom)
            await firmware.storeMacroBytes(Self.oldMacroBytes)
        }
        XCTAssertEqual(session.keymap, custom)
        let undoManager = makeUndoManager()
        var start = await firmware.requests.count

        let reset = await grouped(undoManager) { await session.restoreFactoryButtons(undoManager: undoManager) }

        XCTAssertTrue(reset)
        var keymap = await firmware.keymap
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(session.keymap, stock)
        var sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent.first, [0x06]) // id_dynamic_keymap_reset
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "macros are kept")
        XCTAssertEqual(undoManager.undoActionName, "Restore Factory Buttons")

        start = await firmware.requests.count
        await undo(undoManager, in: session)
        keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(session.keymap, custom)
        sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent.filter { $0[0] == 0x05 }.count, Self.customKeys.count, "only the buttons that differ are written")
        XCTAssertTrue(undoManager.canRedo)

        start = await firmware.requests.count
        await redo(undoManager, in: session)
        keymap = await firmware.keymap
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(session.keymap, stock)
        sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent.first, [0x06])
    }

    @MainActor
    func testClearAllMacrosAndItsUndoAndRedo() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let undoManager = makeUndoManager()
        var start = await firmware.requests.count

        let cleared = await grouped(undoManager) { await session.clearAllMacros(undoManager: undoManager) }

        XCTAssertTrue(cleared)
        var macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer([]))
        XCTAssertEqual(session.macroBuffer, macros)
        var sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent.first, [0x10]) // id_dynamic_keymap_macro_reset
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, try APlusSourceFixtures.stockKeymapInMatrixOrder(), "buttons are kept")
        XCTAssertEqual(undoManager.undoActionName, "Clear All Macros")

        await undo(undoManager, in: session)
        macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes))
        XCTAssertEqual(session.macros, Self.oldMacros + Array(repeating: Macro(), count: 13))
        XCTAssertTrue(undoManager.canRedo)

        start = await firmware.requests.count
        await redo(undoManager, in: session)
        macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer([]))
        XCTAssertEqual(session.macroBuffer, macros)
        sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent.first, [0x10])
    }

    /// A restore started while a macro write is still queued.
    @MainActor
    func testRestoreQueuedBehindAMacroWriteLeavesTheBackupOnTheDevice() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let backup = try session.makeBackup()

        await firmware.holdRequests()
        let edit = await launch { await session.writeMacros(Self.newMacros) }
        await waitForHeldRequest(firmware)
        let restore = await launch { try await session.restore(backup, undoManager: nil) }
        await firmware.stopHoldingRequests()
        let edited = try await edit.value
        let restored = try await restore.value

        XCTAssertTrue(edited)
        XCTAssertTrue(restored)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the device ends with the backup's macros")
        XCTAssertEqual(session.macroBuffer, macros, "Plooperator shows what the device stores")
    }

    /// Clear All Macros started while a restore writes its buttons runs after the whole restore.
    @MainActor
    func testOperationStartedDuringARestoreRunsAfterAllOfIt() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let custom = try customKeymap()
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: Self.newMacroBytes)

        await firmware.holdRequests()
        let restore = await launch { try await session.restore(backup, undoManager: nil) }
        await waitForHeldRequest(firmware)
        let clear = await launch { await session.clearAllMacros(undoManager: nil) }
        await firmware.stopHoldingRequests()
        let restored = try await restore.value
        let cleared = try await clear.value

        XCTAssertTrue(restored)
        XCTAssertTrue(cleared)
        let keymap = await firmware.keymap
        let macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(macros, macroBuffer([]), "the macros are cleared, as asked last")
        XCTAssertEqual(session.macroBuffer, macros, "Plooperator shows what the device stores")
    }

    /// Restore Factory Buttons started while a button change is out: Undo puts back the buttons
    /// as they were right before the reset, including that change.
    @MainActor
    func testUndoingAFactoryResetQueuedBehindAChangeKeepsTheChange() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 0)
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()

        await firmware.holdRequests()
        let change = await launch { await session.assign(changed, layer: 7, position: position, undoManager: nil) }
        await waitForHeldRequest(firmware)
        undoManager.beginUndoGrouping()
        let reset = await launch { await session.restoreFactoryButtons(undoManager: undoManager) }
        await firmware.stopHoldingRequests()
        try await change.value
        let wasReset = try await reset.value
        undoManager.endUndoGrouping()
        XCTAssertTrue(wasReset)
        var stored = await firmware.keycode(layer: 7, row: 0, column: 0)
        XCTAssertEqual(stored, try stockKeycode(layer: 7, column: 0))

        await undo(undoManager, in: session)

        stored = await firmware.keycode(layer: 7, row: 0, column: 0)
        XCTAssertEqual(stored, changed, "Undo puts back the buttons from right before the reset")
        XCTAssertEqual(session.keycode(layer: 7, position: position), stored, "Plooperator shows what the device stores")
    }

    /// Clear All Macros started while a macro edit is out: Undo puts back the edited macros.
    @MainActor
    func testUndoingAClearQueuedBehindAMacroEditPutsBackTheEditedMacros() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let undoManager = makeUndoManager()

        await firmware.holdRequests()
        let edit = await launch { await session.writeMacros(Self.newMacros) }
        await waitForHeldRequest(firmware)
        undoManager.beginUndoGrouping()
        let clear = await launch { await session.clearAllMacros(undoManager: undoManager) }
        await firmware.stopHoldingRequests()
        let edited = try await edit.value
        let cleared = try await clear.value
        undoManager.endUndoGrouping()
        XCTAssertTrue(edited)
        XCTAssertTrue(cleared)

        await undo(undoManager, in: session)

        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "Undo puts back the macros from right before the clear")
        XCTAssertEqual(session.macroBuffer, macros, "Plooperator shows what the device stores")
    }

    /// Undo chosen while a restore is still being written undoes the restore once it is written,
    /// and the history stays in step with the device: Redo restores the backup again, and the
    /// macro edit from before the restore is the next thing to undo.
    @MainActor
    func testUndoChosenWhileARestoreIsWrittenUndoesTheRestore() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let backupMacroBytes: [UInt8] = [0x6F, 0x6B, 0x00] // "ok"
        let undoManager = makeUndoManager()
        let edited = await grouped(undoManager) { await session.writeMacros(Self.newMacros, undoManager: undoManager) }
        XCTAssertTrue(edited)
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: backupMacroBytes)

        await firmware.holdRequests()
        let restore = await grouped(undoManager) {
            await launch { try await session.restore(backup, undoManager: undoManager) }
        }
        await waitForHeldRequest(firmware)
        undoManager.undo()
        // An undo registered once the restore is written would clear the redo stack. Registering
        // is turned off, so such a mistake shows up as a named action rather than as an
        // exception outside a group.
        undoManager.disableUndoRegistration()
        let namedActions = undoManager.namedActions
        let target = session.saveCounter + 2
        await firmware.stopHoldingRequests()
        let restored = try await restore.value
        await waitUntil("the undo is written") { session.saveCounter >= target && !session.isBusy }
        undoManager.enableUndoRegistration()
        XCTAssertEqual(undoManager.namedActions, namedActions, "nothing tried to register an undo")

        XCTAssertTrue(restored)
        var keymap = await firmware.keymap
        var macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, stock, "Undo put back the buttons from before the restore")
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "and the edited macros")
        XCTAssertEqual(undoManager.redoActionName, "Restore Backup")
        XCTAssertEqual(undoManager.undoActionName, "Edit Macros")

        await redo(undoManager, in: session)
        keymap = await firmware.keymap
        macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(macros, macroBuffer(backupMacroBytes))
        await undo(undoManager, in: session)
        await undo(undoManager, in: session)
        keymap = await firmware.keymap
        macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the macros from before the edit")
        XCTAssertEqual(session.macroBuffer, macros, "Plooperator shows what the device stores")
    }

    /// A change started right after Undo is chosen, before the Undo's write has had a chance to
    /// start: it waits for that write, so it changes what Undo put back, and its own undo goes
    /// back to that.
    @MainActor
    func testChangeStartedRightAfterUndoWaitsForTheUndo() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 0)
        let original = try stockKeycode(layer: 1, column: 0)
        let first = try qmk.evaluate("KC_A")
        let second = try qmk.evaluate("KC_B")
        let undoManager = makeUndoManager()
        await grouped(undoManager) { await session.assign(first, layer: 1, position: position, undoManager: undoManager) }

        undoManager.undo()
        XCTAssertTrue(session.isBusy, "busy from the moment Undo is chosen")
        XCTAssertEqual(session.statusText, "Saving…", "an Undo writes, from the moment it is chosen")
        await grouped(undoManager) { await session.assign(second, layer: 1, position: position, undoManager: undoManager) }
        XCTAssertFalse(session.isBusy, "the Undo's write came first")
        await waitUntil("everything is written") { !session.isBusy }

        var stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, second, "the change was written after the Undo's write")
        await undo(undoManager, in: session)
        stored = await firmware.keycode(layer: 1, row: 0, column: 0)
        XCTAssertEqual(stored, original, "its undo goes back to what Undo put back")
    }

    /// Undo chosen while a restore waits for its turn behind a reload: the restore is written,
    /// then the undone macro edit's old macros, and the restore registers no undo. Registering
    /// it would clear the redo stack, and its undo would bring back the edit Undo took away.
    @MainActor
    func testRestoreQueuedWhenUndoIsChosenRegistersNoUndo() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let custom = try customKeymap()
        let backupMacroBytes: [UInt8] = [0x6F, 0x6B, 0x00] // "ok"
        let undoManager = makeUndoManager()
        let edited = await grouped(undoManager) { await session.writeMacros(Self.newMacros, undoManager: undoManager) }
        XCTAssertTrue(edited)
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: backupMacroBytes)

        await firmware.holdRequests()
        let reload = await launch { await session.reload() }
        await waitForHeldRequest(firmware)
        let restore = await launch { try await session.restore(backup, undoManager: undoManager) }
        undoManager.undo()
        // The group catches an undo the restore would register once written. UndoManager clears
        // the redo stack when a group the test opened is closed, even an empty one, so the redo
        // stack is checked while the group is open.
        undoManager.beginUndoGrouping()
        let target = session.saveCounter + 2
        await firmware.stopHoldingRequests()
        try await reload.value
        let restored = try await restore.value
        await waitUntil("the undo is written") { session.saveCounter >= target && !session.isBusy }
        XCTAssertTrue(undoManager.canRedo, "the macro edit can still be redone")
        XCTAssertEqual(undoManager.redoActionName, "Edit Macros")
        undoManager.endUndoGrouping()

        XCTAssertTrue(restored)
        let keymap = await firmware.keymap
        let macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom, "the restore's buttons")
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the macros from before the edit, written last")
        XCTAssertEqual(session.macroBuffer, macros, "Plooperator shows what the device stores")
    }

    // MARK: Mirroring the base layer

    /// The left-handed layer becomes the base layer's mirror image, written as one change: only
    /// its buttons that differ are written, and Undo and Redo swap the whole layer.
    @MainActor
    func testMirrorBaseLayerWritesTheLeftHandedLayerAndUndoAndRedoSwapIt() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        // Mirrored by hand: the lower left gets the lower right's transparent key as Nothing,
        // the upper left the upper right's MO(3), and Back stays to the left of Forward.
        let mirrored = try ["KC_NO", "MO(3)", "PKC_DRAG_SCROLL", "MS_BTN4",
                            "MS_BTN5", "MS_BTN1", "TG(LAYER_CONTROL)", "PKC_GESTURE"].map { try qmk.evaluate($0) }
        var expected = custom
        expected.replaceSubrange(8..<16, with: mirrored)
        let undoManager = makeUndoManager()
        let approved = try session.mirroringBaseLayer()
        XCTAssertEqual(approved, LayerChange(layer: 1, before: Array(custom[8..<16]), after: mirrored))
        var start = await firmware.requests.count

        let written = await grouped(undoManager) { await session.mirrorBaseLayer(approved, undoManager: undoManager) }

        XCTAssertTrue(written)
        XCTAssertNil(session.lastError)
        var keymap = await firmware.keymap
        XCTAssertEqual(keymap, expected, "only the left-handed layer changes")
        XCTAssertEqual(session.keymap, expected)
        var sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [keyWrite(mirrored[0], layer: 1, column: 0), keyWrite(mirrored[1], layer: 1, column: 1)],
                       "only the buttons that change are written")
        XCTAssertEqual(undoManager.undoActionName, "Mirror Base Layer")

        start = await firmware.requests.count
        await undo(undoManager, in: session)
        keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(session.keymap, custom)
        sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [keyWrite(stock[8], layer: 1, column: 0), keyWrite(stock[9], layer: 1, column: 1)])
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertFalse(undoManager.canUndo, "the whole layer was one undo step")

        await redo(undoManager, in: session)
        keymap = await firmware.keymap
        XCTAssertEqual(keymap, expected)
        XCTAssertEqual(session.keymap, expected)
        XCTAssertTrue(undoManager.canUndo)
    }

    /// The factory keymap's left-handed layer already is the base layer's mirror image.
    @MainActor
    func testMirroringTheFactoryKeymapWritesAndRegistersNothing() async throws {
        let (session, firmware, _) = try await startSession()
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let approved = try session.mirroringBaseLayer()
        XCTAssertTrue(approved.isEmpty)
        let written = await grouped(undoManager) { await session.mirrorBaseLayer(approved, undoManager: undoManager) }

        XCTAssertTrue(written)
        XCTAssertNil(session.lastError)
        XCTAssertEqual(session.saveCounter, 0)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(undoManager.namedActions, 0, "nothing was registered")
    }

    /// A mirror that waits for another change to the base layer, such as an Undo chosen while the
    /// question was open, would no longer write what was asked, so it writes nothing.
    @MainActor
    func testMirrorQueuedBehindAChangeToTheBaseLayerWritesNothing() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()

        await firmware.holdRequests()
        let assignment = await launch {
            await session.assign(changed, layer: 0, position: MatrixPosition(row: 0, column: 4), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        undoManager.beginUndoGrouping()
        let mirror = await launch { await session.mirrorBaseLayer(approved, undoManager: undoManager) }
        await firmware.stopHoldingRequests()
        try await assignment.value
        let written = try await mirror.value
        undoManager.endUndoGrouping()

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, MirrorError.changedSinceAsked.localizedDescription)
        var expected = custom
        expected[4] = changed
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, expected, "only the change to the base layer was written")
        XCTAssertEqual(session.keymap, expected)
        XCTAssertEqual(undoManager.namedActions, 0, "nothing was registered")
    }

    /// A mirror that waits for a change to another layer still writes what was asked, and
    /// registers its undo once written.
    @MainActor
    func testMirrorQueuedBehindAChangeElsewhereWritesWhatWasAsked() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()

        await firmware.holdRequests()
        let assignment = await launch {
            await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        undoManager.beginUndoGrouping()
        let mirror = await launch { await session.mirrorBaseLayer(approved, undoManager: undoManager) }
        await firmware.stopHoldingRequests()
        try await assignment.value
        let written = try await mirror.value
        undoManager.endUndoGrouping()

        XCTAssertTrue(written)
        var keymap = await firmware.keymap
        XCTAssertEqual(Array(keymap[8..<16]), approved.after)
        XCTAssertEqual(keymap[56], changed)
        XCTAssertEqual(undoManager.undoActionName, "Mirror Base Layer")

        await undo(undoManager, in: session)

        keymap = await firmware.keymap
        XCTAssertEqual(Array(keymap[8..<16]), approved.before)
        XCTAssertEqual(keymap[56], changed, "the other change stays")
        XCTAssertEqual(session.keymap, keymap)
    }

    /// Undo chosen while the mirror is still being written undoes it once it is written: its
    /// undo was registered before the write started.
    @MainActor
    func testUndoChosenWhileTheMirrorIsWrittenUndoesIt() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        let undoManager = makeUndoManager()

        await firmware.holdRequests()
        let mirror = await grouped(undoManager) {
            await launch { await session.mirrorBaseLayer(approved, undoManager: undoManager) }
        }
        await waitForHeldRequest(firmware)
        undoManager.undo()
        // An undo registered once the mirror is written would clear the redo stack. Registering
        // is turned off, so such a mistake shows up as a named action rather than as an
        // exception outside a group.
        undoManager.disableUndoRegistration()
        let namedActions = undoManager.namedActions
        let target = session.saveCounter + 2
        await firmware.stopHoldingRequests()
        let written = try await mirror.value
        await waitUntil("the undo is written") { session.saveCounter >= target && !session.isBusy }
        undoManager.enableUndoRegistration()
        XCTAssertEqual(undoManager.namedActions, namedActions, "nothing tried to register an undo")

        XCTAssertTrue(written)
        var keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom, "Undo put back the left-handed layer")
        XCTAssertEqual(session.keymap, custom)
        XCTAssertEqual(undoManager.redoActionName, "Mirror Base Layer")

        await redo(undoManager, in: session)
        keymap = await firmware.keymap
        XCTAssertEqual(Array(keymap[8..<16]), approved.after)
    }

    /// The mirror's first button is written and the second write is lost: the buttons are read
    /// back, and Undo puts back the whole left-handed layer from before.
    @MainActor
    func testUndoAfterAMirrorThatFailedPartwayPutsBackTheLayer() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x05, skipping: 1)

        let written = await grouped(undoManager) { await session.mirrorBaseLayer(approved, undoManager: undoManager) }

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var keymap = await firmware.keymap
        var partway = custom
        partway[8] = approved.after[0]
        XCTAssertEqual(keymap, partway, "the first button was written")
        XCTAssertEqual(session.keymap, keymap, "and read back")
        XCTAssertEqual(undoManager.undoActionName, "Mirror Base Layer", "the failed write keeps its undo")

        await undo(undoManager, in: session)

        keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        XCTAssertNil(session.lastError)
    }

    /// As above, but reading the buttons back fails too: Plooperator can't tell what the layer
    /// holds, so Undo writes every button of the left-handed layer, and nothing else.
    @MainActor
    func testUndoingAMirrorWhoseReadBackFailedWritesTheWholeLayer() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x05, skipping: 1)
        await firmware.injectFault(.requestLost, command: 0x12)

        let written = await grouped(undoManager) { await session.mirrorBaseLayer(approved, undoManager: undoManager) }

        XCTAssertFalse(written)
        let message = try XCTUnwrap(session.lastError)
        XCTAssertTrue(message.contains("Reload from Trackball"), message)
        let start = await firmware.requests.count

        await undo(undoManager, in: session)

        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, (0..<8).map { keyWrite(custom[8 + $0], layer: 1, column: $0) },
                       "every button of the left-handed layer, and nothing else")
    }

    /// After a key write whose read-back failed, what the base layer holds isn't known, so
    /// nothing is mirrored and no undo is registered. The failed attempt reads the buttons back,
    /// so the next one works.
    @MainActor
    func testMirrorAfterAFailedReadBackWritesNothing() async throws {
        let custom = try mirrorTestKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let approved = try session.mirroringBaseLayer()
        await firmware.injectFault(.requestLost, command: 0x05)
        await firmware.injectFault(.requestLost, command: 0x12)
        let changed = try qmk.evaluate("KC_A")
        await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        XCTAssertThrowsError(try session.mirroringBaseLayer()) { error in
            XCTAssertEqual(error as? MirrorError, .keymapUnknown)
        }
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let written = await grouped(undoManager) { await session.mirrorBaseLayer(approved, undoManager: undoManager) }

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, MirrorError.keymapUnknown.localizedDescription)
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites, [])
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(undoManager.namedActions, 0, "nothing was registered")
        XCTAssertEqual(session.keymap, custom, "the buttons were read back")
        XCTAssertEqual(try session.mirroringBaseLayer(), approved, "so mirroring works again")
    }

    /// The question lists every button that changes, from before to after.
    @MainActor
    func testMirrorQuestionListsTheButtonsThatChange() async throws {
        let custom = try mirrorTestKeymap()
        let (session, _, _) = try await startSession { await $0.storeKeymap(custom) }

        let change = try session.mirroringBaseLayer()
        let question = MirrorQuestion(change: change, session: session)

        XCTAssertEqual(question.sessionID, session.id)
        XCTAssertEqual(question.change, change)
        XCTAssertEqual(question.title, "Mirror the Base layer onto the Left-handed base layer?")
        XCTAssertTrue(question.message.contains("Back and Forward keep their left-to-right order"), question.message)
        XCTAssertTrue(question.message.contains("“Same as layer below”"), question.message)
        XCTAssertTrue(question.message.hasSuffix("""
            These 2 buttons change:
            Upper left: Right Click → Hold for layer 3
            Lower left: Middle Click → Nothing
            """), question.message)
    }

    // MARK: Failures

    /// The second of three key writes reaches the device, but its answer is lost.
    @MainActor
    func testFailedKeymapWriteIsReadBackFromTheDevice() async throws {
        let (session, firmware, _) = try await startSession()
        var expected = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        for key in Self.customKeys.prefix(2) {
            expected[index(layer: key.layer, column: key.column)] = try qmk.evaluate(key.keycode)
        }
        let custom = try customKeymap()
        await firmware.injectFault(.replyLost, command: 0x05, skipping: 1)

        let applied = await session.applyKeymap(custom)

        XCTAssertFalse(applied)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, expected, "the first two buttons are stored; the third was never sent")
        XCTAssertEqual(session.keymap, keymap, "the keymap was read back")
        XCTAssertFalse(session.isBusy)
    }

    /// A key write that never reaches the device: the button keeps its keycode. The undo stays,
    /// since a write whose answer is lost fails the same way, and it finds nothing to write.
    @MainActor
    func testFailedAssignKeepsTheButton() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 3)
        let original = try stockKeycode(layer: 2, column: 3)
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x05)

        await grouped(undoManager) {
            await session.assign(changed, layer: 2, position: position, undoManager: undoManager)
        }

        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, original)
        XCTAssertEqual(session.keycode(layer: 2, position: position), original)
        XCTAssertFalse(session.isBusy)
        let start = await firmware.requests.count
        await undo(undoManager, in: session)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "the button still has the keycode Undo puts back")
        await redo(undoManager, in: session)
        stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, changed, "Redo writes the change again")
    }

    /// A key write reaches the device, but its answer is lost. The read-back shows the change,
    /// and Undo puts back the keycode from before.
    @MainActor
    func testKeyWriteWhoseAnswerIsLostCanBeUndone() async throws {
        let (session, firmware, _) = try await startSession()
        let position = MatrixPosition(row: 0, column: 3)
        let original = try stockKeycode(layer: 2, column: 3)
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()
        await firmware.injectFault(.replyLost, command: 0x05)

        await grouped(undoManager) {
            await session.assign(changed, layer: 2, position: position, undoManager: undoManager)
        }

        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, changed, "the device stored the change")
        XCTAssertEqual(session.keycode(layer: 2, position: position), changed, "and it was read back")

        await undo(undoManager, in: session)

        stored = await firmware.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(stored, original)
        XCTAssertEqual(session.keycode(layer: 2, position: position), original)
    }

    /// A macro write that stops after the write-in-progress marker and its first 28 bytes: the
    /// old macros are written back over them, and then the marker is cleared. The undo stays,
    /// as for a key write.
    @MainActor
    func testFailedMacroWritePutsTheOldMacrosBack() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 2)
        let start = await firmware.requests.count

        let written = await grouped(undoManager) {
            await session.writeMacros([Macro(steps: [.text(String(repeating: "x", count: 60))])],
                                      undoManager: undoManager)
        }

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the old macros are back, and they play")
        XCTAssertEqual(session.macroBuffer, macros, "the macro buffer was read back")
        XCTAssertFalse(session.macroWriteWasInterrupted)
        let bufferWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x0F }
        XCTAssertEqual(bufferWrites.last, [0x0F, 0x0F, 0x42, 0x01, 0x00], "the marker is cleared after the old bytes are back")
        XCTAssertFalse(session.isBusy)
        await undo(undoManager, in: session)
        let undone = await firmware.macroBuffer
        XCTAssertEqual(undone, macroBuffer(Self.oldMacroBytes), "Undo writes the old macros once more")
        XCTAssertTrue(undoManager.canRedo)
    }

    /// The write stops after 28 bytes, and putting the old macros back fails too: the marker stays
    /// set, so the firmware plays none of the half-written macros, until they are saved again.
    @MainActor
    func testMacroWriteThatCantBePutBackLeavesTheMarkerSet() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 2, count: 2)

        let failed = await session.writeMacros([Macro(steps: [.text(String(repeating: "x", count: 60))])])

        XCTAssertFalse(failed)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var macros = await firmware.macroBuffer
        XCTAssertEqual(macros, interruptedMacroBuffer(), "half-written and still marked as being written")
        XCTAssertEqual(session.macroBuffer, macros, "the macro buffer was read back")
        XCTAssertTrue(session.macroWriteWasInterrupted)

        let written = await session.writeMacros(Self.newMacros)

        XCTAssertTrue(written)
        macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "nothing of the half-written macros survives")
        XCTAssertFalse(session.macroWriteWasInterrupted)
    }

    /// The device clears the marker at the end of a write, but that answer is lost, so Plooperator
    /// puts the old macros back, and that stops after its first request. The marker is set again
    /// before any old byte goes back, so the firmware never plays a mix of both writes.
    @MainActor
    func testPutBackAfterTheLastMarkerWriteSetsTheMarkerAgainFirst() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        // Marker set, three data chunks of 61 bytes, marker cleared: that answer is lost.
        await firmware.injectFault(.replyLost, command: 0x0F, skipping: 4)
        // Then the second buffer write of the put-back never arrives.
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 1)
        let start = await firmware.requests.count

        let written = await session.writeMacros([Macro(steps: [.text(String(repeating: "x", count: 60))])])

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        let bufferWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x0F }
        XCTAssertEqual(bufferWrites.dropFirst(5).first, [0x0F, 0x0F, 0x42, 0x01, 0xFF],
                       "the put-back sets the marker before any old byte goes back")
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros.last, 0xFF, "the firmware plays none of the mixed bytes")
        XCTAssertEqual(session.macroBuffer, macros, "the macro buffer was read back")
        XCTAssertTrue(session.macroWriteWasInterrupted)
    }

    /// The backup's buttons are written, then its macro write fails partway and the old macros
    /// are put back: Undo still puts back the buttons the device had before.
    @MainActor
    func testUndoAfterARestoreThatFailedPartwayPutsBackTheDevice() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let longMacro = [UInt8](repeating: UInt8(ascii: "y"), count: 80) + [0x00]
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: longMacro)
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 2)

        let restored = try await grouped(undoManager) {
            try await session.restore(backup, undoManager: undoManager)
        }

        XCTAssertFalse(restored)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var keymap = await firmware.keymap
        var macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom, "the buttons were written")
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the old macros were put back")
        XCTAssertEqual(session.macroBuffer, macros)

        await undo(undoManager, in: session)

        keymap = await firmware.keymap
        macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes))
        XCTAssertNil(session.lastError)
    }

    /// The factory reset goes through, but reading the keymap fails afterwards, and so does the
    /// read-back: Plooperator can't tell what the device has, so Undo writes every key.
    @MainActor
    func testUndoingAFactoryResetWhoseReadBackFailedWritesEveryKey() async throws {
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x12, count: 2)

        let reset = await grouped(undoManager) { await session.restoreFactoryButtons(undoManager: undoManager) }

        XCTAssertFalse(reset)
        let message = try XCTUnwrap(session.lastError)
        XCTAssertTrue(message.hasPrefix(HIDConnectionError.timedOut.localizedDescription), message)
        XCTAssertTrue(message.contains("Reload from Trackball"), message)
        var keymap = await firmware.keymap
        XCTAssertEqual(keymap, stock, "the reset itself went through")
        XCTAssertEqual(session.keymap, custom, "Plooperator still shows the buttons from before")
        let start = await firmware.requests.count

        await undo(undoManager, in: session)

        keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(session.keymap, custom)
        XCTAssertNil(session.lastError)
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites.count, custom.count, "every key is written")
    }

    /// Reloading after such a failure reads the device again, so writes skip unchanged keys again.
    @MainActor
    func testReloadAfterAFailedReadBackLetsWritesSkipUnchangedKeys() async throws {
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let custom = try customKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeKeymap(custom) }
        let undoManager = makeUndoManager()
        await firmware.injectFault(.requestLost, command: 0x12, count: 2)
        let reset = await grouped(undoManager) { await session.restoreFactoryButtons(undoManager: undoManager) }
        XCTAssertFalse(reset)

        await session.reload()

        XCTAssertNil(session.lastError)
        XCTAssertEqual(session.keymap, stock)
        let start = await firmware.requests.count
        await undo(undoManager, in: session)
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, custom)
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites.count, Self.customKeys.count, "only the buttons that differ are written")
    }

    /// A macro write fails after 56 bytes, putting the old macros back fails, and reading the
    /// buffer back fails too. Plooperator can't tell which bytes the device has, so the next write
    /// zeroes the whole buffer, and it has no undo.
    @MainActor
    func testMacroWriteAfterAFailedReadBackZeroesTheWholeBuffer() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 3, count: 2)
        await firmware.injectFault(.requestLost, command: 0x0E)

        let failed = await session.writeMacros([Macro(steps: [.text(String(repeating: "x", count: 100))])])

        XCTAssertFalse(failed)
        XCTAssertTrue(session.lastError?.contains("Reload from Trackball") ?? false, session.lastError ?? "no error")
        XCTAssertEqual(session.macroBuffer, macroBuffer(Self.oldMacroBytes), "Plooperator still shows the old macros")
        var halfWritten = macroBuffer([UInt8](repeating: UInt8(ascii: "x"), count: 56))
        halfWritten[Self.lastMacroByte] = 0xFF
        let stored = await firmware.macroBuffer
        XCTAssertEqual(stored, halfWritten)
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let written = await grouped(undoManager) { await session.writeMacros(Self.newMacros, undoManager: undoManager) }

        XCTAssertTrue(written)
        XCTAssertNil(session.lastError)
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "what the device had isn't known, so there is no undo")
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "nothing of the failed write survives")
        XCTAssertEqual(session.macroBuffer, macros)
        let dataWrites = await requests(to: firmware, since: start).filter {
            $0[0] == 0x0F && offset(of: $0) < Self.lastMacroByte
        }
        XCTAssertEqual(dataWrites.reduce(0) { $0 + Int($1[3]) }, Self.lastMacroByte, "every byte but the last is written")
    }

    /// Reloading after a failed macro read-back reads the buffer again, so the next write zeroes
    /// only the bytes the old macros used.
    @MainActor
    func testReloadAfterAFailedMacroReadBackLetsWritesZeroOnlyUsedBytes() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        await firmware.injectFault(.requestLost, command: 0x0F)
        await firmware.injectFault(.requestLost, command: 0x0E)
        let failed = await session.writeMacros(Self.newMacros)
        XCTAssertFalse(failed)
        XCTAssertTrue(session.lastError?.contains("Reload from Trackball") ?? false, session.lastError ?? "no error")

        await session.reload()

        XCTAssertNil(session.lastError)
        XCTAssertEqual(session.macroBuffer, macroBuffer(Self.oldMacroBytes))
        let start = await firmware.requests.count
        let written = await session.writeMacros(Self.newMacros)
        XCTAssertTrue(written)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes))
        let dataWrites = await requests(to: firmware, since: start).filter {
            $0[0] == 0x0F && offset(of: $0) < Self.lastMacroByte
        }
        XCTAssertEqual(dataWrites.reduce(0) { $0 + Int($1[3]) }, Self.oldMacroBytes.count - 1,
                       "only the bytes the old macros used are zeroed")
    }

    /// While the macros as last read may not match the trackball, there is no count of the macro
    /// space they take; a reload brings it back.
    @MainActor
    func testMacroSpaceUsedIsUnknownWhileTheMacrosMayBeOutOfDate() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        await firmware.injectFault(.requestLost, command: 0x0F) // the save fails at its first write
        await firmware.injectFault(.requestLost, command: 0x0E) // and reading the macros back fails
        let written = await session.writeMacros(Self.newMacros)
        XCTAssertFalse(written)
        XCTAssertNil(session.macroSpaceUsed)

        await session.reload()

        XCTAssertEqual(session.macroSpaceUsed, Self.oldMacroBytes.count)
    }

    /// A save that fails, with reading the trackball back failing too, may have stored some of
    /// its bytes. Plooperator's copy still has no macros, so Settings & Info must not say that
    /// none are stored, and Clear All Macros stays available.
    @MainActor
    func testTrackballMayHoldMacrosWhileTheCopyMayBeOutOfDate() async throws {
        let (session, firmware, _) = try await startSession()
        XCTAssertFalse(session.mayHoldMacros, "the trackball holds no macros")
        await firmware.injectFault(.requestLost, command: 0x0F) // the save fails at its first write
        await firmware.injectFault(.requestLost, command: 0x0E) // and reading the macros back fails
        let written = await session.writeMacros(Self.newMacros)

        XCTAssertFalse(written)
        XCTAssertTrue(session.usedMacroBytes.isEmpty, "Plooperator's copy still has no macros")
        XCTAssertTrue(session.mayHoldMacros)
    }

    /// The device clears its macros, but the answer is lost: the buffer is read back, and Undo
    /// still puts the macros back.
    @MainActor
    func testFailedClearAllMacrosIsReadBackAndUndoPutsThemBack() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let undoManager = makeUndoManager()
        await firmware.injectFault(.replyLost, command: 0x10)

        let cleared = await grouped(undoManager) { await session.clearAllMacros(undoManager: undoManager) }

        XCTAssertFalse(cleared)
        XCTAssertEqual(session.lastError, HIDConnectionError.timedOut.localizedDescription)
        var macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer([]))
        XCTAssertEqual(session.macroBuffer, macros, "the macro buffer was read back")

        await undo(undoManager, in: session)

        macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes))
        XCTAssertEqual(session.macroBuffer, macros)
        XCTAssertNil(session.lastError)
    }

    /// After a key write whose read-back failed, a restore writes every button of the backup,
    /// since Plooperator can't tell which ones differ, and registers no undo.
    @MainActor
    func testRestoreAfterAFailedReadBackWritesEveryButtonWithoutUndo() async throws {
        let custom = try customKeymap()
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let backup = try changedBackup(of: session, keymap: custom, macroBytes: Self.oldMacroBytes)
        await firmware.injectFault(.requestLost, command: 0x05)
        await firmware.injectFault(.requestLost, command: 0x12)
        let changed = try qmk.evaluate("KC_A")
        await session.assign(changed, layer: 0, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        XCTAssertTrue(session.lastError?.contains("Reload from Trackball") ?? false, session.lastError ?? "no error")
        let undoManager = makeUndoManager()
        let start = await firmware.requests.count

        let restored = try await grouped(undoManager) { try await session.restore(backup, undoManager: undoManager) }

        XCTAssertTrue(restored)
        XCTAssertNil(session.lastError)
        let keymap = await firmware.keymap
        let macros = await firmware.macroBuffer
        XCTAssertEqual(keymap, custom)
        XCTAssertEqual(session.keymap, custom)
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes))
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites.count, custom.count, "every button is written")
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "what the buttons were isn't known, so there is no undo")
    }

    /// A key write reaches the device but its answer is lost, and reading the buttons back fails,
    /// so Plooperator still shows the keycode from before. A backup that matches what Plooperator
    /// shows isn't "nothing to restore": the device may differ, so restoring it writes every
    /// button.
    @MainActor
    func testBackupMatchingAnOutOfDateKeymapStillRestores() async throws {
        let (session, firmware, _) = try await startSession()
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let changed = try qmk.evaluate("KC_A")
        let backup = try session.makeBackup()
        await firmware.injectFault(.replyLost, command: 0x05)
        await firmware.injectFault(.requestLost, command: 0x12)
        await session.assign(changed, layer: 0, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        var keymap = await firmware.keymap
        XCTAssertEqual(keymap[0], changed, "the device stored the change")
        XCTAssertEqual(session.keymap, stock, "Plooperator still shows the keycode from before")

        let differences = session.differences(from: backup)

        XCTAssertFalse(differences.isEmpty, "the device may differ from what Plooperator shows")
        XCTAssertTrue(differences.buttonsAreUncertain)
        let pending = BackupFlow.PendingRestore(backup: backup, fileName: "Trackball.json", differences: differences)
        let message = BackupFlow.Confirmation.restore(pending).message(for: session)
        XCTAssertTrue(message.contains("so it can't tell which ones differ and writes every button."), message)
        let start = await firmware.requests.count
        let restored = try await session.restore(backup, undoManager: nil)
        XCTAssertTrue(restored)
        keymap = await firmware.keymap
        XCTAssertEqual(keymap, stock)
        XCTAssertEqual(session.keymap, stock)
        let keyWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x05 }
        XCTAssertEqual(keyWrites.count, stock.count, "every button is written")
        XCTAssertTrue(session.differences(from: backup).isEmpty)
    }

    /// The trackball comes with a macro write still marked as in progress (one that failed in
    /// Plooperator or another app). Writing new macros fails partway: the bytes from before may be
    /// half-written, so they must not be put back with the marker cleared.
    @MainActor
    func testFailedWriteOverAnInterruptedWriteLeavesTheMarkerSet() async throws {
        let interrupted = interruptedMacroBuffer()
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(interrupted) }
        XCTAssertTrue(session.macroWriteWasInterrupted)
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 2)

        let written = await session.writeMacros(Self.newMacros)

        XCTAssertFalse(written)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros.last, 0xFF, "the firmware plays none of the half-written macros")
        XCTAssertEqual(session.macroBuffer, macros, "the macro buffer was read back")
        XCTAssertTrue(session.macroWriteWasInterrupted)
    }

    /// Saving macros clears a write-in-progress marker that the trackball came with. The bytes
    /// from before may be half-written, so the save has no undo that would make them play.
    @MainActor
    func testSaveThatEndsAnInterruptedWriteHasNoUndo() async throws {
        let interrupted = interruptedMacroBuffer()
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(interrupted) }
        let undoManager = makeUndoManager()

        let written = await grouped(undoManager) { await session.writeMacros(Self.newMacros, undoManager: undoManager) }

        XCTAssertTrue(written)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.newMacroBytes), "every byte of the interrupted write is zeroed")
        XCTAssertFalse(session.macroWriteWasInterrupted, "saving clears the marker")
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "there is nothing known to go back to")
    }

    /// Restoring a backup and Clear All Macros over half-written macros: they write the macros,
    /// but there is no undo, and no backup can be made of half-written macros.
    @MainActor
    func testRestoreAndClearOverInterruptedMacrosHaveNoUndo() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let backup = try session.makeBackup()
        await firmware.storeMacroBytes(interruptedMacroBuffer())
        await session.reload()
        XCTAssertTrue(session.macroWriteWasInterrupted)
        XCTAssertThrowsError(try session.makeBackup()) { XCTAssertEqual($0 as? BackupError, .macrosInterrupted) }
        let undoManager = makeUndoManager()

        let restored = try await grouped(undoManager) { try await session.restore(backup, undoManager: undoManager) }

        XCTAssertTrue(restored)
        var macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the backup's macros, with the marker cleared")
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "there is nothing known to go back to")

        await firmware.storeMacroBytes(interruptedMacroBuffer())
        await session.reload()
        let cleared = await grouped(undoManager) { await session.clearAllMacros(undoManager: undoManager) }

        XCTAssertTrue(cleared)
        macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer([]))
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "there is nothing known to go back to")
    }

    /// The trackball comes with its macros complete but still marked as being written, so it
    /// plays none of them. A backup with the same macros isn't "nothing to restore": restoring it
    /// writes them, which lets the trackball play them again.
    @MainActor
    func testRestoringMatchingMacrosOverAnInterruptedSaveLetsThemPlay() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let backup = try session.makeBackup()
        await firmware.storeMacroBytes([0xFF], at: Self.lastMacroByte)
        await session.reload()
        XCTAssertTrue(session.macroWriteWasInterrupted)
        XCTAssertEqual(session.usedMacroBytes, backup.macroBytes, "the macros themselves match the backup")
        XCTAssertTrue(session.differences(from: backup).macros)
        XCTAssertFalse(session.differences(from: backup).isEmpty)
        let undoManager = makeUndoManager()

        let restored = try await grouped(undoManager) { try await session.restore(backup, undoManager: undoManager) }

        XCTAssertTrue(restored)
        let macros = await firmware.macroBuffer
        XCTAssertEqual(macros, macroBuffer(Self.oldMacroBytes), "the marker is cleared")
        XCTAssertFalse(session.macroWriteWasInterrupted)
        XCTAssertTrue(session.differences(from: backup).isEmpty)
        undoManager.undo()
        XCTAssertFalse(undoManager.canRedo, "there is nothing known to go back to")
    }

    /// A write fails, and so does reading the device back: what Plooperator shows may be out of
    /// date, so it makes no backup of it until the trackball is read again.
    @MainActor
    func testNoBackupIsMadeWhileAPartMayBeOutOfDate() async throws {
        let (session, firmware, _) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        await firmware.injectFault(.requestLost, command: 0x05)
        await firmware.injectFault(.requestLost, command: 0x12)
        await session.assign(try qmk.evaluate("KC_A"), layer: 0, position: MatrixPosition(row: 0, column: 0),
                             undoManager: nil)
        XCTAssertThrowsError(try session.makeBackup()) { XCTAssertEqual($0 as? BackupError, .outOfDate) }

        await session.reload()
        XCTAssertNoThrow(try session.makeBackup())

        // The macro write fails after 56 bytes, and putting the old macros back and reading the
        // buffer back fail too. The local copy still shows the old macros, without the marker.
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 3, count: 2)
        await firmware.injectFault(.requestLost, command: 0x0E)
        let written = await session.writeMacros([Macro(steps: [.text(String(repeating: "x", count: 100))])])
        XCTAssertFalse(written)
        XCTAssertFalse(session.macroWriteWasInterrupted)
        XCTAssertThrowsError(try session.makeBackup()) { XCTAssertEqual($0 as? BackupError, .outOfDate) }
    }

    /// A key write fails, and so does reading the buttons back: the trackball may lack the change.
    /// A view that reads only `changesMayBeMissing`, and not `isBusy`, must hear of it.
    @MainActor
    func testChangesMayBeMissingIsObservedWhenAKeyWriteCantBeReadBack() async throws {
        let (session, firmware, _) = try await startSession()
        let changed = try qmk.evaluate("KC_A")
        await firmware.injectFault(.requestLost, command: 0x05) // the key write never arrives
        await firmware.injectFault(.requestLost, command: 0x12) // and reading the buttons back fails
        let notified = OSAllocatedUnfairLock(initialState: false)
        let missing = withObservationTracking {
            session.changesMayBeMissing
        } onChange: {
            notified.withLock { $0 = true }
        }
        XCTAssertFalse(missing)

        await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)

        XCTAssertTrue(session.lastError?.contains("Reload from Trackball") ?? false, session.lastError ?? "no error")
        XCTAssertTrue(session.changesMayBeMissing)
        XCTAssertTrue(notified.withLock { $0 }, "an observer of changesMayBeMissing alone is told")
    }

    // MARK: Order, busy state and unplugging

    @MainActor
    func testIsBusyWhileOperationsRunOrWaitForTheirTurn() async throws {
        let (session, firmware, _) = try await startSession()
        let changed = try qmk.evaluate("KC_A")
        XCTAssertFalse(session.isBusy)

        await firmware.holdRequests()
        let assign = await launch {
            await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        XCTAssertTrue(session.isBusy, "busy while a write is out")
        let macroWrite = await launch { await session.writeMacros(Self.newMacros) }
        await firmware.releaseHeldRequests()
        await waitForHeldRequest(firmware)
        XCTAssertTrue(session.isBusy, "busy while the queued write runs")
        await firmware.stopHoldingRequests()
        try await assign.value
        _ = try await macroWrite.value

        XCTAssertFalse(session.isBusy)
    }

    /// A reload reads and writes nothing, so the status doesn't call it saving, even while a
    /// write waits for its turn behind it.
    @MainActor
    func testStatusSaysReadingWhileAReloadHasTheTurn() async throws {
        let (session, firmware, _) = try await startSession()
        let changed = try qmk.evaluate("KC_A")
        XCTAssertEqual(session.statusText, "Connected")

        await firmware.holdRequests()
        let reload = await launch { await session.reload() }
        await waitForHeldRequest(firmware)
        XCTAssertEqual(session.statusText, "Reading…")
        let assign = await launch {
            await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        XCTAssertEqual(session.statusText, "Reading…", "the write waits for its turn")
        await firmware.stopHoldingRequests()
        try await reload.value
        try await assign.value

        XCTAssertEqual(session.statusText, "Connected")
    }

    /// The status follows the turn: the write that has it, then the reload queued behind it.
    @MainActor
    func testStatusFollowsTheTurnFromAWriteToAReload() async throws {
        let (session, firmware, _) = try await startSession()
        let changed = try qmk.evaluate("KC_A")

        await firmware.holdRequests()
        let assign = await launch {
            await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        XCTAssertEqual(session.statusText, "Saving…")
        let reload = await launch { await session.reload() }
        XCTAssertEqual(session.statusText, "Saving…", "the reload waits for its turn")
        await firmware.releaseHeldRequests()
        await waitForHeldRequest(firmware)
        XCTAssertEqual(session.statusText, "Reading…", "the write is done, and the reload has the turn")
        await firmware.stopHoldingRequests()
        try await assign.value
        try await reload.value

        XCTAssertEqual(session.statusText, "Connected")
        XCTAssertEqual(session.saveCounter, 1, "the reload isn't counted as a save")
    }

    @MainActor
    func testOperationsStartedTogetherRunInTheOrderTheyWereStarted() async throws {
        let (session, firmware, _) = try await startSession()
        let first = try qmk.evaluate("KC_A")
        let last = try qmk.evaluate("KC_B")
        let start = await firmware.requests.count

        // The first write is held, so the others are started while it is out.
        await firmware.holdRequests()
        let assignFirst = await launch {
            await session.assign(first, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        let writeMacros = await launch { await session.writeMacros(Self.newMacros) }
        let resetKeymap = await launch { await session.resetKeymap().succeeded }
        let assignLast = await launch {
            await session.assign(last, layer: 7, position: MatrixPosition(row: 0, column: 1), undoManager: nil)
        }
        await firmware.stopHoldingRequests()
        try await assignFirst.value
        let macrosWritten = try await writeMacros.value
        let keymapReset = try await resetKeymap.value
        try await assignLast.value

        XCTAssertTrue(macrosWritten)
        XCTAssertTrue(keymapReset)
        // Name each request after the operation that sends it: each operation's requests must
        // form one run, and the runs must come in the order the operations were started.
        let sent = await requests(to: firmware, since: start)
        let operations = sent.map { request -> String in
            switch request[0] {
            case 0x05 where request[3] == 0: return "first button"
            case 0x05: return "last button"
            case 0x0E, 0x0F: return "macros"
            case 0x06, 0x12: return "reset"
            default: return "other"
            }
        }
        let runs = operations.reduce(into: [String]()) { runs, operation in
            if runs.last != operation { runs.append(operation) }
        }
        XCTAssertEqual(runs, ["first button", "macros", "reset", "last button"])
        var expected = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        expected[index(layer: 7, column: 1)] = last
        let keymap = await firmware.keymap
        XCTAssertEqual(keymap, expected, "the reset came after the first button and before the last")
        XCTAssertEqual(session.keymap, expected)
    }

    @MainActor
    func testNothingIsSentOnceTheTrackballIsUnplugged() async throws {
        let (session, firmware, connection) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let changed = try qmk.evaluate("KC_A")
        let custom = try customKeymap()
        var backup = try session.makeBackup()
        backup.layers[0].keycodes[0] = changed
        var disconnects = 0
        session.onDisconnect = { disconnects += 1 }

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        XCTAssertEqual(disconnects, 1)
        let start = await firmware.requests.count
        let notConnected = "The trackball is not connected."
        await session.assign(changed, layer: 0, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        XCTAssertEqual(session.lastError, notConnected)
        var results: [Bool] = []
        results.append(await session.applyKeymap(custom))
        results.append(await session.writeMacros(Self.newMacros))
        results.append(await session.writeMacroBuffer(Self.newMacroBytes))
        results.append(await session.resetKeymap().succeeded)
        results.append(await session.resetMacros().succeeded)
        results.append(await session.restoreFactoryButtons(undoManager: nil))
        results.append(await session.clearAllMacros(undoManager: nil))
        let restored = try await session.restore(backup, undoManager: nil)
        results.append(restored)
        XCTAssertEqual(results, Array(repeating: false, count: results.count))
        XCTAssertEqual(session.lastError, notConnected)
        session.clearError()
        await session.reload()
        XCTAssertEqual(session.lastError, notConnected)
        session.clearError()
        await session.identify()
        XCTAssertEqual(session.lastError, notConnected)

        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(connection.refusedRequests, [], "nothing was even tried")
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isBusy)
    }

    /// Unplugged while one write is out and another waits for its turn. The write that is out
    /// fails at once, as `RawHIDConnection` fails every pending exchange, and never reaches the
    /// device; the waiting write checks the connection when its turn comes and sends nothing.
    @MainActor
    func testWritesWaitingForTheirTurnWhenTheTrackballIsUnpluggedSendNothing() async throws {
        let (session, firmware, connection) = try await startSession()
        let position = MatrixPosition(row: 0, column: 0)
        let original = try stockKeycode(layer: 7, column: 0)
        let changed = try qmk.evaluate("KC_A")
        await firmware.holdRequests()
        let inFlight = await launch { await session.assign(changed, layer: 7, position: position, undoManager: nil) }
        await waitForHeldRequest(firmware)
        let start = await firmware.requests.count
        let waiting = await launch { await session.writeMacros(Self.newMacros) }

        connection.unplug()
        try await inFlight.value
        let written = try await waiting.value

        XCTAssertFalse(written)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertEqual(session.lastError, "The trackball is not connected.")
        let stored = await firmware.keycode(layer: 7, row: 0, column: 0)
        XCTAssertEqual(stored, original, "the held write never reached the firmware")
        XCTAssertEqual(session.keycode(layer: 7, position: position), original)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "the waiting write sent nothing")
        XCTAssertEqual(connection.refusedRequests, [], "nor tried to, and nothing was read back")
        XCTAssertFalse(session.isBusy)
    }

    /// Unplugged while the macros are being saved: the trackball may hold all of the new macros,
    /// part of them or none, so the notice claims nothing about them, and the edits are still in
    /// the draft.
    @MainActor
    func testUnpluggingDuringAMacroSaveLeavesChangesUnconfirmed() async throws {
        let (session, firmware, connection) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        draft.macros[0] = [MacroDraftStep(.text("hi"))]
        let macros = try XCTUnwrap(draft.savableMacros)

        await firmware.holdRequests()
        let save = await launch { await session.writeMacros(macros) }
        await waitForHeldRequest(firmware)
        connection.unplug()
        let saved = try await save.value

        XCTAssertFalse(saved)
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isBusy)
        XCTAssertTrue(session.changesMayBeMissing)
        XCTAssertFalse(session.macroWriteWasInterrupted, "the local copy still shows the old macros")
        XCTAssertTrue(draft.hasUnsavedEdits(comparedTo: session.macros))
        XCTAssertEqual(DisconnectNotice(session: session, draft: draft).message,
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it. Plooperator still has your macro changes.")
    }

    @MainActor
    func testAChangeWaitingForItsTurnWhenUnpluggedIsUnconfirmed() async throws {
        let (session, firmware, connection) = try await startSession()
        let changed = try qmk.evaluate("KC_A")

        await firmware.holdRequests()
        let reload = await launch { await session.reload() }
        await waitForHeldRequest(firmware)
        let assign = await launch {
            await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        connection.unplug()
        try await reload.value
        try await assign.value

        XCTAssertEqual(session.lastError, "The trackball is not connected.")
        XCTAssertTrue(session.changesMayBeMissing, "the waiting change never reached the trackball")
    }

    /// Reading and blinking change nothing on the trackball. A change tried while it is
    /// unplugged, as an Undo can be, never reaches it.
    @MainActor
    func testOnlyChangesTriedWhileUnpluggedCountAsUnconfirmed() async throws {
        let (session, _, connection) = try await startSession()
        XCTAssertTrue(session.hasReadTrackball)
        let first = try qmk.evaluate("KC_A")
        let second = try qmk.evaluate("KC_B")
        await session.assign(first, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        XCTAssertNil(session.lastError)

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }
        XCTAssertFalse(session.changesMayBeMissing)
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message,
                       "Plug the trackball back in to continue. Your buttons and macros are saved on it, just as Plooperator shows them.")

        await session.reload()
        await session.identify()
        XCTAssertFalse(session.changesMayBeMissing, "reading and blinking change nothing")

        await session.assign(second, layer: 7, position: MatrixPosition(row: 0, column: 1), undoManager: nil)
        XCTAssertTrue(session.changesMayBeMissing)
    }

    /// Undo chosen twice while the trackball is unplugged, before the first Undo's write has
    /// started: each takes a place in line when it is chosen, and each write finds the trackball
    /// gone and gives its place up. Nothing stays busy, and the notice no longer says the
    /// trackball holds what you asked for.
    @MainActor
    func testUndoChosenWhileUnpluggedGivesUpItsPlaceAndIsUnconfirmed() async throws {
        let (session, firmware, connection) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let position = MatrixPosition(row: 0, column: 0)
        let changed = try qmk.evaluate("KC_A")
        let undoManager = makeUndoManager()
        await grouped(undoManager) { await session.assign(changed, layer: 7, position: position, undoManager: undoManager) }
        let written = await grouped(undoManager) { await session.writeMacros(Self.newMacros, undoManager: undoManager) }
        XCTAssertTrue(written)
        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message,
                       "Plug the trackball back in to continue. Your buttons and macros are saved on it, just as Plooperator shows them.")
        let start = await firmware.requests.count

        undoManager.undo()
        undoManager.undo()

        XCTAssertTrue(session.isBusy, "an Undo takes its place in line when it is chosen")
        XCTAssertEqual(session.statusText, "Disconnected")
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message, "Plug the trackball back in to continue.")
        await waitUntil("both Undos give up their places") { !session.isBusy }
        XCTAssertEqual(session.statusText, "Disconnected")
        XCTAssertTrue(session.writeWasCutOff)
        XCTAssertEqual(session.lastError, "The trackball is not connected.")
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message,
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it.")
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(connection.refusedRequests, [], "nothing was even tried")
        XCTAssertEqual(session.keycode(layer: 7, position: position), changed, "Plooperator still shows the changes")
        XCTAssertEqual(session.macroBuffer, macroBuffer(Self.newMacroBytes))
    }

    @MainActor
    func testUnpluggedWithUnsavedMacroEditsSaysPlooperatorStillHasThem() async throws {
        let (session, _, connection) = try await startSession { await $0.storeMacroBytes(Self.oldMacroBytes) }
        let draft = MacroDraft()
        draft.sync(with: session.macros)
        draft.macros[0] = [MacroDraftStep(.text("hi"))]

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        XCTAssertEqual(DisconnectNotice(session: session, draft: draft).message,
                       "Plug the trackball back in to continue. Your macro changes aren't saved on it, but Plooperator still has them. Your buttons are saved on it, just as Plooperator shows them.")
    }

    @MainActor
    func testUnpluggedAfterAnInterruptedMacroSaveSaysTheMacrosDontPlay() async throws {
        let interrupted = interruptedMacroBuffer()
        let (session, _, connection) = try await startSession { await $0.storeMacroBytes(interrupted) }
        XCTAssertTrue(session.macroWriteWasInterrupted)

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        XCTAssertFalse(session.changesMayBeMissing)
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message,
                       "Plug the trackball back in to continue. Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again. Your buttons are saved on it, just as Plooperator shows them.")
    }

    /// A session whose first read failed shows next to nothing of what the trackball holds. In
    /// the app it can still end up disconnected, so the notice claims nothing for it.
    @MainActor
    func testATrackballNeverReadCompletelyGetsNoClaimsWhenUnplugged() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.storeMacroBytes(Self.oldMacroBytes)
        await firmware.injectFault(.requestLost, command: 0x0E) // id_dynamic_keymap_macro_get_buffer
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus,
                                    connection: FakeDeviceConnection(firmware: firmware))
        await session.start()
        guard case .failed = session.phase else { return XCTFail("the first read should fail") }
        XCTAssertFalse(session.hasReadTrackball)
        XCTAssertEqual(DisconnectNotice(session: session, draft: nil).message, "Plug the trackball back in to continue.")
    }

    /// The only test that runs `identify()`: it waits 200 ms after each of its six requests.
    @MainActor
    func testIdentifyTogglesTheLightsAnEvenNumberOfTimesWithoutSaving() async throws {
        let (session, firmware, _) = try await startSession()
        let start = await firmware.requests.count

        await firmware.holdRequests()
        let identify = await launch { await session.identify() }
        await waitForHeldRequest(firmware)
        XCTAssertEqual(session.statusText, "Asking it to blink…", "Blink Lights changes no buttons or macros")
        await firmware.stopHoldingRequests()
        try await identify.value

        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, (0..<6).map { [0x03, 0x05, UInt8($0)] }) // id_set_keyboard_value, id_device_indication
        let indications = await firmware.deviceIndications
        XCTAssertEqual(indications.count % 2, 0, "an even number of toggles leaves the lights as they were")
        XCTAssertEqual(session.saveCounter, 0, "nothing was saved")
        XCTAssertNil(session.lastError)
        XCTAssertFalse(session.isBusy)
        XCTAssertEqual(session.statusText, "Connected")
    }

    // MARK: Helpers

    /// A session on a stock A+ fake, started. `prepare` changes what the fake stores first.
    @MainActor
    private func startSession(
        file: StaticString = #filePath, line: UInt = #line,
        _ prepare: @MainActor (FakeVIAFirmware) async throws -> Void = { _ in }
    ) async throws -> (DeviceSession, FakeVIAFirmware, FakeDeviceConnection) {
        let firmware = try FakeVIAFirmware.aplus()
        try await prepare(firmware)
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.deviceInfo, profile: .aplus, connection: connection)
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return (session, firmware, connection)
    }

    /// An undo manager whose groups the test opens and closes. Registering outside a group
    /// raises, so every call that registers runs inside `grouped(_:_:)` or an explicit group.
    @MainActor
    private func makeUndoManager() -> ActionNamingUndoManager {
        let undoManager = ActionNamingUndoManager()
        undoManager.groupsByEvent = false
        return undoManager
    }

    @MainActor
    private func grouped<T>(_ undoManager: UndoManager, _ body: @MainActor () async throws -> T) async rethrows -> T {
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        return try await body()
    }

    /// Undoes the last group and waits for what it writes. The undo handler writes in a task of
    /// its own, so there is nothing to await; `saves` successful operations mark the end.
    @MainActor
    private func undo(_ undoManager: UndoManager, in session: DeviceSession, saves: Int = 1,
                      file: StaticString = #filePath, line: UInt = #line) async {
        let target = session.saveCounter + saves
        undoManager.undo()
        await waitUntil("the undo is written", file: file, line: line) {
            session.saveCounter >= target && !session.isBusy
        }
    }

    @MainActor
    private func redo(_ undoManager: UndoManager, in session: DeviceSession, saves: Int = 1,
                      file: StaticString = #filePath, line: UInt = #line) async {
        let target = session.saveCounter + saves
        undoManager.redo()
        await waitUntil("the redo is written", file: file, line: line) {
            session.saveCounter >= target && !session.isBusy
        }
    }

    @MainActor
    private func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition() {
            guard clock.now < deadline else {
                return XCTFail("Timed out waiting until \(what).", file: file, line: line)
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Waits until the fake holds a request. If none arrives, fails and lets requests through,
    /// so the test can't hang.
    @MainActor
    private func waitForHeldRequest(_ firmware: FakeVIAFirmware, file: StaticString = #filePath,
                                    line: UInt = #line) async {
        if await firmware.waitForHeldRequest() { return }
        XCTFail("No request reached the fake.", file: file, line: line)
        await firmware.stopHoldingRequests()
    }

    /// Starts `operation` in a task and returns once the task has run as far as it can without
    /// waiting, so a session operation has taken its turn or queued for it. Tasks alone don't
    /// promise to start in the order they were created.
    @MainActor
    private func launch<T: Sendable>(file: StaticString = #filePath, line: UInt = #line,
                                     _ operation: @escaping @MainActor () async throws -> T) async -> Task<T, Error> {
        let started = Flag()
        let task = Task { @MainActor in
            started.isSet = true
            return try await operation()
        }
        await waitUntil("the operation starts", file: file, line: line) { started.isSet }
        return task
    }

    @MainActor
    private func requests(to firmware: FakeVIAFirmware, since count: Int) async -> [[UInt8]] {
        let requests = await firmware.requests
        return Array(requests.dropFirst(count))
    }

    /// A backup of the session's device with other buttons and macros.
    @MainActor
    private func changedBackup(of session: DeviceSession, keymap: [UInt16], macroBytes: [UInt8]) throws -> Backup {
        var backup = try session.makeBackup()
        let keysPerLayer = APlusSourceFixtures.rows * APlusSourceFixtures.columns
        for layer in backup.layers.indices {
            backup.layers[layer].keycodes = Array(keymap[(layer * keysPerLayer)..<((layer + 1) * keysPerLayer)])
            backup.layers[layer].qmk = nil
        }
        backup.macros?.data = Data(macroBytes)
        backup.macros?.summaries = nil
        return backup
    }

    /// The stock keymap with `customKeys` changed.
    private func customKeymap() throws -> [UInt16] {
        var keymap = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        for key in Self.customKeys {
            keymap[index(layer: key.layer, column: key.column)] = try qmk.evaluate(key.keycode)
        }
        return keymap
    }

    /// The stock keymap with the base layer's upper right set to MO(3) and its lower right to
    /// transparent.
    private func mirrorTestKeymap() throws -> [UInt16] {
        var keymap = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        keymap[index(layer: 0, column: 4)] = try qmk.evaluate("MO(3)")
        keymap[index(layer: 0, column: 5)] = try qmk.evaluate("KC_TRNS")
        return keymap
    }

    private func stockKeycode(layer: Int, column: Int) throws -> UInt16 {
        try APlusSourceFixtures.stockKeymapInMatrixOrder()[index(layer: layer, column: column)]
    }

    /// A button's index in matrix order; the A+ has one matrix row.
    private func index(layer: Int, column: Int) -> Int {
        layer * APlusSourceFixtures.rows * APlusSourceFixtures.columns + column
    }

    /// A whole macro buffer: `bytes`, then zeros.
    private func macroBuffer(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: Self.macroBufferSize - bytes.count)
    }

    /// The old macros with their first 28 bytes overwritten, and the last byte still set: a write
    /// that stopped after its first chunk.
    private func interruptedMacroBuffer() -> [UInt8] {
        var buffer = macroBuffer(Self.oldMacroBytes)
        buffer.replaceSubrange(0..<28, with: [UInt8](repeating: UInt8(ascii: "x"), count: 28))
        buffer[Self.lastMacroByte] = 0xFF
        return buffer
    }

    /// `id_dynamic_keymap_set_keycode` for a button in matrix row 0.
    private func keyWrite(_ keycode: UInt16, layer: Int, column: Int) -> [UInt8] {
        [0x05, UInt8(layer), 0x00, UInt8(column), UInt8(keycode >> 8), UInt8(keycode & 0xFF)]
    }

    /// The offset of a buffer request (bytes 1 and 2, big-endian).
    private func offset(of request: [UInt8]) -> Int {
        Int(request[1]) << 8 | Int(request[2])
    }
}

/// Set by a task and read by the test, both on the main actor.
@MainActor
private final class Flag {
    var isSet = false
}

/// Counts the undo actions that get a name. `DeviceSession.registerUndo` names each action it
/// registers, also while registration is turned off, so a test can tell whether an operation
/// tried to register an undo.
@MainActor
private final class ActionNamingUndoManager: UndoManager {
    private(set) var namedActions = 0

    override func setActionName(_ actionName: String) {
        namedActions += 1
        super.setActionName(actionName)
    }
}
