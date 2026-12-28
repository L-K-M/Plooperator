import XCTest
@testable import Plooperator

final class BackupTests: XCTestCase {
    private let profile = DeviceProfile.aplus
    /// 2026-12-08T20:15:00Z.
    private let date = Date(timeIntervalSince1970: 1_796_760_900)
    /// Macro 0 types "Hi", macro 1 presses ⌘C.
    private let macroBytes: [UInt8] = [0x48, 0x69, 0x00, 0x01, 0x02, 0xE3, 0x01, 0x01, 0x06, 0x01, 0x03, 0xE3]

    private var factoryKeymap: [UInt16] { profile.factoryKeymap ?? [] }

    private var target: Backup.Target {
        Backup.Target(profileID: profile.id, deviceName: profile.name, layerCount: 8, keysPerLayer: 8,
                      macroCount: 16, macroBufferSize: 3907)
    }

    private func makeBackup(keymap: [UInt16]? = nil, macroBuffer: [UInt8]? = nil, macroBufferSize: Int = 3907,
                            date: Date? = nil) throws -> Backup {
        let buffer = macroBuffer ?? macroBytes + Array(repeating: 0, count: macroBufferSize - macroBytes.count)
        return try Backup.make(profile: profile, vendorID: 0x5043, productID: 0x81DB, protocolVersion: 13,
                               keycodesVersion: 0x0000_0008, layerCount: 8, keymap: keymap ?? factoryKeymap,
                               macroCount: 16, macroBufferSize: macroBufferSize, macroBuffer: buffer,
                               date: date ?? self.date)
    }

    // MARK: Round trip

    func testRoundTrip() throws {
        let backup = try makeBackup()
        let decoded = try Backup.decode(backup.encoded(), for: target)
        XCTAssertEqual(decoded, backup)
        XCTAssertEqual(decoded.keymap, factoryKeymap)
        XCTAssertEqual(decoded.macroBytes, macroBytes)
        XCTAssertEqual(decoded.created, date)
    }

    func testEveryLayerPreservesItsOwnRawKeycodes() throws {
        // Give every position a distinct value, including transparent and unknown keycodes.
        var keymap = (0..<64).map { UInt16($0) * 0x0400 }
        keymap[1] = 0x0001
        keymap[63] = 0xFFFF
        let backup = try makeBackup(keymap: keymap)
        let decoded = try Backup.decode(backup.encoded(), for: target)

        XCTAssertEqual(decoded.keymap, keymap)
        XCTAssertEqual(decoded.layers.count, 8)
        for (index, layer) in decoded.layers.enumerated() {
            let start = index * 8
            XCTAssertEqual(layer.keycodes, Array(keymap[start..<(start + 8)]), "layer \(index)")
        }
        let buffer = macroBytes + Array(repeating: 0, count: 3907 - macroBytes.count)
        XCTAssertTrue(decoded.differences(keymap: keymap, macroBuffer: buffer, macroBufferSize: 3907).isEmpty)
    }

    func testRoundTripDropsFractionsOfSeconds() throws {
        let backup = try makeBackup(date: date.addingTimeInterval(0.75))
        XCTAssertEqual(backup.created, date)
        XCTAssertEqual(try Backup.decode(backup.encoded()), backup)
    }

