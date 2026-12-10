import Foundation

/// One device's buttons and macros as a versioned JSON file.
///
/// Restoring uses only the numbers: the keycodes of every layer and the raw macro bytes. The
/// QMK names, layer and button names and macro summaries are there for people reading the file.
/// Settings the firmware keeps to itself (on the A+: DPI, left-handed mode, scroll types and so
/// on) can't be read over VIA, so they aren't part of a backup. Neither is anything that
/// identifies the person or the unit, such as the USB serial number.
struct Backup: Codable, Equatable, Sendable {
    static let formatIdentifier = "ch.lkmc.Plooperator.backup"
    /// What `format` says in backups saved before the app was renamed from Bearing to
    /// Plooperator. They are read like current backups.
    private static let formerFormatIdentifier = "ch.lkmc.Bearing.backup"
    static let currentVersion = 1

    var format: String
    var version: Int
    /// When the backup was made, to the second. Stored as ISO 8601.
    var created: Date
    var device: Device
    var firmware: Firmware
    var layerCount: Int
    var keysPerLayer: Int
    /// Button names in matrix order, for people reading the file. Ignored when restoring.
    var buttons: [String]?
    var layers: [Layer]
    /// The macro buffer; nil if the firmware has no macros.
    var macros: Macros?

    struct Device: Codable, Equatable, Sendable {
        /// `DeviceProfile.id`, e.g. "ploopy-aplus". Backups only restore to the same profile.
        var profile: String
        var name: String
        var vendorID: Int
        var productID: Int
    }

    struct Firmware: Codable, Equatable, Sendable {
        var viaProtocol: Int
        /// QMK keycodes version, e.g. "0.0.8"; nil if the firmware didn't report one.
        var keycodesVersion: String?
    }

    struct Layer: Codable, Equatable, Sendable {
        var layer: Int
        /// The layer's name in Plooperator, e.g. "Control". Ignored when restoring.
        var name: String?
        /// 16-bit QMK keycodes in matrix order.
        var keycodes: [UInt16]
        /// The QMK name of each keycode, e.g. "TG(2)". Ignored when restoring.
        var qmk: [String]?
    }

    struct Macros: Codable, Equatable, Sendable {
        /// How many macros the firmware has.
        var count: Int
        /// The firmware's macro buffer size in bytes, including the last byte, which stays zero.
        var bufferSize: Int
        /// The used part of the buffer: everything up to its last non-zero byte (base64 in JSON).
        var data: Data
        /// A one-line summary of each macro that isn't empty. Ignored when restoring.
        var summaries: [Summary]?

        struct Summary: Codable, Equatable, Sendable {
            var macro: Int
            var summary: String
        }
    }

    /// What a backup has to match to be restored: the connected device.
    struct Target: Equatable, Sendable {
        var profileID: String
        var deviceName: String
        var layerCount: Int
        var keysPerLayer: Int
        /// How many macros the device plays; 0 if it has none.
        var macroCount: Int
        /// The device's macro buffer size in bytes; 0 if it has no macros.
        var macroBufferSize: Int
    }

    /// How a device differs from a backup.
    struct Differences: Equatable, Sendable {
        /// Keys, counted over all layers, whose keycode differs.
        var buttons: Int
        /// The layers with at least one such key.
        var layers: [Int]
        /// Whether the macro bytes differ. False if the backup has no macros.
        var macros: Bool
        /// Whether the device's buttons may differ from what Plooperator last read (a write failed,
        /// and so did reading them back), so it can't tell which ones differ. Restoring then
        /// writes every button, and `buttons` and `layers` count only what it can see.
        var buttonsAreUncertain = false

        var isEmpty: Bool { buttons == 0 && !macros && !buttonsAreUncertain }
    }
}

// MARK: - Making a backup

