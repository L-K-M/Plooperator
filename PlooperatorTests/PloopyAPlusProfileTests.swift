import XCTest
@testable import Plooperator

/// The built-in A+ profile against the stock firmware (`keyboards/ploopyco/aplus`: info.json,
/// keymaps/default/keymap.c and config.h).
final class PloopyAPlusProfileTests: XCTestCase {
    private let profile = DeviceProfile.aplus
    private let qmk = APlusSourceFixtures.qmk

    func testDeviceIDsAndMatrix() {
        XCTAssertEqual(profile.vendorID, APlusSourceFixtures.vendorID)
        XCTAssertEqual(profile.productIDs, [APlusSourceFixtures.productID])
        XCTAssertTrue(profile.matches(vendorID: 0x5043, productID: 0x81DB))
        XCTAssertFalse(profile.matches(vendorID: 0x5043, productID: 0x81DC))
        XCTAssertFalse(profile.matches(vendorID: 0x5044, productID: 0x81DB))
        XCTAssertEqual(profile.rows, APlusSourceFixtures.rows)
        XCTAssertEqual(profile.columns, APlusSourceFixtures.columns)
        XCTAssertEqual(profile.keyCount, 8)
    }

    /// keymap.c, `keymaps[]` written out through info.json's LAYOUT, for all
    /// DYNAMIC_KEYMAP_LAYER_COUNT (8) layers.
    func testFactoryKeymapIsTheStockKeymap() throws {
        let expected = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        XCTAssertEqual(expected.count, APlusSourceFixtures.layerCount * 8)
        XCTAssertEqual(profile.factoryKeymap, expected)
    }

    func testFactoryKeycodeLookup() throws {
        let rightWheel = MatrixPosition(row: 0, column: 7)
        let leftWheel = MatrixPosition(row: 0, column: 6)
        XCTAssertEqual(profile.factoryKeycode(layer: 0, position: rightWheel), try qmk.evaluate("TG(LAYER_CONTROL)"))
        XCTAssertEqual(profile.factoryKeycode(layer: 1, position: leftWheel), try qmk.evaluate("TG(LAYER_CONTROL)"))
        XCTAssertEqual(profile.factoryKeycode(layer: 2, position: MatrixPosition(row: 0, column: 0)),
                       try qmk.evaluate("PKC_TGL_MIRROR"))
        XCTAssertEqual(profile.factoryKeycode(layer: 7, position: rightWheel), try qmk.evaluate("_______"))
        XCTAssertNil(profile.factoryKeycode(layer: 8, position: rightWheel))
    }

    /// keymap.c names three layers: LAYER_NAV_RIGHT_HANDED, LAYER_NAV_LEFT_HANDED, LAYER_CONTROL.
    func testThreeNamedLayers() {
        XCTAssertEqual(Set(profile.layers.keys), [0, 1, 2])
        for layer in 0...2 {
            XCTAssertFalse(profile.layerInfo(layer).name.isEmpty)
            XCTAssertFalse(profile.layerInfo(layer).detail.isEmpty)
        }
        XCTAssertEqual(profile.layerInfo(3).name, "Layer 3")
    }

    /// keymap.c's `layer_state_set_user` picks the colour from the highest layer turned on
    /// (`layer_state`): blue for layer 0 or none, green for the left-handed base layer, red for
    /// the Control layer, and no change for layer 3 or higher. So the colour shows whether the
    /// left-handed base layer is turned on, not the saved mode: a layer action can turn it on or
    /// off without changing the mode. Holding Mouse Gestures (`process_record_user`) and the
    /// confirmation blinks turn on colour layers that cover it.
    func testLayerTipsQualifyTheModeColours() throws {
        for layer in [0, 1] {
            let tip = try XCTUnwrap(profile.layers[layer]?.tip)
            XCTAssertTrue(tip.contains("Plooperator can't read which mode your trackball is in."), tip)
            XCTAssertTrue(tip.contains("The lights show whether the left-handed base layer is turned on: green if it is, blue if it isn't, while no layer above it is turned on."), tip)
            XCTAssertTrue(tip.contains("Holding a button set to Mouse Gestures, and the blinks that confirm a gesture or a setting, show other colours."), tip)
            XCTAssertFalse(tip.contains("in left-handed mode and blue"), "the colour follows the layer, not the mode: \(tip)")
        }
    }

