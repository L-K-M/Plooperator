import Foundation

/// VIA command IDs, as defined by `enum via_command_id` in QMK's `quantum/via.h`.
enum VIACommand: UInt8, Sendable {
    case getProtocolVersion = 0x01
    case getKeyboardValue = 0x02
    case setKeyboardValue = 0x03
    case getKeycode = 0x04
    case setKeycode = 0x05
    case resetKeymap = 0x06
    case customSetValue = 0x07
    case customGetValue = 0x08
    case customSave = 0x09
    case eepromReset = 0x0A
    case bootloaderJump = 0x0B
    case macroGetCount = 0x0C
    case macroGetBufferSize = 0x0D
    case macroGetBuffer = 0x0E
    case macroSetBuffer = 0x0F
    case macroReset = 0x10
    case getLayerCount = 0x11
    case keymapGetBuffer = 0x12
    case keymapSetBuffer = 0x13
    case getEncoder = 0x14
    case setEncoder = 0x15
    case unhandled = 0xFF
}

/// Value IDs for `getKeyboardValue` / `setKeyboardValue` (`enum via_keyboard_value_id`).
enum VIAKeyboardValue: UInt8, Sendable {
    case uptime = 0x01
    case layoutOptions = 0x02
    case switchMatrixState = 0x03
    case firmwareVersion = 0x04
    case deviceIndication = 0x05
    case keycodesVersion = 0x06
}

/// Channels for the custom value commands (`enum via_channel_id`).
enum VIAChannel: UInt8, Sendable {
    case custom = 0
    case backlight = 1
    case rgblight = 2
    case rgbMatrix = 3
    case audio = 4
    case ledMatrix = 5
}

enum VIAError: LocalizedError, Equatable {
    /// The firmware answered 0xFF: it does not implement this command or value.
    case unhandled(VIACommand)
    case malformedReply(VIACommand)
    case outOfRange(String)

    var errorDescription: String? {
        switch self {
        case .unhandled(let command): "The trackball's firmware does not support this request (VIA command \(String(format: "0x%02X", command.rawValue)))."
        case .malformedReply(let command): "The trackball sent an unexpected reply (VIA command \(String(format: "0x%02X", command.rawValue)))."
        case .outOfRange(let what): "Out of range: \(what)."
        }
    }
}

/// The byte-level channel VIA runs over. `RawHIDConnection` talks to real hardware; tests use a fake.
protocol VIATransport: Sendable {
    /// Sends one report (at most 32 bytes; zero-padded) and returns the first reply `matches` accepts.
    func exchange(_ request: [UInt8], timeout: Duration,
                  matches: @escaping @Sendable ([UInt8]) -> Bool) async throws -> [UInt8]
}

extension RawHIDConnection: VIATransport {}

/// Typed access to the VIA raw-HID protocol.
///
/// Multi-byte values are big-endian on the wire. Buffer commands carry a 4-byte header
/// (command, offset high, offset low, size), leaving 28 bytes of payload per 32-byte report.
struct VIAClient: Sendable {
    static let maxBufferChunk = 28
    /// For commands that rewrite a whole EEPROM region in one go. QMK only writes the bytes that
    /// change, so they usually answer quickly, but a flash erase on the way can take longer than
    /// the one-second default, and a late reply would report a reset that did happen as failed.
    static let flashWriteTimeout: Duration = .seconds(5)

    let connection: any VIATransport

    // MARK: Device information

    func protocolVersion() async throws -> UInt16 {
        let reply = try await send(.getProtocolVersion, echoing: 0)
        return UInt16(reply[1]) << 8 | UInt16(reply[2])
    }

    func keyboardValue(_ value: VIAKeyboardValue, arguments: [UInt8] = []) async throws -> [UInt8] {
        let reply = try await send(.getKeyboardValue, [value.rawValue] + arguments, echoing: 1 + arguments.count)
        return Array(reply.dropFirst(2))
    }