extension Backup {
    /// Builds a backup from the values read from a device.
    ///
    /// - Throws: `BackupError.incomplete` if the keymap doesn't have `layerCount` full layers.
    static func make(profile: DeviceProfile, vendorID: Int, productID: Int, protocolVersion: UInt16,
                     keycodesVersion: UInt32?, layerCount: Int, keymap: [UInt16], macroCount: Int,
                     macroBufferSize: Int, macroBuffer: [UInt8], date: Date) throws -> Backup {
        let keysPerLayer = profile.keyCount
        guard layerCount > 0, keysPerLayer > 0, keymap.count == layerCount * keysPerLayer else {
            throw BackupError.incomplete
        }
        let describer = KeyDescriber(profile: profile)
        let layers = (0..<layerCount).map { layer in
            let keycodes = Array(keymap[(layer * keysPerLayer)..<((layer + 1) * keysPerLayer)])
            return Layer(layer: layer, name: profile.layerInfo(layer).name, keycodes: keycodes,
                         qmk: keycodes.map { describer.describe($0).qmkName })
        }
        var macros: Macros?
        if macroBufferSize > 1 {
            let bytes = usedMacroBytes(macroBuffer, bufferSize: macroBufferSize)
            let summaries = MacroCodec.decode(bytes, count: macroCount).enumerated().compactMap { index, macro in
                MacroCodec.summary(macro, limit: 200).map { Macros.Summary(macro: index, summary: $0) }
            }
            macros = Macros(count: macroCount, bufferSize: macroBufferSize, data: Data(bytes), summaries: summaries)
        }
        return Backup(
            format: formatIdentifier,
            version: currentVersion,
            created: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)),
            device: Device(profile: profile.id, name: profile.name, vendorID: vendorID, productID: productID),
            firmware: Firmware(viaProtocol: Int(protocolVersion), keycodesVersion: keycodesVersion.map(keycodesVersionString)),
            layerCount: layerCount,
            keysPerLayer: keysPerLayer,
            buttons: buttonNames(profile),
            layers: layers,
            macros: macros
        )
    }

    /// The part of a macro buffer worth keeping: everything up to its last non-zero byte. The
    /// buffer's last byte is left out, because the firmware needs it to stay zero. This is what
    /// a backup keeps, not the space the macros take, which includes the last macro's end byte
    /// (`DeviceSession.macroSpaceUsed`).
    static func usedMacroBytes(_ buffer: [UInt8], bufferSize: Int) -> [UInt8] {
        let usable = buffer.prefix(max(0, bufferSize - 1))
        return trimmingTrailingZeros(Array(usable))
    }

    /// QMK's BCD version (0xMMmmpppp) as text, e.g. 0x00000008 → "0.0.8".
    static func keycodesVersionString(_ bcd: UInt32) -> String {
        [bcd >> 24, (bcd >> 16) & 0xFF, bcd & 0xFFFF].map { String($0, radix: 16) }.joined(separator: ".")
    }

    private static func buttonNames(_ profile: DeviceProfile) -> [String] {
        (0..<profile.keyCount).map { index in
            let position = MatrixPosition(row: index / profile.columns, column: index % profile.columns)
            return profile.buttons.first { $0.position == position }?.name ?? "No button (\(position))"
        }
    }

    private static func trimmingTrailingZeros(_ bytes: [UInt8]) -> [UInt8] {
        Array(bytes.prefix((bytes.lastIndex { $0 != 0 } ?? -1) + 1))
    }
}

// MARK: - Contents

extension Backup {
    /// All layers' keycodes in matrix order (layer-major), as the device stores them.
    var keymap: [UInt16] { layers.flatMap(\.keycodes) }

    /// The macro bytes to write, without trailing zeros; nil if the backup has no macros.
    var macroBytes: [UInt8]? {
        macros.map { Self.trimmingTrailingZeros(Array($0.data)) }
    }

    /// How a device's keymap and macro buffer differ from this backup.
    func differences(keymap current: [UInt16], macroBuffer: [UInt8], macroBufferSize: Int) -> Differences {
        let target = keymap
        let changed = target.indices.filter { !current.indices.contains($0) || current[$0] != target[$0] }
        var layers: [Int] = []
        for index in changed where layers.last != index / keysPerLayer {
            layers.append(index / keysPerLayer)
        }
        let macros = macroBytes.map { $0 != Self.usedMacroBytes(macroBuffer, bufferSize: macroBufferSize) } ?? false
        return Differences(buttons: changed.count, layers: layers, macros: macros)
    }
}

