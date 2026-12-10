import XCTest
@testable import Plooperator

/// VIA v3 definitions, read as VIA reads them: `@the-via/reader` (`parseInt(vendorId, 16)`,
/// `kleLayoutToVIALayout`) and the VIA app (`customKeycodes[n]` is `CUSTOM(n)` = 0x7E00 + n).
final class VIADefinitionParserTests: XCTestCase {
    private func parse(_ json: String) throws -> DeviceProfile {
        try VIADefinitionParser.profile(fromJSON: Data(json.utf8))
    }

    private func parseError(_ json: String) -> VIADefinitionParser.ParseError? {
        do {
            _ = try parse(json)
            return nil
        } catch {
            return error as? VIADefinitionParser.ParseError
        }
    }

    /// A minimal definition with the given layout rows and extra top-level fields.
    private func definition(keymap: String = #"[["0,0"]]"#, rows: Int = 1, columns: Int = 1,
                            vendorID: String = #""0x5043""#, productID: String = #""0x81DB""#,
                            extra: String = "") -> String {
        """
        {"name": "Test", "vendorId": \(vendorID), "productId": \(productID),
         "matrix": {"rows": \(rows), "cols": \(columns)}, \(extra)
         "layouts": {"keymap": \(keymap)}}
        """
    }

    private func frames(_ profile: DeviceProfile) -> [String: CGRect] {
        Dictionary(uniqueKeysWithValues: profile.buttons.map { ($0.position.description, $0.frame) })
    }

    // MARK: Ploopy's A+ definition

    func testPloopysAPlusDefinition() throws {
        let profile = try parse(APlusSourceFixtures.viaDefinition)
        XCTAssertEqual(profile.name, "Ploopy A+ Trackball")
        XCTAssertEqual(profile.vendorID, APlusSourceFixtures.vendorID)
        XCTAssertEqual(profile.productIDs, [APlusSourceFixtures.productID])
        XCTAssertTrue(profile.matches(vendorID: 0x5043, productID: 0x81DB))
        XCTAssertEqual(profile.rows, 1)
        XCTAssertEqual(profile.columns, 8)
        XCTAssertNil(profile.factoryKeymap)
        // KLE: x and y are offsets from the cursor, w and h apply to the next key only, and each
        // row starts at x 0, one unit below the previous row.
        XCTAssertEqual(frames(profile), [
            "0,1": CGRect(x: 0, y: 0, width: 1, height: 2),
            "0,2": CGRect(x: 1.25, y: 0, width: 1, height: 1.25),
            "0,3": CGRect(x: 2.5, y: 0, width: 1, height: 1.25),
            "0,4": CGRect(x: 3.75, y: 0, width: 1, height: 2),
            "0,0": CGRect(x: 0, y: 2.25, width: 1.75, height: 2),
            "0,5": CGRect(x: 3, y: 2.25, width: 1.75, height: 2),
            "0,7": CGRect(x: 0.5, y: 4.5, width: 1.5, height: 1.5),
            "0,6": CGRect(x: 2.75, y: 4.5, width: 1.5, height: 1.5),
        ])
    }

    /// Ploopy's two custom keycodes are CUSTOM(0) and CUSTOM(1), which are the firmware's
    /// DPI_CONFIG and DRAG_SCROLL (QK_KB_0 and QK_KB_1).
    func testCustomKeycodesAreNumberedFromQKKB() throws {
        let profile = try parse(APlusSourceFixtures.viaDefinition)
        XCTAssertEqual(profile.customKeycodes.map(\.value), [
            try APlusSourceFixtures.qmk.evaluate("DPI_CONFIG"),
            try APlusSourceFixtures.qmk.evaluate("DRAG_SCROLL"),
        ])
        XCTAssertEqual(profile.customKeycodes.map(\.name), ["DPI Config", "Drag Scroll"])
        XCTAssertEqual(profile.customKeycodes.map(\.shortName), ["DPI", "DragScl"])
    }

