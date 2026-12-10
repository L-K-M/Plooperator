import XCTest
@testable import Plooperator

/// The basic-keycode table against `quantum/keycodes.h`.
final class BasicKeysTests: XCTestCase {
    /// Every basic keycode keycodes.h defines (0x04-0xFF) has an entry, and no others do.
    func testCoversExactlyTheBasicKeycodesQMKDefines() {
        let defined = Set(QMKBasicKeycodes.values.values.filter { $0 >= 0x0004 })
        let listed = Set(BasicKeys.all.map { UInt16($0.value) })
        XCTAssertEqual(defined.subtracting(listed).sorted(), [], "defined by QMK but missing")
        XCTAssertEqual(listed.subtracting(defined).sorted(), [], "listed but not defined by QMK")
    }

    func testNamesAreQMKNamesForTheirValue() {
        for key in BasicKeys.all {
            XCTAssertEqual(QMKBasicKeycodes.values[key.qmkName], UInt16(key.value), key.qmkName)
        }
    }

    func testValuesAreUniqueAndLookupsAgree() {
        XCTAssertEqual(Set(BasicKeys.all.map(\.value)).count, BasicKeys.all.count)
        for key in BasicKeys.all {
            XCTAssertEqual(BasicKeys.key(key.value), key)
        }
        XCTAssertNil(BasicKeys.key(0x00))
        XCTAssertNil(BasicKeys.key(0x01))
        XCTAssertNil(BasicKeys.key(0xC3))  // unassigned between KC_LAUNCHPAD and MS_UP
        XCTAssertNil(BasicKeys.key(0xE8))  // after KC_RIGHT_GUI
    }

    /// keycodes.h puts the mouse keys in the basic range: QK_MOUSE_CURSOR_UP (0xCD) through
    /// QK_MOUSE_ACCELERATION_2 (0xDF).
    func testMouseKeysAreInTheMouseGroup() {
        for usage in UInt8(0xCD)...UInt8(0xDF) {
            XCTAssertEqual(BasicKeys.key(usage)?.group, .mouse, String(format: "0x%02X", usage))
        }
    }

    func testEveryKeyHasATitleAndCap() {
        for key in BasicKeys.all {
            XCTAssertFalse(key.title.isEmpty, key.qmkName)
            XCTAssertFalse(key.cap.isEmpty, key.qmkName)
        }
    }
}