    func testContentsForPeople() throws {
        let backup = try makeBackup()
        XCTAssertEqual(backup.format, "ch.lkmc.Plooperator.backup")
        XCTAssertEqual(backup.version, 1)
        XCTAssertEqual(backup.device, Backup.Device(profile: "ploopy-aplus", name: "Ploopy A+ Trackball",
                                                    vendorID: 0x5043, productID: 0x81DB))
        XCTAssertEqual(backup.firmware, Backup.Firmware(viaProtocol: 13, keycodesVersion: "0.0.8"))
        XCTAssertEqual(backup.buttons?.first, "Lower left")
        XCTAssertEqual(backup.layers[0].name, "Base")
        XCTAssertEqual(backup.layers[2].name, "Control")
        XCTAssertEqual(backup.layers[0].qmk, ["MS_BTN1", "MS_BTN4", "MS_BTN5", "PKC_DRAG_SCROLL", "MS_BTN2",
                                              "MS_BTN3", "PKC_GESTURE", "TG(2)"])
        XCTAssertEqual(backup.macros?.count, 16)
        XCTAssertEqual(backup.macros?.bufferSize, 3907)
        XCTAssertEqual(backup.macros?.summaries, [.init(macro: 0, summary: "“Hi”"), .init(macro: 1, summary: "⌘C")])

        let json = try XCTUnwrap(String(data: backup.encoded(), encoding: .utf8))
        XCTAssertTrue(json.contains("\"created\" : \"2026-12-08T20:15:00Z\""), json)
        XCTAssertTrue(json.contains("\"data\" : \"SGkAAQLjAQEGAQPj\""), json)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["format", "version", "created", "device", "firmware", "layerCount",
                                          "keysPerLayer", "buttons", "layers", "macros"])
        let device = try XCTUnwrap(object["device"] as? [String: Any])
        XCTAssertEqual(Set(device.keys), ["profile", "name", "vendorID", "productID"])
    }

    func testMakeKeepsOnlyTheUsedMacroBytes() throws {
        // A write that stopped halfway leaves 0xFF in the last byte, which the firmware owns.
        var buffer = macroBytes + Array(repeating: 0, count: 3907 - macroBytes.count)
        buffer[3906] = 0xFF
        let backup = try makeBackup(macroBuffer: buffer)
        XCTAssertEqual(backup.macroBytes, macroBytes)
        XCTAssertNoThrow(try backup.validate(for: target))
    }

    func testMakeWithoutMacroSupport() throws {
        let backup = try makeBackup(macroBuffer: [], macroBufferSize: 0)
        XCTAssertNil(backup.macros)
        XCTAssertNil(backup.macroBytes)
        var noMacros = target
        noMacros.macroBufferSize = 0
        XCTAssertNoThrow(try Backup.decode(backup.encoded(), for: noMacros))
    }

    func testMakeRejectsAnIncompleteKeymap() {
        XCTAssertThrowsError(try makeBackup(keymap: Array(factoryKeymap.dropLast()))) { error in
            XCTAssertEqual(error as? BackupError, .incomplete)
        }
    }

    // MARK: Validation

    func testRejectsFilesThatArentBackups() throws {
        assertThrows(.notABackup) { try Backup.decode(Data("not JSON".utf8)) }
        assertThrows(.notABackup) { try Backup.decode(Data("[1, 2, 3]".utf8)) }
        assertThrows(.notABackup) { try Backup.decode(Data(#"{"name": "Ploopy A+ Trackball"}"#.utf8)) }
        let wrongFormat = try mutated(makeBackup()) { $0["format"] = "com.example.other" }
        assertThrows(.notABackup) { try Backup.decode(wrongFormat) }
    }

    func testReadsBackupsSavedBeforeTheRename() throws {
        // Plooperator was called Bearing before, and its backups said so in `format`.
        let backup = try makeBackup()
        let saved = try mutated(backup) { $0["format"] = "ch.lkmc.Bearing.backup" }
        let decoded = try Backup.decode(saved, for: target)
        XCTAssertEqual(decoded, backup)
        XCTAssertEqual(decoded.format, Backup.formatIdentifier)
    }

    func testRejectsNewerVersions() throws {
        let newer = try mutated(makeBackup()) { $0["version"] = 2 }
        assertThrows(.newerVersion(2)) { try Backup.decode(newer) }
        let missing = try mutated(makeBackup()) { $0["version"] = nil }
        assertDamaged { try Backup.decode(missing) }
    }

    func testRejectsOtherDevices() throws {
        var other = target
        other.profileID = "via-5043-1234"
        other.deviceName = "Ploopy Adept"
        let data = try makeBackup().encoded()
        assertThrows(.differentDevice(backup: "Ploopy A+ Trackball", connected: "Ploopy Adept")) {
            try Backup.decode(data, for: other)
        }
    }

    func testRejectsADifferentLayerCount() throws {
        var fewerLayers = target
        fewerLayers.layerCount = 4
        let data = try makeBackup().encoded()
        assertThrows(.differentLayerCount(backup: 8, device: 4)) { try Backup.decode(data, for: fewerLayers) }
    }

    func testRejectsADifferentKeyCount() throws {
        var fewerKeys = target
        fewerKeys.keysPerLayer = 6
        let data = try makeBackup().encoded()
        assertThrows(.differentKeyCount(backup: 8, device: 6)) { try Backup.decode(data, for: fewerKeys) }
    }

    func testRejectsMacrosThatDontFit() throws {
        var smallBuffer = target
        smallBuffer.macroBufferSize = 10
        let data = try makeBackup().encoded()
        assertThrows(.macrosTooLarge(needed: 13, capacity: 10)) { try Backup.decode(data, for: smallBuffer) }
        var noMacros = target
        noMacros.macroBufferSize = 0
        assertThrows(.macrosNotSupported) { try Backup.decode(data, for: noMacros) }
        // A buffer exactly the right size: 12 bytes plus the firmware's final zero.
        var exact = target
        exact.macroBufferSize = 13
        XCTAssertNoThrow(try Backup.decode(data, for: exact))
    }

    func testEmptyMacrosRestoreToFirmwareWithoutMacros() throws {
        let backup = try makeBackup(macroBuffer: [UInt8](repeating: 0, count: 64))
        XCTAssertEqual(backup.macroBytes, [])
        var noMacros = target
        noMacros.macroBufferSize = 0
        let restored = try Backup.decode(backup.encoded(), for: noMacros)
        let differences = restored.differences(keymap: restored.keymap, macroBuffer: [], macroBufferSize: 0)
        XCTAssertFalse(differences.macros)
        XCTAssertTrue(differences.isEmpty)
    }

    /// VIA reports the macro count in one byte and the buffer size in two, so a backup with a
    /// larger count or size is damaged. Rejecting the count also keeps validation from splitting
    /// the data into that many macros: a count of a billion would allocate a billion empty ones.
    func testRejectsMacroCountsAndSizesVIACantReport() throws {
        let backup = try makeBackup()
        let count = try mutated(backup) { Self.changeMacros(in: &$0) { $0["count"] = 256 } }
        assertDamaged { try Backup.decode(count) }
        let size = try mutated(backup) { Self.changeMacros(in: &$0) { $0["bufferSize"] = 65_536 } }
        assertDamaged { try Backup.decode(size) }
        let huge = try mutated(backup) { Self.changeMacros(in: &$0) { $0["count"] = 1_000_000_000 } }
        assertDamaged { try Backup.decode(huge, for: target) }
        // The largest values VIA can report are fine.
        let largest = try mutated(backup) {
            Self.changeMacros(in: &$0) { $0["count"] = 255; $0["bufferSize"] = 65_535 }
        }
        XCTAssertNoThrow(try Backup.decode(largest))
    }

    func testRejectsDamagedFiles() throws {
        let backup = try makeBackup()
        let changes: [(inout [String: Any]) -> Void] = [
            { $0["layers"] = nil },
            { $0["layerCount"] = 7 },
            { $0["layerCount"] = 0 },
            { $0["created"] = "yesterday" },
            { Self.changeLayer(3, in: &$0) { $0["keycodes"] = [1, 1, 1] } },
            { Self.changeLayer(3, in: &$0) { $0["keycodes"] = [1, 1, 1, 1, 1, 1, 1, 70_000] } },
            { Self.changeLayer(3, in: &$0) { $0["keycodes"] = [1, 1, 1, 1, 1, 1, 1, -1] } },
            { Self.changeLayer(3, in: &$0) { $0["layer"] = 4 } },
            { Self.changeMacros(in: &$0) { $0["data"] = "not base64!" } },
            { Self.changeMacros(in: &$0) { $0["bufferSize"] = 5 } },
            { $0["keysPerLayer"] = Int.max },
            { $0["keysPerLayer"] = 0 },
            { $0["layerCount"] = 33 },
            { Self.changeMacros(in: &$0) { $0["bufferSize"] = -1 } },
        ]
        for change in changes {
            let data = try mutated(backup, change)
            assertDamaged { try Backup.decode(data) }
        }
    }

    func testDamagedFilesSayWhatIsWrong() throws {
        let data = try mutated(makeBackup()) { Self.changeLayer(3, in: &$0) { $0["keycodes"] = [1, 1, 1] } }
        XCTAssertThrowsError(try Backup.decode(data)) { error in
            XCTAssertEqual(error.localizedDescription, "The backup file is damaged: layer 3 has 3 keys instead of 8.")
        }
    }

    func testRestoresFromTheNumbersOnly() throws {
        let data = try mutated(makeBackup()) { object in
            object["buttons"] = nil
            Self.changeLayer(0, in: &object) { layer in
                layer["qmk"] = ["KC_A", "KC_B"]
                layer["name"] = "Renamed"
            }
            Self.changeLayer(1, in: &object) { layer in
                layer["qmk"] = nil
                layer["name"] = nil
            }
            Self.changeMacros(in: &object) { $0["summaries"] = nil }
        }
        let decoded = try Backup.decode(data, for: target)
        XCTAssertEqual(decoded.keymap, factoryKeymap)
        XCTAssertEqual(decoded.macroBytes, macroBytes)
    }

    // MARK: Stored sample

    /// A version 1 backup as Plooperator writes it. If this stops decoding, older backups can't be
    /// restored any more.
    private let storedSample = #"""
    {
      "format" : "ch.lkmc.Plooperator.backup",
      "version" : 1,
      "created" : "2026-12-08T20:15:00Z",
      "device" : {
        "profile" : "ploopy-aplus",
        "name" : "Ploopy A+ Trackball",
        "vendorID" : 20547,
        "productID" : 33243
      },
      "firmware" : {
        "viaProtocol" : 13,
        "keycodesVersion" : "0.0.8"
      },
      "layerCount" : 8,
      "keysPerLayer" : 8,
      "buttons" : ["Lower left", "Upper left", "Top left", "Top right", "Upper right", "Lower right", "Left wheel (press)", "Right wheel (press)"],
      "layers" : [
        { "layer" : 0, "name" : "Base", "keycodes" : [209, 212, 213, 32325, 210, 211, 32324, 21090],
          "qmk" : ["MS_BTN1", "MS_BTN4", "MS_BTN5", "PKC_DRAG_SCROLL", "MS_BTN2", "MS_BTN3", "PKC_GESTURE", "TG(2)"] },
        { "layer" : 1, "name" : "Left-handed base", "keycodes" : [211, 210, 32325, 212, 213, 209, 21090, 32324],
          "qmk" : ["MS_BTN3", "MS_BTN2", "PKC_DRAG_SCROLL", "MS_BTN4", "MS_BTN5", "MS_BTN1", "TG(2)", "PKC_GESTURE"] },
        { "layer" : 2, "name" : "Control", "keycodes" : [32320, 32327, 32326, 32321, 32322, 32323, 21090, 21090],
          "qmk" : ["PKC_TGL_MIRROR", "PKC_BLINKY_DPI_CONFIG", "PKC_ADJUST_LED_BRIGHTNESS", "PKC_TGL_VERT_SCRL", "PKC_TGL_HORIZ_SCRL", "PKC_TGL_DRAG_SCRL", "TG(2)", "TG(2)"] },
        { "layer" : 3, "name" : "Layer 3", "keycodes" : [1, 1, 1, 1, 1, 1, 1, 1], "qmk" : ["KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS"] },
        { "layer" : 4, "name" : "Layer 4", "keycodes" : [1, 1, 1, 1, 1, 1, 1, 1], "qmk" : ["KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS"] },
        { "layer" : 5, "name" : "Layer 5", "keycodes" : [1, 1, 1, 1, 1, 1, 1, 1], "qmk" : ["KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS"] },
        { "layer" : 6, "name" : "Layer 6", "keycodes" : [1, 1, 1, 1, 1, 1, 1, 1], "qmk" : ["KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS"] },
        { "layer" : 7, "name" : "Layer 7", "keycodes" : [1, 1, 1, 1, 1, 1, 1, 1], "qmk" : ["KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS", "KC_TRNS"] }
      ],
      "macros" : {
        "count" : 16,
        "bufferSize" : 3907,
        "data" : "SGkAAQLjAQEGAQPj",
        "summaries" : [
          { "macro" : 0, "summary" : "“Hi”" },
          { "macro" : 1, "summary" : "⌘C" }
        ]
      }
    }
    """#

    func testDecodesTheStoredSample() throws {
        let backup = try Backup.decode(Data(storedSample.utf8), for: target)
        XCTAssertEqual(backup.created, date)
        XCTAssertEqual(backup.keymap, factoryKeymap)
        XCTAssertEqual(backup.macroBytes, macroBytes)
        XCTAssertEqual(backup.firmware.keycodesVersion, "0.0.8")
        XCTAssertEqual(backup, try makeBackup())
    }

    func testAcceptsFractionalSeconds() throws {
        let sample = storedSample.replacingOccurrences(of: "2026-12-08T20:15:00Z", with: "2026-12-08T20:15:00.250Z")
        let backup = try Backup.decode(Data(sample.utf8))
        XCTAssertEqual(backup.created.timeIntervalSince1970, date.timeIntervalSince1970 + 0.25, accuracy: 0.001)
    }

    // MARK: Helpers for the page

    func testDifferences() throws {
        let backup = try makeBackup()
        var keymap = factoryKeymap
        keymap[3] = 0x00D1
        keymap[16] = 0x0000
        keymap[17] = 0x0000
        let buffer = macroBytes + Array(repeating: 0, count: 3907 - macroBytes.count)
        XCTAssertEqual(backup.differences(keymap: keymap, macroBuffer: buffer, macroBufferSize: 3907),
                       Backup.Differences(buttons: 3, layers: [0, 2], macros: false))
        XCTAssertEqual(backup.differences(keymap: factoryKeymap, macroBuffer: Array(repeating: 0, count: 3907), macroBufferSize: 3907),
                       Backup.Differences(buttons: 0, layers: [], macros: true))
        XCTAssertTrue(backup.differences(keymap: factoryKeymap, macroBuffer: buffer, macroBufferSize: 3907).isEmpty)
    }

    func testKeycodesVersionString() {
        XCTAssertEqual(Backup.keycodesVersionString(0x0000_0008), "0.0.8")
        XCTAssertEqual(Backup.keycodesVersionString(0x0027_0013), "0.27.13")
        XCTAssertEqual(Backup.keycodesVersionString(0x0102_0003), "1.2.3")
    }

    func testDefaultFileName() throws {
        let noon = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12)))
        XCTAssertEqual(BackupFile.defaultName(deviceName: "Ploopy A+ Trackball", date: noon),
                       "Ploopy A+ Trackball 2026-12-08.json")
        XCTAssertEqual(BackupFile.defaultName(deviceName: "Left/Right: Pad", date: noon), "Left-Right- Pad 2026-12-08.json")
    }

    func testBackupFileExportsTheJSON() async throws {
        guard #available(macOS 15.2, *) else { throw XCTSkip("Transferable.exported(as:) needs macOS 15.2.") }
        let data = try makeBackup().encoded()
        let exported = try await BackupFile(data: data, suggestedName: "Backup.json").exported(as: .json)
        XCTAssertEqual(exported, data)
    }

    // MARK: Utilities

    private func mutated(_ backup: Backup, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    private static func changeLayer(_ index: Int, in object: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        guard var layers = object["layers"] as? [[String: Any]] else { return }
        change(&layers[index])
        object["layers"] = layers
    }

    private static func changeMacros(in object: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        guard var macros = object["macros"] as? [String: Any] else { return }
        change(&macros)
        object["macros"] = macros
    }

    private func assertThrows<T>(_ expected: BackupError, file: StaticString = #filePath, line: UInt = #line,
                                 _ body: () throws -> T) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? BackupError, expected, file: file, line: line)
        }
    }

    private func assertDamaged<T>(file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> T) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard case .damaged = error as? BackupError else {
                return XCTFail("Expected a damaged-file error, got \(error)", file: file, line: line)
            }
        }
    }
}

final class ControlLayerGuideTests: XCTestCase {
    private let profile = DeviceProfile.aplus
    private var factoryKeymap: [UInt16] { profile.factoryKeymap ?? [] }

    private func guide(_ change: (inout [UInt16]) -> Void = { _ in }) -> ControlLayerGuide {
        var keymap = factoryKeymap
        change(&keymap)
        return ControlLayerGuide(profile: profile, keymap: keymap, layerCount: 8)
    }

    private func names(_ steps: [ControlLayerGuide.Step]) -> [String] { steps.map(\.button.name) }

    func testFactoryKeymap() {
        let guide = guide()
        XCTAssertFalse(guide.isUnreachable)
        XCTAssertEqual(guide.modes.map { $0.state.name }, ["right-handed mode", "left-handed mode"])
        XCTAssertEqual(names(guide.modes[0].ways), ["Right wheel (press)"])
        XCTAssertEqual(names(guide.modes[1].ways), ["Left wheel (press)"])
        XCTAssertFalse(guide.waysAreTheSameInEveryMode)
        XCTAssertEqual(guide.entryKinds, [.latch])
        XCTAssertTrue(guide.exitsAreTheSameInEveryMode)
        XCTAssertEqual(names(guide.modes[0].exits), ["Left wheel (press)", "Right wheel (press)"])
        XCTAssertTrue(guide.modes.allSatisfy(\.baseExits.isEmpty))
        XCTAssertEqual(guide.settings.map(\.button.name),
                       ["Upper left", "Top left", "Top right", "Upper right", "Lower left", "Lower right"])
        XCTAssertEqual(guide.settings.map(\.function.name),
                       ["Cycle DPI", "Cycle LED Brightness", "Toggle Vertical Scroll Type",
                        "Toggle Horizontal Scroll Type", "Toggle Left-Handed Mode", "Toggle Drag-Scroll Mode"])
    }

    func testTransparentLeftHandedKeysUseTheBaseLayer() {
        let guide = guide { keymap in
            keymap[8 + 6] = 0x0001
            keymap[8 + 7] = 0x0001
        }
        XCTAssertTrue(guide.waysAreTheSameInEveryMode)
        XCTAssertEqual(names(guide.modes[1].ways), ["Right wheel (press)"])
    }

    func testUnreachableControlLayer() {
        let guide = guide { keymap in
            keymap[7] = 0x00D3
            keymap[8 + 6] = 0x00D3
        }
        XCTAssertTrue(guide.isUnreachable)
        XCTAssertTrue(guide.modes.allSatisfy(\.ways.isEmpty))
    }

    func testUnreachableInOneMode() {
        let guide = guide { keymap in keymap[8 + 6] = 0x00D3 }
        XCTAssertFalse(guide.isUnreachable)
        XCTAssertTrue(guide.modes[0].isReachable)
        XCTAssertFalse(guide.modes[1].isReachable)
    }

    func testReachableOnlyThroughAnotherLayer() {
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.momentary, 3).rawValue
            keymap[24 + 0] = KeyAction.layer(.toggle, 2).rawValue
        }
        XCTAssertTrue(guide.modes[0].ways.isEmpty)
        XCTAssertTrue(guide.modes[0].isReachable)
        XCTAssertEqual(guide.modes[0].entryKinds, [.latch])
        XCTAssertEqual(names(guide.modes[1].ways), ["Left wheel (press)"])
    }

    func testHoldingTheLayer() {
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.momentary, 2).rawValue
            keymap[8 + 6] = KeyAction.layerTap(layer: 2, key: 0x2C).rawValue
            keymap[16 + 6] = 0x0000
            keymap[16 + 7] = 0x0000
        }
        XCTAssertEqual(guide.entryKinds, [.hold])
        XCTAssertTrue(guide.modes.allSatisfy(\.exits.isEmpty))
    }

    func testNoWayOut() {
        let guide = guide { keymap in
            keymap[16 + 6] = 0x0000
            keymap[16 + 7] = 0x0000
        }
        XCTAssertEqual(guide.entryKinds, [.latch])
        XCTAssertTrue(guide.modes.allSatisfy(\.exits.isEmpty))
    }

    func testSwitchingToAnotherLayerLeaves() {
        let guide = guide { keymap in
            keymap[16 + 6] = KeyAction.layer(.to, 0).rawValue
            keymap[16 + 7] = 0x0000
        }
        XCTAssertEqual(names(guide.modes[0].exits), ["Left wheel (press)"])
    }

    func testAHeldButtonCantBePressedAgain() {
        // Holding the right wheel turns on layer 3, where the same button toggles the Control
        // layer. It can't be pressed again while it is held, so right-handed mode can't get there.
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.momentary, 3).rawValue
            keymap[24 + 7] = KeyAction.layer(.toggle, 2).rawValue
        }
        XCTAssertFalse(guide.modes[0].isReachable)
        XCTAssertTrue(guide.modes[1].isReachable)
    }

    func testLettingGoOfAButtonCanOpenAWay() {
        // Hold the right wheel for layer 3, toggle layer 4 there with the lower-left button, let
        // go of the wheel and press it again: on layer 4 it toggles the Control layer.
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.momentary, 3).rawValue
            keymap[24 + 0] = KeyAction.layer(.toggle, 4).rawValue
            keymap[32 + 7] = KeyAction.layer(.toggle, 2).rawValue
        }
        XCTAssertTrue(guide.modes[0].ways.isEmpty)
        XCTAssertTrue(guide.modes[0].isReachable)
    }

    func testAOneShotLayerFreesTheButton() {
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.oneShot, 3).rawValue
            keymap[24 + 7] = KeyAction.layer(.toggle, 2).rawValue
        }
        XCTAssertTrue(guide.modes[0].isReachable)
    }

    func testMakingTheLayerTheBase() {
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.defaultLayer, 2).rawValue
            keymap[8 + 6] = KeyAction.layer(.defaultLayer, 2).rawValue
            keymap[16 + 6] = KeyAction.layer(.defaultLayer, 0).rawValue
            // Transparent on the Control layer. With it as the base and nothing else on, QMK
            // falls back to layer 0's key; in left-handed mode layer 1's key is used instead.
            keymap[16 + 5] = 0x0001
            keymap[5] = KeyAction.layer(.persistentDefault, 0).rawValue
        }
        XCTAssertEqual(guide.entryKinds, [.base])
        XCTAssertTrue(guide.modes.allSatisfy(\.isReachable))
        // Toggling the Control layer doesn't change the base, so the right wheel isn't a way out.
        XCTAssertEqual(Set(names(guide.modes[0].baseExits)), ["Lower right", "Left wheel (press)"])
        XCTAssertEqual(names(guide.modes[1].baseExits), ["Left wheel (press)"])
        XCTAssertFalse(guide.exitsAreTheSameInEveryMode)
    }

    func testSavingTheLayerAsTheBase() {
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.persistentDefault, 2).rawValue
            keymap[8 + 6] = KeyAction.layer(.persistentDefault, 2).rawValue
        }
        XCTAssertEqual(guide.entryKinds, [.savedBase])
        XCTAssertTrue(guide.modes.allSatisfy(\.baseExits.isEmpty))
    }

    func testSavingTheLayerAsTheBaseFromAnotherLayer() {
        // Either wheel toggles layer 3, where the lower-left button saves the Control layer as
        // the base. Leaving then needs a base-layer key, not a toggle, even with no direct way in.
        let guide = guide { keymap in
            keymap[7] = KeyAction.layer(.toggle, 3).rawValue
            keymap[8 + 6] = KeyAction.layer(.toggle, 3).rawValue
            keymap[24 + 0] = KeyAction.layer(.persistentDefault, 2).rawValue
        }
        XCTAssertTrue(guide.modes.allSatisfy(\.ways.isEmpty))
        XCTAssertTrue(guide.modes.allSatisfy(\.isReachable))
        XCTAssertEqual(guide.entryKinds, [.savedBase])
    }

    /// MO, LT and LM keep the layer on only while their button is held.
    func testLeavingALayerThatButtonsHoldOn() {
        XCTAssertEqual(ControlLayerGuide.leavingText(for: [.hold], layerName: "the Control layer"),
                       "Let go of the button: the Control layer is only on while you hold it.")
    }

    /// A one-shot layer stays on while its OSL button is held, and an OSL pressed meanwhile takes
    /// it over and leaves it on (`set_oneshot_layer` in QMK's `action_util.c`), so the text
    /// speaks of a tap. A next press that turns the layer on again, such as TG or MO for it,
    /// leaves it on too (`process_action` ends the one-shot layer before the action runs).
    func testLeavingAOneShotLayerSpeaksOfATap() {
        XCTAssertEqual(ControlLayerGuide.leavingText(for: [.oneShot], layerName: "the Control layer"),
                       "If you tap the button that turns it on, the Control layer turns off after your next press of another button, unless that button turns it on again. Modifier keys such as Shift don't count.")
    }

    /// With both kinds of way in, letting go turns the layer off only for a button held down:
    /// after a tap of a one-shot button it stays on until the next press.
    func testLeavingALayerWithBothKindsOfWayIn() throws {
        let text = try XCTUnwrap(ControlLayerGuide.leavingText(for: [.hold, .oneShot], layerName: "the Control layer"))
        XCTAssertEqual(text, "A button that keeps the Control layer on while you hold it turns it off when you let go. If you tap a one-shot button instead, it turns off after your next press of another button, unless that button turns it on again. Modifier keys such as Shift don't count.")
        XCTAssertFalse(text.contains("only on while you hold it"), "a tapped one-shot button leaves it on: \(text)")
    }

    /// Other ways in get the guide's list of buttons that leave the layer instead.
    func testOtherWaysInHaveNoLeavingText() {
        XCTAssertNil(ControlLayerGuide.leavingText(for: [], layerName: "the Control layer"))
        XCTAssertNil(ControlLayerGuide.leavingText(for: [.oneShot, .latch], layerName: "the Control layer"))
        XCTAssertNil(ControlLayerGuide.leavingText(for: [.hold, .base], layerName: "the Control layer"))
    }
}
