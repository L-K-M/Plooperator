import Foundation
@testable import Plooperator

/// Answers VIA requests the way QMK does for the stock A+ build: `raw_hid_receive` in
/// `quantum/via.c` (protocol 0x000D) with `quantum/dynamic_keymap.c` and
/// `quantum/nvm/eeprom/nvm_dynamic_keymap.c`. Each reply is the 32-byte request sent back with
/// values filled in, or with 0xFF in byte 0 when the command or value isn't handled. Command and
/// value IDs are spelled out from `quantum/via.h` instead of using the app's enums.
actor FakeVIAFirmware: VIATransport {
    enum Failure: Error, Equatable {
        case requestTooLong(Int)
    }

    /// How `injectFault(_:command:skipping:count:)` breaks a request.
    enum Fault: Sendable {
        /// The request never reaches the firmware: nothing is stored and nothing answers.
        case requestLost
        /// The firmware carries the request out, but its answer never arrives.
        case replyLost
        /// The firmware answers 0xFF without carrying the request out, as for a command it lacks.
        case unhandled
    }

    static let reportSize = 32

    let layerCount: Int
    let rows: Int
    let columns: Int
    let macroCount: Int
    /// `VIA_PROTOCOL_VERSION`.
    private(set) var protocolVersion: UInt16 = 0x000D
    /// `timer_read32()`.
    let uptime: UInt32
    /// `VIA_FIRMWARE_VERSION`, 0 unless a keyboard defines it.
    let firmwareVersion: UInt32 = 0
    /// `QMK_KEYCODES_VERSION_BCD` for keycodes 0.0.8.
    let keycodesVersion: UInt32 = 0x0000_0008

    /// The dynamic keymap in EEPROM: matrix order, two big-endian bytes per key.
    private(set) var keymapBytes: [UInt8]
    private(set) var macroBuffer: [UInt8]
    private(set) var layoutOptions: UInt32 = 0
    /// The `via_qmk_rgblight_*` values by value ID (1 brightness, 2 effect, 3 speed, 4 color).
    private(set) var rgblight: [UInt8: [UInt8]] = [1: [0x80], 2: [0x01], 3: [0x00], 4: [0x00, 0xFF]]
    private(set) var rgblightSaves = 0
    /// Arguments of every `id_device_indication` set.
    private(set) var deviceIndications: [UInt8] = []
    /// Every request, as the client passed it (before zero padding).
    private(set) var requests: [[UInt8]] = []

    private let compiledKeymap: [UInt16]
    private var strayReplies: [[UInt8]] = []
    private var repliesToDrop = 0
    private var faults: [(command: UInt8, fault: Fault, skip: Int, remaining: Int)] = []
    private var isHoldingRequests = false
    private var heldRequests: [(number: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var heldRequestCount = 0

    init(layerCount: Int, rows: Int, columns: Int, keymap: [UInt16], macroCount: Int = 16,
         macroBufferSize: Int = 3907, uptime: UInt32 = 0x0001_E240) {
        self.layerCount = layerCount
        self.rows = rows
        self.columns = columns
        self.macroCount = macroCount
        self.uptime = uptime
        compiledKeymap = keymap
        keymapBytes = Self.bytes(of: keymap)
        macroBuffer = [UInt8](repeating: 0, count: macroBufferSize)
    }

    /// The stock A+: 8 layers of a 1×8 matrix, 16 macros in 3907 bytes (as reported by the device).
    static func aplus() throws -> FakeVIAFirmware {
        FakeVIAFirmware(layerCount: APlusSourceFixtures.layerCount, rows: APlusSourceFixtures.rows,
                        columns: APlusSourceFixtures.columns, keymap: try APlusSourceFixtures.stockKeymapInMatrixOrder())
    }

    // MARK: Test controls

    /// Delivers `reply` ahead of the answer to the next request, like a late answer to an
    /// earlier request that timed out.
    func queueStrayReply(_ reply: [UInt8]) {
        strayReplies.append(reply)
    }

    /// Swallows the next `count` answers, as if the device never replied.
    func dropReplies(_ count: Int) {
        repliesToDrop += count
    }

    /// Breaks requests with command ID `command`: the next `skipping` of them go through as
    /// usual, then `count` fail as `fault` says. Faults for the same command apply in the order
    /// they were injected.
    func injectFault(_ fault: Fault, command: UInt8, skipping: Int = 0, count: Int = 1) {
        precondition(skipping >= 0 && count > 0)
        faults.append((command, fault, skipping, count))
    }

    /// Makes requests wait before the firmware sees them (they are recorded in `requests` on
    /// arrival), so a test can look at the app while an exchange is out. They wait until
    /// `releaseHeldRequests()` or `stopHoldingRequests()`, whatever their timeout: the test
    /// decides when they go through. A request whose task is cancelled while it waits (the
    /// connection gave up on it) never reaches the firmware.
    func holdRequests() {
        isHoldingRequests = true
    }

    /// Answers `id_get_protocol_version` with `version` from now on.
    func setProtocolVersion(_ version: UInt16) {
        protocolVersion = version
    }

    /// Waits until a request is being held. Returns false if none arrives within `timeout`.
    func waitForHeldRequest(timeout: Duration = .seconds(5)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while heldRequests.isEmpty {
            guard clock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return true
    }

    /// Lets the requests being held through. Requests that arrive later are held again.
    func releaseHeldRequests() {
        let released = heldRequests
        heldRequests = []
        for request in released { request.continuation.resume() }
    }

    private func releaseHeldRequest(_ number: Int) {
        guard let index = heldRequests.firstIndex(where: { $0.number == number }) else { return }
        heldRequests.remove(at: index).continuation.resume()
    }

    /// Lets every request through, from now on too.
    func stopHoldingRequests() {
        isHoldingRequests = false
        releaseHeldRequests()
    }

    func storeMacroBytes(_ bytes: [UInt8], at offset: Int = 0) {
        macroBuffer.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
    }

    /// Replaces the stored keymap (matrix order), as earlier writes would have.
    func storeKeymap(_ keymap: [UInt16]) {
        precondition(keymap.count == layerCount * rows * columns)
        keymapBytes = Self.bytes(of: keymap)
    }

    func storeKeycode(_ keycode: UInt16, layer: Int, row: Int, column: Int) {
        let index = ((layer * rows + row) * columns + column) * 2
        keymapBytes[index] = UInt8(keycode >> 8)
        keymapBytes[index + 1] = UInt8(keycode & 0xFF)
    }

    func keycode(layer: Int, row: Int, column: Int) -> UInt16 {
        let index = ((layer * rows + row) * columns + column) * 2
        return UInt16(keymapBytes[index]) << 8 | UInt16(keymapBytes[index + 1])
    }

    /// Every stored keycode, in matrix order.
    var keymap: [UInt16] {
        stride(from: 0, to: keymapBytes.count - 1, by: 2).map {
            UInt16(keymapBytes[$0]) << 8 | UInt16(keymapBytes[$0 + 1])
        }
    }

    // MARK: VIATransport

    func exchange(_ request: [UInt8], timeout: Duration,
                  matches: @escaping @Sendable ([UInt8]) -> Bool) async throws -> [UInt8] {
        // A request whose sender already gave up (the connection was closed or unplugged on
        // its way here) never arrives.
        try Task.checkCancellation()
        requests.append(request)
        guard request.count <= Self.reportSize else { throw Failure.requestTooLong(request.count) }
        if isHoldingRequests {
            let number = heldRequestCount
            heldRequestCount += 1
            await withTaskCancellationHandler {
                await withCheckedContinuation { heldRequests.append((number, $0)) }
            } onCancel: {
                Task { await self.releaseHeldRequest(number) }
            }
            if Task.isCancelled { throw CancellationError() }
        }
        var report = request + [UInt8](repeating: 0, count: Self.reportSize - request.count)
        let fault = takeFault(for: report[0])
        switch fault {
        case .requestLost?:
            break
        case .unhandled?:
            report[0] = 0xFF
        case .replyLost?, nil:
            receive(&report)
        }
        var arriving = strayReplies
        strayReplies = []
        if fault == .requestLost || fault == .replyLost {
            // Nothing answers this request.
        } else if repliesToDrop > 0 {
            repliesToDrop -= 1
        } else {
            arriving.append(report)
        }
        guard let reply = arriving.first(where: matches) else { throw HIDConnectionError.timedOut }
        return reply
    }

    /// The injected fault for the next request with command ID `command`, if any.
    private func takeFault(for command: UInt8) -> Fault? {
        guard let index = faults.firstIndex(where: { $0.command == command }) else { return nil }
        guard faults[index].skip == 0 else {
            faults[index].skip -= 1
            return nil
        }
        let fault = faults[index].fault
        faults[index].remaining -= 1
        if faults[index].remaining == 0 { faults.remove(at: index) }
        return fault
    }

    // MARK: Firmware

    /// `raw_hid_receive`: `data[0]` is the command ID, `data[1...]` the command data.
    private func receive(_ data: inout [UInt8]) {
        switch data[0] {
        case 0x01: // id_get_protocol_version
            data[1] = UInt8(protocolVersion >> 8)
            data[2] = UInt8(protocolVersion & 0xFF)
        case 0x02: // id_get_keyboard_value
            switch data[1] {
            case 0x01: put(uptime, into: &data)              // id_uptime
            case 0x02: put(layoutOptions, into: &data)       // id_layout_options
            case 0x03: break                                 // id_switch_matrix_state: zeros unless VIA_INSECURE
            case 0x04: put(firmwareVersion, into: &data)     // id_firmware_version
            case 0x06: put(keycodesVersion, into: &data)     // id_keycodes_version
            default: data[0] = 0xFF
            }
        case 0x03: // id_set_keyboard_value
            switch data[1] {
            case 0x02: layoutOptions = data[2...5].reduce(0) { $0 << 8 | UInt32($1) }
            case 0x05: deviceIndications.append(data[2])     // id_device_indication
            default: data[0] = 0xFF
            }
        case 0x04: // id_dynamic_keymap_get_keycode
            let value = storedKeycode(layer: Int(data[1]), row: Int(data[2]), column: Int(data[3]))
            data[4] = UInt8(value >> 8)
            data[5] = UInt8(value & 0xFF)
        case 0x05: // id_dynamic_keymap_set_keycode
            let (layer, row, column) = (Int(data[1]), Int(data[2]), Int(data[3]))
            if layer < layerCount, row < rows, column < columns {
                let index = ((layer * rows + row) * columns + column) * 2
                keymapBytes[index] = data[4]
                keymapBytes[index + 1] = data[5]
            }
        case 0x06: // id_dynamic_keymap_reset
            keymapBytes = Self.bytes(of: compiledKeymap)
        case 0x07, 0x08, 0x09: // id_custom_set_value, id_custom_get_value, id_custom_save
            customValue(&data)
        case 0x0C: // id_dynamic_keymap_macro_get_count
            data[1] = UInt8(macroCount)
        case 0x0D: // id_dynamic_keymap_macro_get_buffer_size
            data[1] = UInt8(macroBuffer.count >> 8)
            data[2] = UInt8(macroBuffer.count & 0xFF)
        case 0x0E: // id_dynamic_keymap_macro_get_buffer
            read(from: macroBuffer, into: &data)
        case 0x0F: // id_dynamic_keymap_macro_set_buffer
            write(&macroBuffer, from: data)
        case 0x10: // id_dynamic_keymap_macro_reset
            macroBuffer = [UInt8](repeating: 0, count: macroBuffer.count)
        case 0x11: // id_dynamic_keymap_get_layer_count
            data[1] = UInt8(layerCount)
        case 0x12: // id_dynamic_keymap_get_buffer
            read(from: keymapBytes, into: &data)
        case 0x13: // id_dynamic_keymap_set_buffer
            write(&keymapBytes, from: data)
        default:
            // Includes id_eeprom_reset (needs VIA_EEPROM_ALLOW_RESET), id_bootloader_jump and the
            // encoder commands (need ENCODER_MAP_ENABLE), none of which the A+ build has.
            data[0] = 0xFF
        }
    }

    /// `via_custom_value_command`: the A+ has RGBLIGHT_ENABLE, so channel 2 goes to
    /// `via_qmk_rgblight_command`; everything else reaches the weak
    /// `via_custom_value_command_kb`, which answers 0xFF.
    private func customValue(_ data: inout [UInt8]) {
        guard data[1] == 0x02 else {
            data[0] = 0xFF
            return
        }
        let id = data[2]
        switch data[0] {
        case 0x07:
            if let current = rgblight[id] { rgblight[id] = Array(data[3..<(3 + current.count)]) }
        case 0x08:
            if let current = rgblight[id] { data.replaceSubrange(3..<(3 + current.count), with: current) }
        default:
            rgblightSaves += 1
        }
    }

    private func storedKeycode(layer: Int, row: Int, column: Int) -> UInt16 {
        guard layer < layerCount, row < rows, column < columns else { return 0 } // KC_NO
        return keycode(layer: layer, row: row, column: column)
    }

    /// Buffer reads: offset in bytes 1-2 (big-endian), size in byte 3, data from byte 4. Bytes
    /// past the end of the buffer read as 0x00. The firmware trusts the size; the fake stops at
    /// the end of the report instead of overrunning it.
    private func read(from buffer: [UInt8], into data: inout [UInt8]) {
        let offset = Int(data[1]) << 8 | Int(data[2])
        let size = min(Int(data[3]), Self.reportSize - 4)
        for index in 0..<size {
            data[4 + index] = offset + index < buffer.count ? buffer[offset + index] : 0
        }
    }

    /// Buffer writes: bytes past the end of the buffer are ignored.
    private func write(_ buffer: inout [UInt8], from data: [UInt8]) {
        let offset = Int(data[1]) << 8 | Int(data[2])
        let size = min(Int(data[3]), Self.reportSize - 4)
        for index in 0..<size where offset + index < buffer.count {
            buffer[offset + index] = data[4 + index]
        }
    }

    private func put(_ value: UInt32, into data: inout [UInt8]) {
        data[2] = UInt8(value >> 24)
        data[3] = UInt8((value >> 16) & 0xFF)
        data[4] = UInt8((value >> 8) & 0xFF)
        data[5] = UInt8(value & 0xFF)
    }

    private static func bytes(of keymap: [UInt16]) -> [UInt8] {
        keymap.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }
}
