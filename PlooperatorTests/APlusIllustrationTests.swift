import XCTest
@testable import Plooperator

/// What the A+ drawing says about turning the wheels and about the layer colours, checked against
/// the stock firmware (keyboards/ploopyco/aplus/keymaps/default/keymap.c). In right-handed mode,
/// `pointing_device_task_user` scrolls up and down with the left wheel and left and right with
/// the right one; left-handed mode swaps them, and while the Control layer is turned on, both
/// wheels change the volume (`layer_state_is(LAYER_CONTROL)`), whatever layer is above it.
/// `layer_state_set_user` switches colour layers for layers 0, 1 and 2 only; for higher layers its
/// cyan is painted over at once by the colour layer that stays on. Holding Mouse Gestures and the
/// confirmation blinks show colour layers of their own. Both read QMK's `layer_state`, the layers
/// turned on: a layer made the base layer with DF or PDF (`default_layer_state`) changes neither.
@MainActor
final class APlusIllustrationTests: XCTestCase {
    private let leftWheel = 6
    private let rightWheel = 7
    private let controlLayer = 2

    func testWheelCaptions() {
        for layer in [0, 1] {
            XCTAssertEqual(APlusIllustration.turnCaption(column: leftWheel, layer: layer), "Turn: scroll or arrows")
            XCTAssertEqual(APlusIllustration.turnCaption(column: rightWheel, layer: layer), "Turn: scroll or arrows")
        }
        XCTAssertEqual(APlusIllustration.turnCaption(column: leftWheel, layer: controlLayer), "Turn: volume")
        XCTAssertEqual(APlusIllustration.turnCaption(column: rightWheel, layer: controlLayer), "Turn: volume")
    }

    func testLeftWheelScrollsUpAndDown() throws {
        for layer in [0, 1, 3, 7] {
            let help = try XCTUnwrap(APlusIllustration.turnHelp(column: leftWheel, layer: layer))
            XCTAssertTrue(help.contains("scrolls up and down"), help)
            XCTAssertFalse(help.contains("scrolls left and right"), help)
            XCTAssertTrue(help.contains("left and right in left-handed mode"), help)
            XCTAssertTrue(help.contains("While the Control layer is turned on, it changes the volume."), help)
        }
    }

    func testRightWheelScrollsLeftAndRight() throws {
        for layer in [0, 1, 3, 7] {
            let help = try XCTUnwrap(APlusIllustration.turnHelp(column: rightWheel, layer: layer))
            XCTAssertTrue(help.contains("scrolls left and right"), help)
            XCTAssertFalse(help.contains("scrolls up and down"), help)
            XCTAssertTrue(help.contains("up and down in left-handed mode"), help)
            XCTAssertTrue(help.contains("While the Control layer is turned on, it changes the volume."), help)
        }
    }

    func testBothWheelsChangeTheVolumeOnTheControlLayer() throws {
        for column in [leftWheel, rightWheel] {
            let help = try XCTUnwrap(APlusIllustration.turnHelp(column: column, layer: controlLayer))
            XCTAssertTrue(help.hasPrefix("While the Control layer is turned on, turning either wheel changes the volume."),
                          help)
            XCTAssertFalse(help.contains("scroll"), help)
        }
    }

    /// A Control layer made the base layer turns no wheel to volume, so no wheel text says
    /// "while the Control layer is on", which would include it.
    func testWheelTextsLeaveOutAControlLayerMadeTheBase() throws {
        for column in [leftWheel, rightWheel] {
            for layer in 0...7 {
                let help = try XCTUnwrap(APlusIllustration.turnHelp(column: column, layer: layer))
                XCTAssertFalse(help.contains("Control layer is on"), "layer \(layer): \(help)")
            }
        }
    }

    func testOtherButtonsHaveNoTurnText() {
        for column in 0..<6 {
            for layer in [0, 1, controlLayer] {
                XCTAssertNil(APlusIllustration.turnCaption(column: column, layer: layer), "column \(column)")
                XCTAssertNil(APlusIllustration.turnHelp(column: column, layer: layer), "column \(column)")
            }
        }
    }

    func testLayerColoursAreTheFirmwaresColourLayers() {
        XCTAssertEqual(APlusIllustration.color(forLayer: 0), .blue)  // HSV_NAVBLUE
        XCTAssertEqual(APlusIllustration.color(forLayer: 1), .green) // HSV_NAVGREEN
        XCTAssertEqual(APlusIllustration.color(forLayer: 2), .red)   // HSV_RED
        for layer in 3...7 {
            XCTAssertEqual(APlusIllustration.color(forLayer: layer), .gray, "layer \(layer)")
        }
    }

    func testColourDotTooltips() {
        // Blue is the colour for layer 0 as the highest layer turned on, and for no layer turned on.
        let base = APlusIllustration.lightHelp(forLayer: 0)
        XCTAssertTrue(base.hasPrefix("The trackball's lights show this colour while no layer above this one is turned on."),
                      base)
        for layer in 1...2 {
            let help = APlusIllustration.lightHelp(forLayer: layer)
            XCTAssertTrue(help.hasPrefix("While this is the highest-numbered layer that is turned on, the trackball's lights show this colour."),
                          help)
        }
        for layer in 0...2 {
            let help = APlusIllustration.lightHelp(forLayer: layer)
            XCTAssertTrue(help.contains("Making a layer the base layer doesn't change the colour."),
                          "DF and PDF don't run layer_state_set_user: \(help)")
            XCTAssertFalse(help.contains("layer that is on"), "a layer made the base layer is on too: \(help)")
            XCTAssertTrue(help.contains("Mouse Gestures"), "holding it shows its own colour: \(help)")
            XCTAssertTrue(help.contains("blink"), "confirmation blinks show their own colour: \(help)")
        }
        for layer in 3...7 {
            let help = APlusIllustration.lightHelp(forLayer: layer)
            XCTAssertTrue(help.contains("don't change"), help)
            XCTAssertTrue(help.contains("can't tell you when it is on"), help)
            XCTAssertFalse(help.contains("no light colour"), "the firmware sets cyan, which is painted over: \(help)")
        }
    }
}
