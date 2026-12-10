import XCTest
@testable import Plooperator

/// `KeyAction` against QMK's keycode ranges (`enum qk_keycode_ranges` in `quantum/keycodes.h`)
/// and keycode functions (`quantum/quantum_keycodes.h`).
final class KeyActionTests: XCTestCase {
    private let qmk = QMKExpression()

    /// Checks both directions: the QMK expression decodes to `action`, and `action` encodes to it.
    private func assertKeycode(_ expression: String, is action: KeyAction,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let keycode = try qmk.evaluate(expression)
        XCTAssertEqual(KeyAction(rawValue: keycode), action, "decoding \(expression)", file: file, line: line)
        XCTAssertEqual(action.rawValue, keycode, "encoding \(expression)", file: file, line: line)
    }

    /// `init(rawValue:)` promises that every value read from a device survives the round trip.
    func testEveryKeycodeRoundTrips() {
        var changed: [UInt16] = []
        for value in UInt16.min...UInt16.max where KeyAction(rawValue: value).rawValue != value {
            changed.append(value)
        }
        XCTAssertEqual(changed, [])
    }

    func testInternalKeycodes() throws {
        try assertKeycode("KC_NO", is: .none)
        try assertKeycode("KC_TRNS", is: .transparent)
        try assertKeycode("XXXXXXX", is: .none)
        try assertKeycode("_______", is: .transparent)
    }

    /// QK_BASIC: 0x0002-0x00FF are plain keys, mouse keys, media keys and modifiers.
    func testBasicRange() throws {
        try assertKeycode("0x0002", is: .basic(0x02))
        try assertKeycode("KC_A", is: .basic(0x04))
        try assertKeycode("KC_SPACE", is: .basic(0x2C))
        try assertKeycode("KC_MEDIA_PLAY_PAUSE", is: .basic(0xAE))
        try assertKeycode("MS_BTN1", is: .basic(0xD1))
        try assertKeycode("MS_BTN5", is: .basic(0xD5))
        try assertKeycode("KC_LEFT_GUI", is: .basic(0xE3))
        try assertKeycode("KC_RIGHT_GUI", is: .basic(0xE7))
        try assertKeycode("0x00FF", is: .basic(0xFF))  // QK_BASIC_MAX
    }

    /// QK_MODS = 0x0100-0x1FFF: `QK_MODS_GET_MODS(kc) (((kc) >> 8) & 0x1F)`, key in the low byte.
    func testModifiedKeys() throws {
        try assertKeycode("LGUI(KC_C)", is: .modified(.command, 0x06))
        XCTAssertEqual(try qmk.evaluate("LGUI(KC_C)"), 0x0806)
        try assertKeycode("LSFT(LGUI(KC_Z))", is: .modified([.shift, .command], 0x1D))
        try assertKeycode("LSG(KC_Z)", is: .modified([.shift, .command], 0x1D))
        try assertKeycode("LCTL(LALT(KC_DELETE))", is: .modified([.control, .option], 0x4C))
        try assertKeycode("HYPR(KC_F)", is: .modified([.control, .shift, .option, .command], 0x09))
        try assertKeycode("RGUI(KC_C)", is: .modified([.rightSide, .command], 0x06))
        try assertKeycode("RCTL(RSFT(KC_TAB))", is: .modified([.rightSide, .control, .shift], 0x2B))
        // Range boundaries: LCTL(KC_NO) and every right-hand modifier around 0xFF.
        try assertKeycode("LCTL(KC_NO)", is: .modified(.control, 0x00))
        try assertKeycode("RCTL(RSFT(RALT(RGUI(0xFF))))",
                          is: .modified([.rightSide, .control, .shift, .option, .command], 0xFF))
        XCTAssertEqual(try qmk.evaluate("RCTL(RSFT(RALT(RGUI(0xFF))))"), 0x1FFF)  // QK_MODS_MAX
    }