// MARK: - JSON

extension Backup {
    /// Pretty-printed JSON with ISO 8601 dates and base64 macro data.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Reads a backup and checks that it is complete and consistent.
    ///
    /// - Throws: `BackupError` with a message for people.
    static func decode(_ data: Data) throws -> Backup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dateDecoder in
            let container = try dateDecoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: .iso8601) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date.")
        }
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == formatIdentifier || header.format == formerFormatIdentifier else {
            throw BackupError.notABackup
        }
        guard let version = header.version, version >= 1 else {
            throw BackupError.damaged("its format version is missing")
        }
        guard version <= currentVersion else { throw BackupError.newerVersion(version) }
        var backup: Backup
        do {
            backup = try decoder.decode(Backup.self, from: data)
        } catch let error as DecodingError {
            throw BackupError.damaged(describe(error))
        }
        backup.format = formatIdentifier
        try backup.checkConsistency()
        return backup
    }

    /// Reads a backup and checks that it can be restored to `target`.
    static func decode(_ data: Data, for target: Target) throws -> Backup {
        let backup = try decode(data)
        try backup.validate(for: target)
        return backup
    }

    /// Checks that the backup fits `target`: the same device model, layers and keys, a macro
    /// number on the device for every macro that isn't empty, and enough macro space.
    func validate(for target: Target) throws {
        guard device.profile == target.profileID else {
            throw BackupError.differentDevice(backup: device.name, connected: target.deviceName)
        }
        guard layerCount == target.layerCount else {
            throw BackupError.differentLayerCount(backup: layerCount, device: target.layerCount)
        }
        guard keysPerLayer == target.keysPerLayer else {
            throw BackupError.differentKeyCount(backup: keysPerLayer, device: target.keysPerLayer)
        }
        guard let macros, let bytes = macroBytes, !bytes.isEmpty else { return }
        guard target.macroBufferSize > 1 else { throw BackupError.macrosNotSupported }
        // Only the macros the backup's own firmware had count: bytes after its last macro, which
        // the backup keeps because they are in the buffer, were never played.
        if let lastMacro = MacroCodec.split(bytes, count: macros.count).lastIndex(where: { !$0.isEmpty }),
           lastMacro >= target.macroCount {
            // QMK ignores macro numbers at or above its count (`dynamic_keymap_macro_send`).
            guard target.macroCount > 0 else { throw BackupError.macrosNotSupported }
            throw BackupError.tooManyMacros(lastMacro: lastMacro, device: target.macroCount)
        }
        // The restore writes all of `bytes`, even any after the last macro, and clearing the
        // write-in-progress marker writes the end byte after them, which can be the last byte.
        let size = MacroCodec.storedSize(of: bytes)
        guard size <= target.macroBufferSize else {
            throw BackupError.macrosTooLarge(needed: size, capacity: target.macroBufferSize)
        }
    }

    /// The fields read before anything else, so that other files and newer formats get a
    /// clear message instead of a decoding error.
    private struct Header: Decodable {
        var format: String?
        var version: Int?

        private enum CodingKeys: String, CodingKey { case format, version }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            format = try? container.decodeIfPresent(String.self, forKey: .format)
            version = try? container.decodeIfPresent(Int.self, forKey: .version)
        }
    }

    private func checkConsistency() throws {
        guard (1...32).contains(layerCount) else { throw BackupError.damaged("it has \(layerCount) layers") }
        guard keysPerLayer > 0, keysPerLayer <= 0x7FFF / layerCount else {
            throw BackupError.damaged("it has \(keysPerLayer) keys per layer")
        }
        guard layers.count == layerCount else {
            throw BackupError.damaged("it lists \(layers.count) layers instead of \(layerCount)")
        }
        for (index, layer) in layers.enumerated() {
            guard layer.layer == index else { throw BackupError.damaged("its layers are out of order") }
            guard layer.keycodes.count == keysPerLayer else {
                throw BackupError.damaged("layer \(index) has \(layer.keycodes.count) keys instead of \(keysPerLayer)")
            }
        }
        if let macros {
            // VIA reports the macro count in one byte and the buffer size in two (via.c,
            // id_dynamic_keymap_macro_get_count and _get_buffer_size). `validate(for:)` splits
            // the data into `count` macros, so a larger count must not get that far.
            guard (0...Int(UInt8.max)).contains(macros.count),
                  (0...Int(UInt16.max)).contains(macros.bufferSize) else {
                throw BackupError.damaged("its macro sizes are invalid")
            }
            guard MacroCodec.storedSize(of: [UInt8](macros.data)) <= macros.bufferSize else {
                throw BackupError.damaged("its macros need more bytes than the macro space it was saved from")
            }
        }
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            "“\(path(context.codingPath + [key]))” is missing"
        case .valueNotFound(_, let context):
            "“\(path(context.codingPath))” is empty"
        case .typeMismatch(_, let context), .dataCorrupted(let context):
            context.codingPath.isEmpty ? "it isn't valid JSON" : "“\(path(context.codingPath))” has an invalid value"
        @unknown default:
            "it can't be read"
        }
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        keys.map { key in key.intValue.map(String.init) ?? key.stringValue }.joined(separator: " › ")
    }
}