    func keyboardValue32(_ value: VIAKeyboardValue) async throws -> UInt32 {
        let bytes = try await keyboardValue(value)
        return bytes.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    func layerCount() async throws -> Int {
        Int(try await send(.getLayerCount, echoing: 0)[1])
    }

    // MARK: Keymap

    /// Reads `byteCount` bytes of the dynamic keymap (layer-major, then row, then column;
    /// two big-endian bytes per key) and returns the decoded keycodes.
    func readKeymap(keyCount: Int) async throws -> [UInt16] {
        let bytes = try await readBuffer(.keymapGetBuffer, size: keyCount * 2)
        return stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
    }

    func keycode(layer: Int, row: Int, column: Int) async throws -> UInt16 {
        let reply = try await send(.getKeycode, [UInt8(layer), UInt8(row), UInt8(column)], echoing: 3)
        return UInt16(reply[4]) << 8 | UInt16(reply[5])
    }

    /// Writes one keycode. The firmware persists it to EEPROM immediately.
    func setKeycode(_ keycode: UInt16, layer: Int, row: Int, column: Int) async throws {
        try await send(.setKeycode,
                       [UInt8(layer), UInt8(row), UInt8(column), UInt8(keycode >> 8), UInt8(keycode & 0xFF)],
                       echoing: 5)
    }

    /// Restores the keymap the firmware was compiled with. Macros and other settings are untouched.
    func resetKeymap() async throws {
        try await send(.resetKeymap, echoing: 0, timeout: Self.flashWriteTimeout)
    }

    // MARK: Macros

    func macroCount() async throws -> Int {
        Int(try await send(.macroGetCount, echoing: 0)[1])
    }

    func macroBufferSize() async throws -> Int {
        let reply = try await send(.macroGetBufferSize, echoing: 0)
        return Int(reply[1]) << 8 | Int(reply[2])
    }

    func readMacroBuffer(size: Int) async throws -> [UInt8] {
        try await readBuffer(.macroGetBuffer, size: size)
    }

    func writeMacroBuffer(_ bytes: [UInt8], at offset: Int = 0) async throws {
        try await writeBuffer(.macroSetBuffer, bytes, at: offset)
    }

    /// Zero-fills the whole macro buffer.
    func resetMacros() async throws {
        try await send(.macroReset, echoing: 0, timeout: Self.flashWriteTimeout)
    }

    func setKeyboardValue(_ value: VIAKeyboardValue, arguments: [UInt8] = []) async throws {
        try await send(.setKeyboardValue, [value.rawValue] + arguments, echoing: 1 + arguments.count)
    }

    // MARK: Custom values (lighting channels etc.)

    func customValue(channel: VIAChannel, id: UInt8, length: Int = 1) async throws -> [UInt8] {
        let reply = try await send(.customGetValue, [channel.rawValue, id], echoing: 2)
        return Array(reply[3..<(3 + length)])
    }

    func setCustomValue(channel: VIAChannel, id: UInt8, value: [UInt8]) async throws {
        try await send(.customSetValue, [channel.rawValue, id] + value, echoing: 2 + value.count)
    }

    func saveCustomValues(channel: VIAChannel) async throws {
        try await send(.customSave, [channel.rawValue], echoing: 1)
    }

    // MARK: Maintenance

    // `eepromReset` (0x0A) is only compiled into firmware built with VIA_EEPROM_ALLOW_RESET, and
    // no QMK version implements `bootloaderJump` (0x0B): both answer 0xFF on Ploopy devices, so
    // the client doesn't offer them. `resetKeymap()` + `resetMacros()` cover the reset.

    // MARK: - Plumbing

    /// Sends a command and waits for its reply. QMK replies in place: byte 0 repeats the command
    /// (or is 0xFF if unhandled) and, depending on the command, some argument bytes are echoed
    /// unchanged. Requiring those `echoing` bytes to match pairs replies with requests even if a
    /// late reply to an earlier, timed-out request arrives.
    @discardableResult
    func send(_ command: VIACommand, _ arguments: [UInt8] = [], echoing: Int,
              timeout: Duration = .milliseconds(1000)) async throws -> [UInt8] {
        let request = [command.rawValue] + arguments
        let echoed = Array(arguments.prefix(echoing))
        let reply = try await connection.exchange(request, timeout: timeout) { reply in
            guard reply.count >= RawHIDConnection.reportSize else { return false }
            guard reply[0] == command.rawValue || reply[0] == VIACommand.unhandled.rawValue else { return false }
            return Array(reply[1..<(1 + echoed.count)]) == echoed
        }
        if reply[0] == VIACommand.unhandled.rawValue { throw VIAError.unhandled(command) }
        return reply
    }

    private func readBuffer(_ command: VIACommand, size: Int) async throws -> [UInt8] {
        guard size >= 0, size <= 0xFFFF else { throw VIAError.outOfRange("buffer size \(size)") }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(size)
        var offset = 0
        while offset < size {
            let chunk = min(Self.maxBufferChunk, size - offset)
            let reply = try await send(command, [UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(chunk)], echoing: 3)
            bytes.append(contentsOf: reply[4..<(4 + chunk)])
            offset += chunk
        }
        return bytes
    }

    private func writeBuffer(_ command: VIACommand, _ data: [UInt8], at start: Int) async throws {
        guard start >= 0, start + data.count <= 0xFFFF else { throw VIAError.outOfRange("buffer size \(start + data.count)") }
        var written = 0
        while written < data.count {
            let chunk = min(Self.maxBufferChunk, data.count - written)
            let offset = start + written
            let header = [UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(chunk)]
            try await send(command, header + data[written..<(written + chunk)], echoing: 3 + chunk)
            written += chunk
        }
    }
}
