import XCTest
@testable import Plooperator

/// Titles and QMK names for keycodes, with and without the A+ profile.
final class KeyDescriberTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk
    private let generic = KeyDescriber()
    private let aplus = KeyDescriber(profile: .aplus)

    // MARK: Representative keycodes

    func testMouseButtons() throws {
        let expected = [
            ("MS_BTN1", "Left Click"), ("MS_BTN2", "Right Click"), ("MS_BTN3", "Middle Click"),
            ("MS_BTN4", "Back"), ("MS_BTN5", "Forward"),
        ]
        for (name, title) in expected {
            let description = generic.describe(try qmk.evaluate(name))
            XCTAssertEqual(description.title, title, name)
            XCTAssertEqual(description.qmkName, name)
            XCTAssertEqual(description.category, .mouse, name)
        }
    }

    func testCommandC() throws {
        let description = generic.describe(try qmk.evaluate("LGUI(KC_C)"))
        XCTAssertEqual(description.title, "Copy")
        XCTAssertEqual(description.caption, "⌘C")
        XCTAssertEqual(description.qmkName, "LGUI(KC_C)")
        XCTAssertEqual(description.category, .shortcut)
    }

    func testShiftCommandZ() throws {
        let description = generic.describe(try qmk.evaluate("LSG(KC_Z)"))
        XCTAssertEqual(description.title, "Redo")
        XCTAssertEqual(description.caption, "⇧⌘Z")
        XCTAssertEqual(description.qmkName, "LSFT(LGUI(KC_Z))")
        XCTAssertEqual(try qmk.evaluate(description.qmkName), 0x0A1D)
    }

    /// Right-hand modifiers trigger the same shortcut on a Mac; the QMK name keeps the side.
    func testRightCommandC() throws {
        let description = generic.describe(try qmk.evaluate("RGUI(KC_C)"))
        XCTAssertEqual(description.title, "Copy")
        XCTAssertEqual(description.caption, "⌘C")
        XCTAssertEqual(description.qmkName, "RGUI(KC_C)")
        XCTAssertTrue(description.detail.contains("right-hand"), description.detail)
    }

    func testUnnamedCombinationIsSpelledOut() throws {
        let description = generic.describe(try qmk.evaluate("LCTL(LALT(KC_T))"))
        XCTAssertEqual(description.title, "⌃⌥T")
        XCTAssertNil(description.caption)
        XCTAssertEqual(description.detail, "Presses Control + Option + T.")
        XCTAssertEqual(description.qmkName, "LCTL(LALT(KC_T))")
    }

    func testToggleControlLayerWithAPlusProfile() throws {
        let description = aplus.describe(try qmk.evaluate("TG(LAYER_CONTROL)"))
        XCTAssertEqual(description.title, "Toggle Control layer")
        XCTAssertEqual(description.detail, "Each press switches the Control layer on or off.")
        XCTAssertEqual(description.qmkName, "TG(2)")
        XCTAssertEqual(description.category, .layer)
        XCTAssertEqual(generic.describe(0x5262).title, "Toggle layer 2")
    }

    func testLayerWording() throws {
        XCTAssertEqual(aplus.describe(try qmk.evaluate("MO(1)")).title, "Hold for Left-handed base layer")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("MO(1)")).detail,
                       "The Left-handed base layer is on while the button is held.")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("MO(3)")).detail, "Layer 3 is on while the button is held.")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("TO(0)")).title, "Switch to Base layer")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("OSL(3)")).title, "Layer 3 for one press")
        // QMK ends a one-shot layer at the next key press whose action isn't a modifier's
        // (action.c, process_action), so pressing Shift doesn't use it up. While the OSL button
        // is held, the layer stays on until it is let go (OP_ONESHOT).
        XCTAssertEqual(aplus.describe(try qmk.evaluate("OSL(3)")).detail,
                       "A tap turns on layer 3 until your next press of another button. Modifier keys such as Shift don't count. If you hold the button while you press others, layer 3 stays on until you let go.")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("DF(1)")).title, "Make Left-handed base layer the base")
        let layerTap = aplus.describe(try qmk.evaluate("LT(2, KC_SPACE)"))
        XCTAssertEqual(layerTap.title, "Space · hold for Control layer")
        XCTAssertEqual(layerTap.qmkName, "LT(2, KC_SPACE)")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("LM(2, MOD_LGUI)")).qmkName, "LM(2, MOD_LGUI)")
    }

    func testLayerLabelAndReference() {
        XCTAssertEqual(aplus.layerLabel(0), "Base layer")
        XCTAssertEqual(aplus.layerReference(0), "the Base layer")
        XCTAssertEqual(aplus.layerLabel(1), "Left-handed base layer")
        XCTAssertEqual(aplus.layerReference(1), "the Left-handed base layer")
        XCTAssertEqual(aplus.layerLabel(2), "Control layer")
        XCTAssertEqual(aplus.layerReference(2), "the Control layer")
        XCTAssertEqual(aplus.layerLabel(3), "layer 3")
        XCTAssertEqual(aplus.layerReference(3), "layer 3")
        XCTAssertEqual(generic.layerLabel(2), "layer 2")
        XCTAssertEqual(generic.layerReference(2), "layer 2")
    }

    /// With the A+ profile, the keymap's and keyboard's own keycodes show their firmware names
    /// (keymap.c `enum my_keycodes`, ploopyco.h `enum ploopy_keycodes`, the accel module).
    func testPloopyKeycodesUseTheirFirmwareNames() throws {
        let names = APlusSourceFixtures.keymapKeycodes + APlusSourceFixtures.keyboardKeycodes
            + Array(APlusSourceFixtures.moduleKeycodes.keys)
        for name in names {
            let description = aplus.describe(try qmk.evaluate(name))
            XCTAssertEqual(description.qmkName, name)
            XCTAssertEqual(description.category, .device, name)
            XCTAssertFalse(description.title.isEmpty, name)
        }
        XCTAssertEqual(aplus.describe(try qmk.evaluate("PKC_DRAG_SCROLL")).title, "Drag Scroll")
        XCTAssertEqual(aplus.describe(try qmk.evaluate("PKC_TGL_MIRROR")).title, "Toggle Left-Handed Mode")
    }

    /// Without a profile, the same values get QMK's generic names from keycodes.h.
    func testCustomRangesWithoutProfile() throws {
        let user = generic.describe(try qmk.evaluate("PKC_DRAG_SCROLL"))
        XCTAssertEqual(user.qmkName, "QK_USER_5")
        XCTAssertEqual(user.title, "Keymap function 5")
        XCTAssertEqual(user.category, .firmware)
        let keyboard = generic.describe(try qmk.evaluate("DPI_CONFIG"))
        XCTAssertEqual(keyboard.qmkName, "QK_KB_0")
        XCTAssertEqual(keyboard.title, "Custom function 0")
        XCTAssertEqual(generic.describe(try qmk.evaluate("MA_TOGG")).qmkName, "0x77C0")
    }

    func testMacros() throws {
        let describer = KeyDescriber(profile: .aplus, macroSummaries: [0: "“Hi”"])
        let first = describer.describe(try qmk.evaluate("QK_MACRO_0"))
        XCTAssertEqual(first.title, "Macro 0")
        XCTAssertEqual(first.caption, "“Hi”")
        XCTAssertEqual(first.qmkName, "QK_MACRO_0")
        XCTAssertEqual(first.category, .macro)
        let last = describer.describe(try qmk.evaluate("QK_MACRO_15"))
        XCTAssertEqual(last.title, "Macro 15")
        XCTAssertNil(last.caption)
        XCTAssertEqual(last.qmkName, "QK_MACRO_15")
    }

    func testNothingAndTransparent() {
        XCTAssertEqual(generic.describe(0x0000).title, "Nothing")
        XCTAssertEqual(generic.describe(0x0000).qmkName, "KC_NO")
        XCTAssertEqual(generic.describe(0x0000).category, .nothing)
        XCTAssertEqual(generic.describe(0x0001).qmkName, "KC_TRNS")
        XCTAssertEqual(generic.describe(0x0001).category, .inherited)
    }

    /// Quantum keycodes use the short aliases from keycodes.h.
    func testQuantumKeycodes() {
        XCTAssertEqual(generic.describe(0x7C00).qmkName, "QK_BOOT")
        XCTAssertEqual(generic.describe(0x7C00).title, "Firmware Update Mode")
        XCTAssertEqual(generic.describe(0x7C01).qmkName, "QK_RBT")
        XCTAssertEqual(generic.describe(0x7C02).qmkName, "DB_TOGG")
        XCTAssertEqual(generic.describe(0x7C03).qmkName, "EE_CLR")
        XCTAssertEqual(generic.describe(0x7820).qmkName, "UG_TOGG")
        XCTAssertEqual(generic.describe(0x56F0).qmkName, "SH_TOGG")
        XCTAssertEqual(KeyDescriber.bootloader, 0x7C00)
        XCTAssertEqual(KeyDescriber.reboot, 0x7C01)
        XCTAssertEqual(KeyDescriber.clearEEPROM, 0x7C03)
    }

    func testMediaKeys() throws {
        let playPause = generic.describe(try qmk.evaluate("KC_MEDIA_PLAY_PAUSE"))
        XCTAssertEqual(playPause.title, "Play/Pause")
        XCTAssertEqual(playPause.qmkName, "KC_MEDIA_PLAY_PAUSE")
        XCTAssertEqual(playPause.category, .media)
    }

    func testUnknownKeycodes() {
        let undefinedUsage = generic.describe(0x00E8)
        XCTAssertEqual(undefinedUsage.title, "Key 0xE8")
        XCTAssertEqual(undefinedUsage.qmkName, "0xE8")
        XCTAssertEqual(undefinedUsage.category, .unknown)
        let unassigned = generic.describe(0x5300)
        XCTAssertEqual(unassigned.title, "Keycode 0x5300")
        XCTAssertEqual(unassigned.qmkName, "0x5300")
        XCTAssertEqual(unassigned.category, .unknown)
    }

    // MARK: QMK names for every keycode

    /// Every keycode's QMK name evaluates back to the same keycode under QMK's own definitions
    /// (keycodes.h and quantum_keycodes.h), except names that are a bare hex literal: QMK has no
    /// name for those values, so the number is the spelling.
    func testEveryQMKNameEvaluatesBackToItsKeycode() {
        let qmk = QMKExpression(names: QMKKeycodeNames.values)
        var named = 0
        var mismatches: [String] = []
        for value in UInt16.min...UInt16.max {
            let name = KeyDescriber.qmkName(value)
            if Self.isHexLiteral(name) { continue }
            named += 1
            if (try? qmk.evaluate(name)) != value {
                mismatches.append(String(format: "0x%04X → %@", value, name))
            }
        }
        XCTAssertEqual(mismatches.count, 0, "\(mismatches.count) mismatches, first: \(mismatches.prefix(10))")
        // Basic keys, modified keys, mod-taps, layer-taps, layer functions and QMK's named keycodes.
        XCTAssertGreaterThan(named, 21_000)
    }

    /// QMK's 5-bit masks can carry the right-hand flag (0x10) without any modifier bit, e.g.
    /// keycode 0x1004. QMK has no named function for that, and the flag alone changes the value:
    /// `KC_A` is 0x0004 and `MT(0, KC_A)` is 0x2004, so the name has to keep the flag.
    func testRightFlagWithoutModifiersKeepsItsValue() throws {
        let qmk = QMKExpression(names: QMKKeycodeNames.values)
        let expected: [(UInt16, String)] = [
            (0x1004, "QK_RMODS_MIN | KC_A"), (0x3004, "MT(0x10, KC_A)"), (0x5030, "LM(1, 0x10)"), (0x52B0, "OSM(0x10)"),
        ]
        for (value, name) in expected {
            XCTAssertEqual(KeyDescriber.qmkName(value), name)
            XCTAssertEqual(try qmk.evaluate(name), value, name)
        }
        XCTAssertEqual(KeyDescriber.qmkName(0x2004), "MT(0, KC_A)")
    }

    /// keycodes.h names macro, QK_KB and QK_USER keycodes only up to 31 (`QK_MACRO_31` and so on),
    /// although the ranges go further. Beyond that the name is the value.
    func testNumberedKeycodesBeyondQMKsNames() {
        XCTAssertEqual(KeyDescriber.qmkName(0x771F), "QK_MACRO_31")
        XCTAssertEqual(KeyDescriber.qmkName(0x7720), "0x7720")
        XCTAssertEqual(KeyDescriber.qmkName(0x777F), "0x777F")
        XCTAssertEqual(KeyDescriber.qmkName(0x7E1F), "QK_KB_31")
        XCTAssertEqual(KeyDescriber.qmkName(0x7E20), "0x7E20")
        XCTAssertEqual(KeyDescriber.qmkName(0x7E5F), "QK_USER_31")
        XCTAssertEqual(KeyDescriber.qmkName(0x7E60), "0x7E60")
        XCTAssertEqual(generic.describe(0x7720).title, "Macro 32", "the description still says what it does")
    }

    /// KC_NO and KC_TRNS keep their names inside other keycodes: `LT(1, KC_NO)` is a common way
    /// to hold a layer.
    func testNoAndTransparentInsideOtherKeycodes() throws {
        for name in ["LT(1, KC_NO)", "LCTL(KC_NO)", "MT(MOD_LSFT, KC_TRNS)"] {
            XCTAssertEqual(KeyDescriber.qmkName(try qmk.evaluate(name)), name)
        }
    }

    private static func isHexLiteral(_ name: String) -> Bool {
        name.hasPrefix("0x") && name.count > 2 && name.dropFirst(2).allSatisfy(\.isHexDigit)
    }
}
