import XCTest
@testable import Plooperator

/// The bytes `VIAClient` puts on the wire and how it reads replies, against `FakeVIAFirmware`,
/// which answers like `raw_hid_receive` in QMK's `quantum/via.c`.
final class VIAClientTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk

    private func assertThrows<T>(_ expected: VIAError, file: StaticString = #filePath, line: UInt = #line,
                                 _ body: () async throws -> T) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? VIAError, expected, file: file, line: line)
        }
    }

    private func assertOutOfRange<T>(file: StaticString = #filePath, line: UInt = #line,
                                     _ body: () async throws -> T) async {
        do {
            _ = try await body()
            XCTFail("expected an out-of-range error", file: file, line: line)
        } catch {
            guard case .outOfRange? = error as? VIAError else {
                return XCTFail("unexpected \(error)", file: file, line: line)
            }
        }
    }

    /// The buffer-read requests via.c expects: command, offset high, offset low, size (at most 28,
    /// as `size <= 28` in via.c notes; 4 header bytes + 28 = one 32-byte report).
    private func bufferRequests(_ command: UInt8, size: Int) -> [[UInt8]] {
        stride(from: 0, to: size, by: 28).map { offset in
            [command, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(min(28, size - offset))]
        }
    }

    // MARK: Device information

    func testProtocolVersion() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let version = try await VIAClient(connection: firmware).protocolVersion()
        XCTAssertEqual(version, 0x000D) // VIA_PROTOCOL_VERSION
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x01]])
    }

    func testLayerCount() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let layers = try await VIAClient(connection: firmware).layerCount()
        XCTAssertEqual(layers, APlusSourceFixtures.layerCount)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x11]])
    }

    /// 32-bit keyboard values come back big-endian in bytes 2...5.
    func testThirtyTwoBitKeyboardValues() async throws {
        let firmware = FakeVIAFirmware(layerCount: 1, rows: 1, columns: 1, keymap: [0], uptime: 0x1234_5678)
        let client = VIAClient(connection: firmware)
        let keycodesVersion = try await client.keyboardValue32(.keycodesVersion)
        XCTAssertEqual(keycodesVersion, 0x0000_0008) // QMK_KEYCODES_VERSION_BCD, keycodes 0.0.8
        let uptime = try await client.keyboardValue32(.uptime)
        XCTAssertEqual(uptime, 0x1234_5678)
        let firmwareVersion = try await client.keyboardValue(.firmwareVersion)
        XCTAssertEqual(Array(firmwareVersion.prefix(4)), [0, 0, 0, 0])
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x02, 0x06], [0x02, 0x01], [0x02, 0x04]])
    }

    func testDeviceIndication() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        try await VIAClient(connection: firmware).setKeyboardValue(.deviceIndication, arguments: [3])
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x03, 0x05, 0x03]])
        let indications = await firmware.deviceIndications
        XCTAssertEqual(indications, [3])
    }

    // MARK: Keymap

    func testReadsOneKeycode() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let keycode = try await VIAClient(connection: firmware).keycode(layer: 1, row: 0, column: 6)
        XCTAssertEqual(keycode, try qmk.evaluate("TG(LAYER_CONTROL)"))
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x04, 0x01, 0x00, 0x06]])
    }

    func testWritesOneKeycodeBigEndian() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        try await client.setKeycode(try qmk.evaluate("LGUI(KC_C)"), layer: 2, row: 0, column: 3)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x05, 0x02, 0x00, 0x03, 0x08, 0x06]])
        // EEPROM offset ((layer × rows + row) × cols + col) × 2 = 38.
        let stored = await firmware.keymapBytes
        XCTAssertEqual(Array(stored[38...39]), [0x08, 0x06])
        let readBack = try await client.keycode(layer: 2, row: 0, column: 3)
        XCTAssertEqual(readBack, 0x0806)
    }

    func testReadsTheKeymapInChunksOfAtMost28Bytes() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let keymap = try await VIAClient(connection: firmware).readKeymap(keyCount: 64)
        XCTAssertEqual(keymap, try APlusSourceFixtures.stockKeymapInMatrixOrder())
        let requests = await firmware.requests
        XCTAssertEqual(requests, [
            [0x12, 0x00, 0x00, 28], [0x12, 0x00, 28, 28], [0x12, 0x00, 56, 28], [0x12, 0x00, 84, 28],
            [0x12, 0x00, 112, 16],
        ])
    }

    /// Offsets past 255 use both header bytes, high byte first.
    func testBufferOffsetsAreBigEndian() async throws {
        let keymap = (0..<360).map { UInt16(0x1000 + $0) }
        let firmware = FakeVIAFirmware(layerCount: 4, rows: 6, columns: 15, keymap: keymap)
        let read = try await VIAClient(connection: firmware).readKeymap(keyCount: 360)
        XCTAssertEqual(read, keymap)
        let requests = await firmware.requests
        XCTAssertEqual(requests, bufferRequests(0x12, size: 720))
        XCTAssertEqual(requests[10], [0x12, 0x01, 0x18, 28])  // offset 280
        XCTAssertEqual(requests.last, [0x12, 0x02, 0xBC, 20]) // offset 700
    }

    func testResetKeymap() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        try await client.setKeycode(0x0004, layer: 0, row: 0, column: 0)
        try await client.resetKeymap()
        let requests = await firmware.requests
        XCTAssertEqual(requests.last, [0x06])
        let restored = await firmware.keycode(layer: 0, row: 0, column: 0)
        XCTAssertEqual(restored, try qmk.evaluate("MS_BTN1"))
    }

    // MARK: Macros

    func testMacroCountAndBufferSize() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        let count = try await client.macroCount()
        let size = try await client.macroBufferSize()
        XCTAssertEqual(count, 16)
        XCTAssertEqual(size, 3907)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x0C], [0x0D]])
    }

    func testReadsTheWholeMacroBuffer() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let content = (0..<3907).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) }
        await firmware.storeMacroBytes(content)
        let read = try await VIAClient(connection: firmware).readMacroBuffer(size: 3907)
        XCTAssertEqual(read, content)
        let requests = await firmware.requests
        XCTAssertEqual(requests, bufferRequests(0x0E, size: 3907))
        XCTAssertEqual(requests.count, 140)
        XCTAssertEqual(requests.last, [0x0E, 0x0F, 0x34, 15]) // offset 3892, 3907 - 3892 bytes
    }

    func testWritesTheMacroBufferInChunks() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let bytes = (1...60).map { UInt8($0) }
        try await VIAClient(connection: firmware).writeMacroBuffer(bytes)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [
            [0x0F, 0x00, 0x00, 28] + bytes[0..<28],
            [0x0F, 0x00, 28, 28] + bytes[28..<56],
            [0x0F, 0x00, 56, 4] + bytes[56..<60],
        ])
        XCTAssertTrue(requests.allSatisfy { $0.count <= 32 })
        let stored = await firmware.macroBuffer
        XCTAssertEqual(Array(stored.prefix(61)), bytes + [0])
    }

    /// VIA marks a macro write in progress by setting the buffer's last byte, which
    /// `dynamic_keymap_macro_send` checks before running any macro.
    func testWritesAtAnOffset() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        try await client.writeMacroBuffer([0xFF], at: 3906)
        var stored = await firmware.macroBuffer
        XCTAssertEqual(stored.last, 0xFF)
        try await client.writeMacroBuffer([0x61, 0x62], at: 300)
        try await client.writeMacroBuffer([0x00], at: 3906)
        stored = await firmware.macroBuffer
        XCTAssertEqual(Array(stored[300...301]), [0x61, 0x62])
        XCTAssertEqual(stored.last, 0x00)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [
            [0x0F, 0x0F, 0x42, 0x01, 0xFF],
            [0x0F, 0x01, 0x2C, 0x02, 0x61, 0x62],
            [0x0F, 0x0F, 0x42, 0x01, 0x00],
        ])
    }

    func testResetMacros() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.storeMacroBytes([0x61, 0x00, 0x62, 0x00])
        try await VIAClient(connection: firmware).resetMacros()
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x10]])
        let stored = await firmware.macroBuffer
        XCTAssertTrue(stored.allSatisfy { $0 == 0 })
    }

    func testEmptyBuffersNeedNoRequests() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        let macros = try await client.readMacroBuffer(size: 0)
        let keymap = try await client.readKeymap(keyCount: 0)
        try await client.writeMacroBuffer([])
        XCTAssertEqual(macros, [])
        XCTAssertEqual(keymap, [])
        let requests = await firmware.requests
        XCTAssertEqual(requests, [])
    }

    /// Buffer offsets are 16-bit.
    func testBufferRangesBeyondSixteenBitsAreRejected() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        await assertOutOfRange { try await client.readMacroBuffer(size: -1) }
        await assertOutOfRange { try await client.readMacroBuffer(size: 0x10000) }
        await assertOutOfRange { try await client.writeMacroBuffer([1], at: -1) }
        await assertOutOfRange { try await client.writeMacroBuffer([1, 2], at: 0xFFFF) }
        let requests = await firmware.requests
        XCTAssertEqual(requests, [])
    }

    // MARK: Lighting channel

    /// `via_qmk_rgblight_command`: [command, channel 2, value ID, value...].
    func testCustomValuesOnTheRGBLightChannel() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        let brightness = try await client.customValue(channel: .rgblight, id: 1)
        XCTAssertEqual(brightness, [0x80])
        try await client.setCustomValue(channel: .rgblight, id: 1, value: [0x40])
        let color = try await client.customValue(channel: .rgblight, id: 4, length: 2)
        XCTAssertEqual(color, [0x00, 0xFF])
        try await client.saveCustomValues(channel: .rgblight)
        let requests = await firmware.requests
        XCTAssertEqual(requests, [[0x08, 0x02, 0x01], [0x07, 0x02, 0x01, 0x40], [0x08, 0x02, 0x04], [0x09, 0x02]])
        let stored = await firmware.rgblight[1]
        XCTAssertEqual(stored, [0x40])
        let saves = await firmware.rgblightSaves
        XCTAssertEqual(saves, 1)
    }

    // MARK: Errors and reply matching

    func testUnhandledRequestsThrow() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        let client = VIAClient(connection: firmware)
        // id_device_indication can be set but not read.
        await assertThrows(.unhandled(.getKeyboardValue)) { try await client.keyboardValue(.deviceIndication) }
        await assertThrows(.unhandled(.setKeyboardValue)) { try await client.setKeyboardValue(.uptime, arguments: [0]) }
        // Channel 0 reaches the weak via_custom_value_command_kb.
        await assertThrows(.unhandled(.customGetValue)) { try await client.customValue(channel: .custom, id: 1) }
        await assertThrows(.unhandled(.eepromReset)) { try await client.send(.eepromReset, echoing: 0) }
        await assertThrows(.unhandled(.bootloaderJump)) { try await client.send(.bootloaderJump, echoing: 0) }
        await assertThrows(.unhandled(.getEncoder)) { try await client.send(.getEncoder, [0, 0, 0], echoing: 3) }
    }

    /// A late reply to an earlier request, a short report, a reply to another command or an
    /// unhandled reply to another request must not be taken as the answer.
    func testIgnoresRepliesThatDontBelongToTheRequest() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        func report(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: 32 - bytes.count) }
        await firmware.queueStrayReply(report([0x04, 0x00, 0x00, 0x01, 0x12, 0x34]))
        await firmware.queueStrayReply([0x04, 0x00, 0x00, 0x02, 0x12, 0x34])
        await firmware.queueStrayReply(report([0x05, 0x00, 0x00, 0x02, 0x12, 0x34]))
        await firmware.queueStrayReply(report([0xFF, 0x00, 0x00, 0x01]))
        let keycode = try await VIAClient(connection: firmware).keycode(layer: 0, row: 0, column: 2)
        XCTAssertEqual(keycode, try qmk.evaluate("MS_BTN5"))
    }

    func testMissingReplyIsAnError() async throws {
        let firmware = try FakeVIAFirmware.aplus()
        await firmware.dropReplies(1)
        do {
            _ = try await VIAClient(connection: firmware).protocolVersion()
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? HIDConnectionError, .timedOut)
        }
    }
}