// MARK: - Errors

enum BackupError: LocalizedError, Equatable {
    /// The device's keymap hasn't been read completely.
    case incomplete
    case notABackup
    case newerVersion(Int)
    /// The file is a backup but can't be used; the detail completes "The backup file is damaged: …".
    case damaged(String)
    case differentDevice(backup: String, connected: String)
    case differentLayerCount(backup: Int, device: Int)
    case differentKeyCount(backup: Int, device: Int)
    case macrosTooLarge(needed: Int, capacity: Int)
    case macrosNotSupported
    /// A macro the trackball wouldn't play isn't empty: `lastMacro` is the number of the backup's
    /// last macro that isn't, and the trackball has `device` macros, numbered from 0.
    case tooManyMacros(lastMacro: Int, device: Int)
    /// A macro save didn't finish, so the macros may be half-written.
    case macrosInterrupted
    /// A write failed and couldn't be read back, so the local copy may be out of date.
    case outOfDate

    var errorDescription: String? {
        switch self {
        case .incomplete:
            "Plooperator hasn't finished reading the trackball. Try again in a moment."
        case .notABackup:
            "This file isn't a Plooperator backup."
        case .newerVersion:
            "This backup was made by a newer version of Plooperator. Update Plooperator to restore it."
        case .damaged(let detail):
            "The backup file is damaged: \(detail)."
        case .differentDevice(let backup, let connected) where backup == connected:
            "This backup was made for a different kind of “\(backup)”, so it can't be restored to this one."
        case .differentDevice(let backup, let connected):
            "This backup is for “\(backup)”, not for “\(connected)”."
        case .differentLayerCount(let backup, let device):
            "The backup has \(backup) layers, but the trackball has \(device). It was probably made with different firmware."
        case .differentKeyCount(let backup, let device):
            "The backup has \(backup) buttons per layer, but the trackball has \(device). It was probably made with different firmware."
        case .macrosTooLarge(let needed, let capacity):
            "The backup's macros need \(needed.formatted()) bytes, but the trackball only has room for \(capacity.formatted())."
        case .macrosNotSupported:
            "The backup contains macros, but the trackball's firmware doesn't support macros."
        case .tooManyMacros(let lastMacro, let device):
            "The backup's macros go up to Macro \(lastMacro), but the trackball only has \(device == 1 ? "Macro 0" : "Macro 0 to Macro \(device - 1)"). It was probably made with different firmware."
        case .macrosInterrupted:
            "Saving the macros to the trackball didn't finish, so they may be incomplete, and the trackball plays none of them until they're saved again. Check them on the Macros page and save them, then back up."
        case .outOfDate:
            "A change didn't reach the trackball, and Plooperator couldn't read it back afterwards, so what it shows may be out of date. Choose Trackball › Reload from Trackball, then back up."
        }
    }
}