    /// A mask with no modifier bits encodes as the plain key, which is what it decodes to.
    func testModifiedWithoutModifiersEncodesAsBasicKey() {
        XCTAssertEqual(KeyAction.modified([], 0x06).rawValue, 0x0006)
        XCTAssertEqual(KeyAction(rawValue: KeyAction.modified([], 0x06).rawValue), .basic(0x06))
    }

    /// QK_MOD_TAP = 0x2000-0x3FFF.
    func testModTap() throws {
        try assertKeycode("MT(MOD_LCTL, KC_A)", is: .modTap(.control, 0x04))
        try assertKeycode("MT(MOD_LCTL | MOD_LSFT, KC_ESCAPE)", is: .modTap([.control, .shift], 0x29))
        try assertKeycode("MT(MOD_RSFT, KC_ENTER)", is: .modTap([.rightSide, .shift], 0x28))
        try assertKeycode("MT(0, KC_NO)", is: .modTap([], 0x00))
        XCTAssertEqual(try qmk.evaluate("MT(0, KC_NO)"), 0x2000)  // QK_MOD_TAP
        try assertKeycode("MT(0x1F, 0xFF)", is: .modTap(ModifierMask(rawValue: 0x1F), 0xFF))
        XCTAssertEqual(try qmk.evaluate("MT(0x1F, 0xFF)"), 0x3FFF)  // QK_MOD_TAP_MAX
    }

    /// QK_LAYER_TAP = 0x4000-0x4FFF, layers 0-15.
    func testLayerTap() throws {
        try assertKeycode("LT(2, KC_SPACE)", is: .layerTap(layer: 2, key: 0x2C))
        try assertKeycode("LT(0, KC_NO)", is: .layerTap(layer: 0, key: 0x00))
        XCTAssertEqual(try qmk.evaluate("LT(0, KC_NO)"), 0x4000)  // QK_LAYER_TAP
        try assertKeycode("LT(15, 0xFF)", is: .layerTap(layer: 15, key: 0xFF))
        XCTAssertEqual(try qmk.evaluate("LT(15, 0xFF)"), 0x4FFF)  // QK_LAYER_TAP_MAX
    }

    /// QK_LAYER_MOD = 0x5000-0x51FF, layers 0-15.
    func testLayerMod() throws {
        try assertKeycode("LM(1, MOD_LGUI)", is: .layerMod(layer: 1, .command))
        try assertKeycode("LM(3, MOD_RSFT)", is: .layerMod(layer: 3, [.rightSide, .shift]))
        try assertKeycode("LM(0, 0)", is: .layerMod(layer: 0, []))
        XCTAssertEqual(try qmk.evaluate("LM(0, 0)"), 0x5000)  // QK_LAYER_MOD
        try assertKeycode("LM(15, 0x1F)", is: .layerMod(layer: 15, ModifierMask(rawValue: 0x1F)))
        XCTAssertEqual(try qmk.evaluate("LM(15, 0x1F)"), 0x51FF)  // QK_LAYER_MOD_MAX
    }

    /// QK_TO … QK_PERSISTENT_DEF_LAYER: an operation plus a 5-bit layer number, first and last.
    func testLayerOperations() throws {
        let operations: [(String, LayerOperation)] = [
            ("TO", .to), ("MO", .momentary), ("DF", .defaultLayer), ("TG", .toggle),
            ("OSL", .oneShot), ("TT", .tapToggle), ("PDF", .persistentDefault),
        ]
        for (function, operation) in operations {
            try assertKeycode("\(function)(0)", is: .layer(operation, 0))
            try assertKeycode("\(function)(31)", is: .layer(operation, 31))
            XCTAssertEqual(operation.qmkName, function)
            XCTAssertEqual(operation.rawValue, try qmk.evaluate("\(function)(0)"))
        }
        try assertKeycode("TG(2)", is: .layer(.toggle, 2))
        XCTAssertEqual(try qmk.evaluate("TG(2)"), 0x5262)
        XCTAssertEqual(try qmk.evaluate("TO(0)"), 0x5200)   // QK_TO
        XCTAssertEqual(try qmk.evaluate("PDF(31)"), 0x52FF) // QK_PERSISTENT_DEF_LAYER_MAX
    }

