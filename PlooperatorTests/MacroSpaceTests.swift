import XCTest
@testable import Plooperator

/// How many bytes macros can take on the trackball, and which backups' macros it would play,
/// with sessions on `FakeVIAFirmware` and a small macro buffer.
///
/// QMK plays macro n from after the n-th 0x00 in the macro buffer up to the next 0x00, plays no
/// macro numbered at or above its macro count, and none at all while the buffer's last byte,
/// VIA's write-in-progress marker, isn't 0x00 (`dynamic_keymap_macro_send` in
/// `quantum/dynamic_keymap.c`). VIA's own client stores macros as long as the whole buffer: the
/// last macro's end byte is then the buffer's last byte. Expected bytes follow QMK's format:
/// characters as ASCII, each macro ended by 0x00.
@MainActor
final class MacroSpaceTests: XCTestCase {
    private static let info = HIDDeviceInfo(
        id: 0x1_0000_0A2B, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
        versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
        serialNumber: nil, locationID: nil, transport: "USB")

    /// The small firmware's macros share 16 bytes; the last one, at offset 15, is the marker.
    private static let macroCount = 4
    private static let bufferSize = 16
    private static let marker = 15

    /// "abcd", "efg", an empty macro and "hijkl": 12 characters and 4 end bytes fill the buffer.
    private static let fillingMacros = [
        Macro(steps: [.text("abcd")]), Macro(steps: [.text("efg")]), Macro(), Macro(steps: [.text("hijkl")]),
    ]
    private static let fillingBuffer: [UInt8] = Array("abcd".utf8) + [0x00] + Array("efg".utf8) + [0x00, 0x00]
        + Array("hijkl".utf8) + [0x00]
    /// The same with "hijklm" last: one byte more than the buffer has.
    private static let tooLongMacros = [
        Macro(steps: [.text("abcd")]), Macro(steps: [.text("efg")]), Macro(), Macro(steps: [.text("hijklm")]),
    ]
    private static let tooLongBytes: [UInt8] = Array("abcd".utf8) + [0x00] + Array("efg".utf8) + [0x00, 0x00]
        + Array("hijklm".utf8) + [0x00]

    // MARK: Counting

    /// Raw bytes, as a backup or Redo writes them, take what the macros in them take as the
    /// Macros page counts them: up to the last byte that isn't 0x00, and the 0x00 that ends that
    /// macro. Zeros after it take nothing.
    func testStoredSizeOfBytesCountsLikeTheMacrosPage() throws {
        XCTAssertEqual(MacroCodec.storedSize(of: []), 0)
        XCTAssertEqual(MacroCodec.storedSize(of: [0x00, 0x00]), 0)
        XCTAssertEqual(MacroCodec.storedSize(of: [0x00, 0x00, 0x63]), 4, "two empty macros, then one that types c")
        XCTAssertEqual(MacroCodec.storedSize(of: Self.fillingBuffer), 16)
        XCTAssertEqual(MacroCodec.storedSize(of: Array(Self.fillingBuffer.dropLast())), 16, "without the last end byte")
        XCTAssertEqual(MacroCodec.storedSize(of: Self.fillingBuffer + [0x00, 0x00]), 16)
        XCTAssertEqual(MacroCodec.storedSize(of: try MacroCodec.encode(Self.fillingMacros)),
                       draft(of: Self.fillingMacros).usedBytes)
    }

    // MARK: Saving