    func testCustomKeycodeNamesFallBack() throws {
        let profile = try parse(definition(extra: #"""
            "customKeycodes": [{"name": "Only Name"}, {"title": "Only Title"}, {}],
            """#))
        XCTAssertEqual(profile.customKeycodes.map(\.value), [0x7E00, 0x7E01, 0x7E02])
        XCTAssertEqual(profile.customKeycodes.map(\.name), ["Only Name", "Only Title", "Custom 2"])
        XCTAssertEqual(profile.customKeycodes.map(\.shortName), ["Only Name", "Only Title", "Custom 2"])
    }

    /// VIA's keycode table for protocol 13 (v13.ts, which keeps v12.ts's _QK_KB = 0x7E00 and
    /// _QK_KB_MAX = 0x7EFF) runs CUSTOM(n) up to 0x7EFF, so a definition can name keymap keycodes
    /// such as the A+'s PKC_* (from SAFE_RANGE, 0x7E40) as customKeycodes[64...].
    func testCustomKeycodesBeyondQKKBReachTheUserRange() throws {
        let entries = (0..<72).map { #"{"name": "Custom \#($0)"}"# }.joined(separator: ",")
        let profile = try parse(definition(extra: #""customKeycodes": [\#(entries)],"#))
        XCTAssertEqual(profile.customKeycode(0x7E3F)?.name, "Custom 63")
        XCTAssertEqual(profile.customKeycode(0x7E40)?.name, "Custom 64")
        XCTAssertEqual(profile.customKeycodes.count, 72)
    }

    /// Ploopy's VIA definition for the A+ describes a device Plooperator has a built-in profile
    /// for, so importing it is refused and the built-in profile keeps its corrections.
    func testBuiltInProfileCoversDefinitionsForTheSameDevice() throws {
        let aplus = try parse(definition(vendorID: #""0x5043""#, productID: #""0x81DB""#))
        XCTAssertEqual(DeviceProfile.builtIn(coveringDevicesOf: aplus)?.id, DeviceProfile.aplus.id)
        let other = try parse(definition(vendorID: #""0x5043""#, productID: #""0x1234""#))
        XCTAssertNil(DeviceProfile.builtIn(coveringDevicesOf: other))
    }

    // MARK: IDs

    /// via-reader's `parseInt(id, 16)`: hex strings with or without "0x", in any case.
    func testHexStringIDs() throws {
        for (vendor, product) in [(#""0x5043""#, #""0x81DB""#), (#""0X5043""#, #""0x81db""#),
                                  (#""5043""#, #""81DB""#), (#"" 0x5043 ""#, #""0x81DB""#)] {
            let profile = try parse(definition(vendorID: vendor, productID: product))
            XCTAssertEqual(profile.vendorID, 0x5043, vendor)
            XCTAssertEqual(profile.productIDs, [0x81DB], product)
        }
    }

    /// VIA's schema has string IDs only (via-reader calls `vendorId.toUpperCase()`); accepting
    /// JSON numbers, as plain decimal values, is Plooperator's own leniency.
    func testNumericIDsAreTakenAsTheyAre() throws {
        let profile = try parse(definition(vendorID: "20547", productID: "33243"))
        XCTAssertEqual(profile.vendorID, 0x5043)
        XCTAssertEqual(profile.productIDs, [0x81DB])
    }

    // MARK: KLE layouts

    func testKLEPositionsAndSizes() throws {
        let profile = try parse(definition(keymap: #"""
            [["0,0", {"w": 2}, "0,1", "0,2"],
             [{"y": 0.5, "x": 1}, "1,0", {"h": 2}, "1,1"],
             ["1,2\n\n\nlegend"]]
            """#, rows: 2, columns: 3))
        XCTAssertEqual(profile.buttons.map(\.position), [
            MatrixPosition(row: 0, column: 0), MatrixPosition(row: 0, column: 1), MatrixPosition(row: 0, column: 2),
            MatrixPosition(row: 1, column: 0), MatrixPosition(row: 1, column: 1), MatrixPosition(row: 1, column: 2),
        ])
        XCTAssertEqual(frames(profile), [
            "0,0": CGRect(x: 0, y: 0, width: 1, height: 1),
            "0,1": CGRect(x: 1, y: 0, width: 2, height: 1),
            "0,2": CGRect(x: 3, y: 0, width: 1, height: 1),
            "1,0": CGRect(x: 1, y: 1.5, width: 1, height: 1),
            "1,1": CGRect(x: 2, y: 1.5, width: 1, height: 2),
            "1,2": CGRect(x: 0, y: 2.5, width: 1, height: 1),
        ])
    }

    /// Keys without a usable "row,col" label take up space but aren't buttons; KLE metadata
    /// objects between rows are skipped.
    func testKeysWithoutMatrixPositionsOnlyTakeUpSpace() throws {
        let profile = try parse(definition(keymap: #"""
            [{"name": "metadata"}, ["0,0", "Esc", "5,9", "0,1"]]
            """#, rows: 1, columns: 2))
        XCTAssertEqual(frames(profile), [
            "0,0": CGRect(x: 0, y: 0, width: 1, height: 1),
            "0,1": CGRect(x: 3, y: 0, width: 1, height: 1),
        ])
    }

    // MARK: Errors

    func testRejectsFilesThatArentVIADefinitions() {
        guard case .invalidJSON? = parseError("not json") else { return XCTFail("not JSON") }
        guard case .invalidJSON? = parseError("[1, 2]") else { return XCTFail("array root") }
    }

    func testReportsMissingFields() {
        let missingName = #"{"vendorId": "0x1", "productId": "0x2", "matrix": {"rows": 1, "cols": 1}, "layouts": {"keymap": [["0,0"]]}}"#
        guard case .missingField("name")? = parseError(missingName) else { return XCTFail("name") }
        guard case .missingField("vendorId")? = parseError(definition(vendorID: #""zz""#)) else { return XCTFail("vendorId") }
        guard case .missingField("productId")? = parseError(definition(productID: "null")) else { return XCTFail("productId") }
        guard case .missingField("matrix")? = parseError(definition(rows: 0)) else { return XCTFail("matrix") }
        let missingLayouts = #"{"name": "x", "vendorId": "0x1", "productId": "0x2", "matrix": {"rows": 1, "cols": 1}}"#
        guard case .missingField("layouts.keymap")? = parseError(missingLayouts) else { return XCTFail("layouts") }
    }

    func testRejectsLayoutsWithoutButtons() {
        guard case .badLayout? = parseError(definition(keymap: #"[["Esc", "9,9"]]"#)) else { return XCTFail("no keys") }
    }

    /// VIA addresses rows and columns with one byte each and the keymap with 16-bit offsets.
    /// Larger matrices used to pass, and the key count then overflowed (a crash on every launch,
    /// because imported definitions are kept).
    func testRejectsMatricesVIACantAddress() {
        for (rows, columns) in [(256, 1), (1, 256), (Int.max, 2), (255, 255), (182, 181)] {
            guard case .badLayout? = parseError(definition(rows: rows, columns: columns)) else {
                return XCTFail("\(rows) × \(columns) should be rejected")
            }
        }
        // 181 × 181 keys take 65'522 bytes per layer, which still fits.
        XCTAssertNoThrow(try parse(definition(rows: 181, columns: 181)))
        XCTAssertNoThrow(try parse(definition(rows: 255, columns: 1)))
    }

    func testErrorsDescribeTheProblem() {
        let errors: [VIADefinitionParser.ParseError] = [.invalidJSON, .missingField("name"), .badLayout("x")]
        for error in errors {
            XCTAssertFalse(error.errorDescription?.isEmpty ?? true)
        }
    }
}