    /// QK_ONE_SHOT_MOD = 0x52A0-0x52BF sits between OSL and TT.
    func testOneShotModifiers() throws {
        try assertKeycode("OSM(MOD_LSFT)", is: .oneShotModifiers(.shift))
        try assertKeycode("OSM(MOD_LCTL | MOD_LGUI)", is: .oneShotModifiers([.control, .command]))
        try assertKeycode("OSM(MOD_RGUI)", is: .oneShotModifiers([.rightSide, .command]))
        try assertKeycode("OSM(0)", is: .oneShotModifiers([]))
        XCTAssertEqual(try qmk.evaluate("OSM(0)"), 0x52A0)     // QK_ONE_SHOT_MOD
        try assertKeycode("OSM(0x1F)", is: .oneShotModifiers(ModifierMask(rawValue: 0x1F)))
        XCTAssertEqual(try qmk.evaluate("OSM(0x1F)"), 0x52BF)  // QK_ONE_SHOT_MOD_MAX
        XCTAssertEqual(KeyAction(rawValue: 0x529F), .layer(.oneShot, 31))   // just below
        XCTAssertEqual(KeyAction(rawValue: 0x52C0), .layer(.tapToggle, 0)) // just above
    }

    /// QK_MACRO = 0x7700-0x777F, QK_KB = 0x7E00-0x7E3F, QK_USER = 0x7E40-0x7FFF.
    func testNumberedRanges() throws {
        try assertKeycode("QK_MACRO_0", is: .macro(0))
        try assertKeycode("QK_MACRO_15", is: .macro(15))
        try assertKeycode("0x777F", is: .macro(127))     // QK_MACRO_MAX
        try assertKeycode("QK_KB_0", is: .keyboard(0))
        try assertKeycode("QK_KB_1", is: .keyboard(1))
        try assertKeycode("0x7E3F", is: .keyboard(63))   // QK_KB_MAX
        try assertKeycode("QK_USER_0", is: .user(0))
        try assertKeycode("SAFE_RANGE", is: .user(0))
        try assertKeycode("QK_USER_31", is: .user(31))
        try assertKeycode("0x7FFF", is: .user(447))      // QK_USER_MAX
    }

    /// Ranges KeyAction does not model stay `.other`, including the values right next to the
    /// modelled ranges.
    func testEverythingElseIsOther() {
        let others: [UInt16] = [
            0x5300,  // after QK_PERSISTENT_DEF_LAYER_MAX, before QK_SWAP_HANDS
            0x56F0,  // QK_SWAP_HANDS_TOGGLE
            0x5700,  // QK_TAP_DANCE
            0x76FF,  // just below QK_MACRO
            0x7780,  // QK_CONNECTION, just above QK_MACRO_MAX
            0x77C0,  // QK_COMMUNITY_MODULE (the A+ uses it for MA_TOGG)
            0x7820,  // QK_UNDERGLOW_TOGGLE
            0x7C00,  // QK_BOOT
            0x7DFF,  // QK_QUANTUM_MAX, just below QK_KB
            0x8000,  // QK_UNICODE, just above QK_USER_MAX
            0xFFFF,
        ]
        for value in others {
            XCTAssertEqual(KeyAction(rawValue: value), .other(value), String(format: "0x%04X", value))
        }
    }

    /// `rawValue` masks arguments to their field widths, as QMK's macros do.
    func testEncodingMasksArgumentsLikeQMK() throws {
        XCTAssertEqual(KeyAction.layer(.toggle, 33).rawValue, try qmk.evaluate("TG(33)"))
        XCTAssertEqual(KeyAction.layerTap(layer: 17, key: 0x04).rawValue, try qmk.evaluate("LT(17, KC_A)"))
        XCTAssertEqual(KeyAction.layerMod(layer: 16, .command).rawValue, try qmk.evaluate("LM(16, MOD_LGUI)"))
        XCTAssertEqual(KeyAction.modTap(ModifierMask(rawValue: 0xFF), 0x04).rawValue, try qmk.evaluate("MT(0xFF, KC_A)"))
        XCTAssertEqual(KeyAction.oneShotModifiers(ModifierMask(rawValue: 0x3F)).rawValue, try qmk.evaluate("OSM(0x3F)"))
    }