    /// The help of the Test page's mode picker and of each mode in Settings & Info.
    /// `keyboard_post_init_user` turns the left-handed base layer on at startup in left-handed
    /// mode; the colour then follows that layer, as the layer tips say.
    func testModeHelpLinksTheModeToTheColour() {
        let help = APlusLights.modeHelp
        XCTAssertTrue(help.hasPrefix("Plooperator can't read which mode your trackball is in."), help)
        XCTAssertTrue(help.contains("In left-handed mode the trackball turns on the left-handed base layer when it starts."), help)
        XCTAssertTrue(help.contains("green if it is, blue if it isn't, while no layer above it is turned on."), help)
        XCTAssertTrue(help.contains("Mouse Gestures"), help)
        XCTAssertTrue(help.contains("blinks"), help)
        XCTAssertFalse(help.contains("in left-handed mode, unless"), help)
        XCTAssertFalse(help.contains("unless another layer is on"), help)
    }

    /// keymap.c: both wheels change the volume while `layer_state_is(LAYER_CONTROL)`, whatever
    /// layer is above it. `layer_state_set_user` turns the lights red when the Control layer
    /// becomes the highest layer turned on, and leaves them as they were when layer 3 or higher
    /// already is. DF and PDF change `default_layer_state`, which neither of them reads.
    func testControlLayerDetailSaysWhatTurningItOnDoes() {
        let detail = profile.layerInfo(2).detail
        XCTAssertTrue(detail.contains("Turning it on makes the lights red, unless a higher layer is already turned on."), detail)
        XCTAssertTrue(detail.contains("While it is turned on, both wheels change the volume."), detail)
        XCTAssertTrue(detail.contains("Making it the base layer does neither."), detail)
        // The gesture and option-changed colour layers come after the Control layer's colour in
        // `my_rgb_layers`, so they paint over its red while they are on.
        XCTAssertTrue(detail.contains("Holding a button set to Mouse Gestures, and the blinks that confirm a gesture or a setting, show other colours."), detail)
        XCTAssertFalse(detail.contains("the lights are red"), "gestures, blinks and higher layers show other colours: \(detail)")
    }

    /// One button per matrix position, framed as in info.json; columns 6 and 7 are the wheel
    /// presses ("Knob Left" and "Knob Right").
    func testEightButtonsMatchInfoJSON() {
        XCTAssertEqual(profile.buttons.count, 8)
        XCTAssertEqual(Set(profile.buttons.map(\.position)).count, 8)
        for key in APlusSourceFixtures.layout {
            let position = MatrixPosition(row: key.row, column: key.column)
            guard let button = profile.buttons.first(where: { $0.position == position }) else {
                XCTFail("no button at \(position)")
                continue
            }
            XCTAssertEqual(button.frame, key.frame, key.label)
            let kind: ButtonSpec.Kind = key.column >= 6 ? .wheelPress : .button
            XCTAssertEqual(button.kind, kind, key.label)
        }
    }

    /// Every custom keycode is named after the firmware's own keycode, and that name evaluates
    /// to the same value in the firmware's sources.
    func testEveryCustomKeycodeHasItsFirmwareName() throws {
        for keycode in profile.customKeycodes {
            guard let name = keycode.firmwareName else {
                XCTFail("\(keycode.name) has no firmware name")
                continue
            }
            XCTAssertEqual(try qmk.evaluate(name), keycode.value, name)
        }
        let names = Set(profile.customKeycodes.compactMap(\.firmwareName))
        let firmware = Set(APlusSourceFixtures.keymapKeycodes + APlusSourceFixtures.keyboardKeycodes)
            .union(APlusSourceFixtures.moduleKeycodes.keys)
        XCTAssertEqual(names, firmware)
        XCTAssertEqual(Set(profile.customKeycodes.map(\.value)).count, profile.customKeycodes.count)
    }

    func testCustomKeycodeLookup() throws {
        XCTAssertEqual(profile.customKeycode(try qmk.evaluate("PKC_GESTURE"))?.firmwareName, "PKC_GESTURE")
        XCTAssertEqual(profile.customKeycode(try qmk.evaluate("DPI_CONFIG"))?.firmwareName, "DPI_CONFIG")
        XCTAssertNil(profile.customKeycode(try qmk.evaluate("QK_USER_8")))
    }

    /// `keyboard_post_init_user` turns LAYER_NAV_LEFT_HANDED on when the saved setting is
    /// left-handed, and PKC_TGL_MIRROR turns it on and off.
    func testStartStatesAndLayerKeys() throws {
        XCTAssertEqual(profile.startStates.map(\.layers), [[0], [0, 1]])
        XCTAssertEqual(profile.startStates.compactMap(\.name).count, 2)
        let mirror = try qmk.evaluate("PKC_TGL_MIRROR")
        XCTAssertEqual(profile.layerKeys, [mirror: 1])
    }
}