    /// Macros that fill the buffer exactly save. Only setting and clearing the marker write the
    /// buffer's last byte, which ends up 0x00 as the last macro's end byte, and QMK finds every
    /// macro whole.
    func testMacrosThatFillTheBufferExactlySave() async throws {
        let (session, firmware) = try await startSession()
        let draft = draft(of: Self.fillingMacros)
        XCTAssertEqual(draft.usedBytes, 16)
        XCTAssertEqual(session.macroSpace, 16, "the Macros page shows 16 of 16 bytes")
        let start = await firmware.requests.count

        let written = await session.writeMacros(Self.fillingMacros)

        XCTAssertTrue(written)
        XCTAssertNil(session.lastError)
        let stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Self.fillingBuffer)
        XCTAssertEqual(stored.last, 0x00, "the firmware plays the macros")
        assertQMKSends(["abcd", "efg", "", "hijkl"], from: stored)
        let bufferWrites = await requests(to: firmware, since: start).filter { $0[0] == 0x0F }
        XCTAssertEqual(bufferWrites.first, [0x0F, 0x00, 0x0F, 0x01, 0xFF], "the marker is set first")
        XCTAssertEqual(bufferWrites.last, [0x0F, 0x00, 0x0F, 0x01, 0x00], "and cleared last")
        XCTAssertEqual(bufferWrites.filter { writes($0, byteAt: Self.marker) }.count, 2,
                       "no other write touches the last byte")
        XCTAssertEqual(session.macros, Self.fillingMacros, "the last macro is read whole")
        XCTAssertFalse(session.macroWriteWasInterrupted)
        XCTAssertFalse(session.macrosAreUncertain)
        XCTAssertEqual(session.macroSpaceUsed, 16)
    }

    /// After VIA, or a restore, filled the buffer exactly, the Macros page doesn't call the macros
    /// too long, and an edit that keeps their size saves.
    func testAnEditToMacrosThatFillTheBufferSaves() async throws {
        let (session, firmware) = try await startSession { await $0.storeMacroBytes(Self.fillingBuffer) }
        XCTAssertEqual(session.macros, Self.fillingMacros)
        let draft = draft(of: session.macros)
        XCTAssertEqual(draft.usedBytes, 16)
        XCTAssertLessThanOrEqual(draft.usedBytes, session.macroSpace, "not too long")
        var edited = Self.fillingMacros
        edited[1] = Macro(steps: [.text("xyz")])

        let written = await session.writeMacros(edited)

        XCTAssertTrue(written)
        XCTAssertNil(session.lastError)
        let stored = await firmware.macroBuffer
        XCTAssertEqual(stored.last, 0x00)
        assertQMKSends(["abcd", "xyz", "", "hijkl"], from: stored)
        XCTAssertEqual(session.macros, edited)
    }

    /// One byte more than the buffer has is refused before anything is sent, with the numbers
    /// the Macros page shows: 17 of 16 bytes, too long by 1 byte. Raw bytes, as Redo writes
    /// them, are refused the same way, with or without the last macro's end byte.
    func testOneByteMoreIsRefusedBeforeAnythingIsWritten() async throws {
        let (session, firmware) = try await startSession { await $0.storeMacroBytes(Self.fillingBuffer) }
        let draft = draft(of: Self.tooLongMacros)
        XCTAssertEqual(draft.usedBytes, 17)
        XCTAssertEqual(session.macroSpace, 16)
        XCTAssertEqual(MacroFormat.bytes(draft.usedBytes - session.macroSpace), "1 byte", "too long by 1 byte")
        let refusal = "The macros need 17 bytes but the trackball only has room for 16."
        let start = await firmware.requests.count

        let written = await session.writeMacros(Self.tooLongMacros)

        XCTAssertFalse(written)
        XCTAssertEqual(session.lastError, refusal)
        for bytes in [Self.tooLongBytes, Array(Self.tooLongBytes.dropLast())] {
            session.clearError()
            let rawWritten = await session.writeMacroBuffer(bytes)
            XCTAssertFalse(rawWritten)
            XCTAssertEqual(session.lastError, refusal)
        }
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "nothing is written")
        let stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Self.fillingBuffer)
    }

    /// The Macros page and Settings & Info count the same bytes, out of the same space: the whole
    /// buffer.
    func testTheMacrosPageAndSettingsAndInfoAgree() async throws {
        let cases: [(buffer: [UInt8], used: Int)] = [([], 0), (Array("ab".utf8) + [0x00], 3), (Self.fillingBuffer, 16)]
        for (buffer, used) in cases {
            let (session, _) = try await startSession { await $0.storeMacroBytes(buffer) }
            let draft = draft(of: session.macros)
            XCTAssertEqual(draft.usedBytes, used, "\(buffer)")
            XCTAssertEqual(session.macroSpaceUsed, draft.usedBytes, "\(buffer)")
            XCTAssertEqual(session.macroSpace, 16, "\(buffer)")
            XCTAssertEqual(MacroFormat.space(used: session.macroSpaceUsed, capacity: session.macroSpace),
                           "\(used) of 16 bytes used")
        }
    }

    /// Saving from the Macros page and restoring a backup accept the same macros: those that
    /// fill the buffer exactly, and not one byte more. Both refusals give the same numbers, and
    /// both come before anything is written.
    func testSaveAndRestoreAcceptTheSameSizes() async throws {
        let (session, firmware) = try await startSession()
        var fitting = try session.makeBackup()
        fitting.macros?.data = Data(Self.fillingBuffer.dropLast()) // A backup leaves out the last end byte.
        var tooLong = fitting
        tooLong.macros?.data = Data(Self.tooLongBytes.dropLast())
        let start = await firmware.requests.count

        XCTAssertThrowsError(try tooLong.validate(for: session.backupTarget)) { error in
            XCTAssertEqual(error as? BackupError, .macrosTooLarge(needed: 17, capacity: 16))
            XCTAssertEqual(error.localizedDescription, "The backup's macros need 17 bytes, but the trackball only has room for 16.")
        }
        do {
            _ = try await session.restore(tooLong, undoManager: nil)
            XCTFail("expected the backup to be refused")
        } catch {
            XCTAssertEqual(error as? BackupError, .macrosTooLarge(needed: 17, capacity: 16))
        }
        let saved = await session.writeMacros(Self.tooLongMacros)
        XCTAssertFalse(saved)
        XCTAssertEqual(session.lastError, "The macros need 17 bytes but the trackball only has room for 16.")
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "nothing is written")

        let written = await session.writeMacros(Self.fillingMacros)
        XCTAssertTrue(written)
        var stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Self.fillingBuffer)
        let cleared = await session.clearAllMacros(undoManager: nil)
        XCTAssertTrue(cleared)
        XCTAssertNoThrow(try fitting.validate(for: session.backupTarget))
        let restoreStart = await firmware.requests.count

        let restored = try await session.restore(fitting, undoManager: nil)

        XCTAssertTrue(restored)
        stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Self.fillingBuffer, "the restore leaves what the save left")
        assertQMKSends(["abcd", "efg", "", "hijkl"], from: stored)
        let bufferWrites = await requests(to: firmware, since: restoreStart).filter { $0[0] == 0x0F }
        XCTAssertEqual(bufferWrites.filter { writes($0, byteAt: Self.marker) },
                       [[0x0F, 0x00, 0x0F, 0x01, 0xFF], [0x0F, 0x00, 0x0F, 0x01, 0x00]],
                       "only setting and clearing the marker write the last byte")
        XCTAssertEqual(session.macros, Self.fillingMacros)
        XCTAssertTrue(session.differences(from: fitting).isEmpty)
    }

    /// A save of macros that fill the buffer, cut off before the marker is cleared, leaves the
    /// marker set, so QMK plays nothing rather than macros without their last end byte.
    /// Plooperator shows the macros without the marker and counts them as before, doesn't treat
    /// them as a state to go back to, and saving again lets the trackball play them.
    func testAnInterruptedSaveOfMacrosThatFillTheBufferLeavesTheMarkerSet() async throws {
        let (session, firmware) = try await startSession()
        // The marker is set and the data written; the request that clears the marker never
        // arrives, and neither does the first one of putting the old macros back.
        await firmware.injectFault(.requestLost, command: 0x0F, skipping: 2, count: 2)

        let written = await session.writeMacros(Self.fillingMacros)

        XCTAssertFalse(written)
        var stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Array(Self.fillingBuffer.prefix(Self.marker)) + [0xFF])
        assertQMKSends(["", "", "", ""], from: stored)
        XCTAssertTrue(session.macroWriteWasInterrupted)
        XCTAssertTrue(session.macrosAreUncertain)
        XCTAssertEqual(session.macros, Self.fillingMacros, "the marker isn't a character of the last macro")
        XCTAssertEqual(session.macroSpaceUsed, 16)

        let saved = await session.writeMacros(Self.fillingMacros)

        XCTAssertTrue(saved)
        stored = await firmware.macroBuffer
        XCTAssertEqual(stored, Self.fillingBuffer)
        assertQMKSends(["abcd", "efg", "", "hijkl"], from: stored)
        XCTAssertFalse(session.macroWriteWasInterrupted)
        XCTAssertFalse(session.macrosAreUncertain)
    }

    // MARK: Backups for firmware with fewer macros

    /// A backup with a macro numbered past the trackball's last one is refused like the other
    /// mismatches: when the file is opened, and when it is restored anyway (a dialog confirmed
    /// while something else changed the trackball), before anything is written.
    func testABackupWithAMacroTheTrackballWouldntPlayIsRefused() async throws {
        let (session, firmware) = try await startSession()
        // From an A+ with 16 macros, where Macro 5 types "x".
        let backup = try makeBackup(macroCount: 16, bufferSize: 3907, macroBytes: [0x00, 0x00, 0x00, 0x00, 0x00, 0x78])
        let refusal = BackupError.tooManyMacros(lastMacro: 5, device: 4)
        XCTAssertEqual(refusal.localizedDescription,
                       "The backup's macros go up to Macro 5, but the trackball only has Macro 0 to Macro 3. It was probably made with different firmware.")
        XCTAssertEqual(session.backupTarget.macroCount, 4)
        XCTAssertThrowsError(try backup.validate(for: session.backupTarget)) { XCTAssertEqual($0 as? BackupError, refusal) }

        let file = try backupFile(backup)
        let flow = BackupFlow()
        flow.importFinished(.success(file), session: session)
        XCTAssertEqual(flow.notice?.title, "Couldn't Open the Backup")
        XCTAssertEqual(flow.notice?.message, refusal.localizedDescription)
        XCTAssertNil(flow.confirmation, "nothing is offered to restore")

        let start = await firmware.requests.count
        do {
            _ = try await session.restore(backup, undoManager: nil)
            XCTFail("expected the backup to be refused")
        } catch {
            XCTAssertEqual(error as? BackupError, refusal)
        }
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "nothing is written")
    }

    /// Only macros that aren't empty need a number the trackball has, whatever number of macros
    /// the backup's firmware had.
    func testMacrosUpToTheTrackballsLastOneFit() throws {
        var target = Backup.Target(profileID: DeviceProfile.aplus.id, deviceName: DeviceProfile.aplus.name,
                                   layerCount: APlusSourceFixtures.layerCount, keysPerLayer: 8, macroCount: 4,
                                   macroBufferSize: Self.bufferSize)
        // Macro 0 types "a" and Macro 3 types "d"; Macros 4 to 15 are empty.
        let upToMacro3 = try makeBackup(macroCount: 16, bufferSize: 3907, macroBytes: [0x61, 0x00, 0x00, 0x00, 0x64])
        XCTAssertNoThrow(try upToMacro3.validate(for: target))
        // Macro 4 types "e".
        let upToMacro4 = try makeBackup(macroCount: 16, bufferSize: 3907, macroBytes: [0x61, 0x00, 0x00, 0x00, 0x00, 0x65])
        XCTAssertThrowsError(try upToMacro4.validate(for: target)) {
            XCTAssertEqual($0 as? BackupError, .tooManyMacros(lastMacro: 4, device: 4))
        }

        target.macroCount = 1
        XCTAssertThrowsError(try upToMacro3.validate(for: target)) {
            XCTAssertEqual($0.localizedDescription,
                           "The backup's macros go up to Macro 3, but the trackball only has Macro 0. It was probably made with different firmware.")
        }
    }

    /// Firmware built with no macros (`DYNAMIC_KEYMAP_MACRO_COUNT` 0) can still report a macro
    /// buffer, but plays no macro: a backup with macros is refused as for firmware without a
    /// buffer, and one without macros still restores.
    func testABackupWithMacrosIsRefusedByFirmwareWithoutMacros() async throws {
        let (session, firmware) = try await startSession(macroCount: 0)
        XCTAssertEqual(session.macroBufferSize, Self.bufferSize)
        XCTAssertEqual(session.backupTarget.macroCount, 0)
        let backup = try makeBackup(macroCount: Self.macroCount, bufferSize: Self.bufferSize, macroBytes: Array("ab".utf8))
        XCTAssertThrowsError(try backup.validate(for: session.backupTarget)) {
            XCTAssertEqual($0 as? BackupError, .macrosNotSupported)
        }

        let file = try backupFile(backup)
        let flow = BackupFlow()
        flow.importFinished(.success(file), session: session)
        XCTAssertEqual(flow.notice?.title, "Couldn't Open the Backup")
        XCTAssertEqual(flow.notice?.message, BackupError.macrosNotSupported.localizedDescription)

        let start = await firmware.requests.count
        do {
            _ = try await session.restore(backup, undoManager: nil)
            XCTFail("expected the backup to be refused")
        } catch {
            XCTAssertEqual(error as? BackupError, .macrosNotSupported)
        }
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [], "nothing is written")

        let withoutMacros = try makeBackup(macroCount: Self.macroCount, bufferSize: Self.bufferSize, macroBytes: [])
        XCTAssertNoThrow(try withoutMacros.validate(for: session.backupTarget))
    }

    /// Bytes after the firmware's last macro, which it never plays, stay in a backup because
    /// they are in the buffer (`usedMacroBytes`). They aren't a macro, so the backup still
    /// restores to the trackball it came from, and to one like it.
    func testABackupWithBytesAfterTheLastMacroStillValidates() async throws {
        // Five strings for four macros: QMK plays "a" to "d", never "e".
        let strings: [UInt8] = [0x61, 0x00, 0x62, 0x00, 0x63, 0x00, 0x64, 0x00, 0x65, 0x00]
        let (session, _) = try await startSession { await $0.storeMacroBytes(strings) }
        let backup = try Backup.decode(session.makeBackup().encoded(), for: session.backupTarget)
        XCTAssertEqual(backup.macros?.count, 4)
        XCTAssertEqual(backup.macroBytes, Array(strings.dropLast()), "the backup keeps the fifth string")
        XCTAssertTrue(session.differences(from: backup).isEmpty)

        let (other, otherFirmware) = try await startSession()
        XCTAssertNoThrow(try backup.validate(for: other.backupTarget))
        let restored = try await other.restore(backup, undoManager: nil)

        XCTAssertTrue(restored)
        let stored = await otherFirmware.macroBuffer
        XCTAssertEqual(stored, strings + [UInt8](repeating: 0, count: Self.bufferSize - strings.count))
        assertQMKSends(["a", "b", "c", "d"], from: stored)
    }

    // MARK: Helpers

    /// A session on an A+ whose firmware has `macroCount` macros in a 16-byte buffer, started.
    /// `prepare` changes what the fake stores first.
    private func startSession(
        macroCount: Int = MacroSpaceTests.macroCount, file: StaticString = #filePath, line: UInt = #line,
        _ prepare: @MainActor (FakeVIAFirmware) async throws -> Void = { _ in }
    ) async throws -> (DeviceSession, FakeVIAFirmware) {
        let firmware = FakeVIAFirmware(layerCount: APlusSourceFixtures.layerCount, rows: APlusSourceFixtures.rows,
                                       columns: APlusSourceFixtures.columns,
                                       keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder(),
                                       macroCount: macroCount, macroBufferSize: Self.bufferSize)
        try await prepare(firmware)
        let session = DeviceSession(info: Self.info, profile: .aplus, connection: FakeDeviceConnection(firmware: firmware))
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return (session, firmware)
    }

    /// A Macros page draft of `macros`, unedited.
    private func draft(of macros: [Macro]) -> MacroDraft {
        let draft = MacroDraft()
        draft.sync(with: macros)
        return draft
    }

    /// A backup of the stock A+ buttons, from firmware with `macroCount` macros in a buffer of
    /// `bufferSize` bytes that starts with `macroBytes`.
    private func makeBackup(macroCount: Int, bufferSize: Int, macroBytes: [UInt8]) throws -> Backup {
        try Backup.make(profile: .aplus, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
                        protocolVersion: 0x000D, keycodesVersion: 0x0000_0008, layerCount: APlusSourceFixtures.layerCount,
                        keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder(), macroCount: macroCount,
                        macroBufferSize: bufferSize,
                        macroBuffer: macroBytes + [UInt8](repeating: 0, count: bufferSize - macroBytes.count),
                        date: Date(timeIntervalSince1970: 1_796_760_900))
    }

    /// `backup` in a JSON file, as the open panel hands it over. The file is deleted after the test.
    private func backupFile(_ backup: Backup) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacroSpaceTests-\(UUID().uuidString).json")
        try backup.encoded().write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func requests(to firmware: FakeVIAFirmware, since count: Int) async -> [[UInt8]] {
        let requests = await firmware.requests
        return Array(requests.dropFirst(count))
    }

    /// Whether `request` is a macro buffer write (`id_dynamic_keymap_macro_set_buffer`: offset in
    /// bytes 1 and 2, big-endian, and size in byte 3) that writes the byte at `offset`.
    private func writes(_ request: [UInt8], byteAt offset: Int) -> Bool {
        guard request.count >= 4, request[0] == 0x0F else { return false }
        let start = Int(request[1]) << 8 | Int(request[2])
        return (start..<(start + Int(request[3]))).contains(offset)
    }

    /// Checks what QMK sends for each macro number from 0 on, as text.
    private func assertQMKSends(_ texts: [String], from buffer: [UInt8],
                                file: StaticString = #filePath, line: UInt = #line) {
        let sent = texts.indices.map { qmkSends(macro: $0, from: buffer) }
        XCTAssertEqual(sent, texts.map { Array($0.utf8) }, file: file, line: line)
    }

    /// The bytes QMK sends for macro `id` (`dynamic_keymap_macro_send`), written independently
    /// of Plooperator's decoder. Nothing plays while the buffer's last byte isn't 0x00, or for a
    /// number at or above the macro count, or if fewer than `id` 0x00 bytes come before the end
    /// of the buffer. Otherwise macro n starts after the n-th 0x00 and ends at the next one; a
    /// byte past the end of the buffer reads as 0x00 (`nvm_dynamic_keymap_macro_read_byte`).
    private func qmkSends(macro id: Int, from buffer: [UInt8], macroCount: Int = MacroSpaceTests.macroCount) -> [UInt8] {
        guard id < macroCount, buffer.last == 0x00 else { return [] }
        func byte(_ offset: Int) -> UInt8 { offset < buffer.count ? buffer[offset] : 0x00 }
        var offset = 0
        var toSkip = id
        while toSkip > 0 {
            guard offset < buffer.count else { return [] }
            if byte(offset) == 0x00 { toSkip -= 1 }
            offset += 1
        }
        var sent: [UInt8] = []
        while byte(offset) != 0x00 {
            sent.append(byte(offset))
            offset += 1
        }
        return sent
    }
}