    /// Out-of-range indexes must not spill into a neighbouring range (keycodes.h: QK_MACRO
    /// 0x7700-0x777F, QK_KB 0x7E00-0x7E3F, QK_USER 0x7E40-0x7FFF). Clamping to the range ends is
    /// Plooperator's own choice; VIA's `MACRO(n)` / `CUSTOM(n)` builders return 0 instead.
    func testNumberedKeycodesClampToTheirRange() {
        XCTAssertEqual(KeyAction.macro(500).rawValue, 0x777F)
        XCTAssertEqual(KeyAction.macro(-1).rawValue, 0x7700)
        XCTAssertEqual(KeyAction.keyboard(64).rawValue, 0x7E3F)
        XCTAssertEqual(KeyAction.user(448).rawValue, 0x7FFF)
        XCTAssertEqual(KeyAction.user(-5).rawValue, 0x7E40)
    }

    func testTargetLayer() throws {
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("TG(2)")).targetLayer, 2)
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("TO(0)")).targetLayer, 0)
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("MO(5)")).targetLayer, 5)
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("OSL(1)")).targetLayer, 1)
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("LT(3, KC_A)")).targetLayer, 3)
        XCTAssertEqual(KeyAction(rawValue: try qmk.evaluate("LM(4, MOD_LSFT)")).targetLayer, 4)
        XCTAssertNil(KeyAction(rawValue: try qmk.evaluate("MS_BTN1")).targetLayer)
        XCTAssertNil(KeyAction(rawValue: try qmk.evaluate("OSM(MOD_LSFT)")).targetLayer)
        XCTAssertNil(KeyAction(rawValue: try qmk.evaluate("QK_MACRO_0")).targetLayer)
        XCTAssertNil(KeyAction(rawValue: try qmk.evaluate("SAFE_RANGE")).targetLayer)
    }

    /// `enum mods_5bit` in quantum/modifiers.h.
    func testModifierMaskBitsMatchQMK() throws {
        XCTAssertEqual(ModifierMask.control.rawValue, UInt8(try qmk.evaluate("MOD_LCTL")))
        XCTAssertEqual(ModifierMask.shift.rawValue, UInt8(try qmk.evaluate("MOD_LSFT")))
        XCTAssertEqual(ModifierMask.option.rawValue, UInt8(try qmk.evaluate("MOD_LALT")))
        XCTAssertEqual(ModifierMask.command.rawValue, UInt8(try qmk.evaluate("MOD_LGUI")))
        XCTAssertEqual(ModifierMask([.rightSide, .control]).rawValue, UInt8(try qmk.evaluate("MOD_RCTL")))
        XCTAssertEqual(ModifierMask([.rightSide, .command]).rawValue, UInt8(try qmk.evaluate("MOD_RGUI")))
    }

    /// macOS lists modifiers as Control, Option, Shift, Command.
    func testModifierMaskPresentation() {
        let all: ModifierMask = [.command, .shift, .option, .control]
        XCTAssertEqual(all.symbols, "⌃⌥⇧⌘")
        XCTAssertEqual(all.names, ["Control", "Option", "Shift", "Command"])
        XCTAssertEqual(ModifierMask([.rightSide, .shift, .command]).symbols, "⇧⌘")
        XCTAssertTrue(ModifierMask.rightSide.isEmpty)
        XCTAssertFalse(ModifierMask([.rightSide, .option]).isEmpty)
        XCTAssertEqual(ModifierMask([.rightSide, .option]).withoutSide, .option)
    }
}
