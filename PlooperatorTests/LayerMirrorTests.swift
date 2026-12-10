import CoreGraphics
import XCTest
@testable import Plooperator

/// The A+ left-handed layer as the base layer's mirror image (`LayerMirror`), checked against the
/// stock firmware: keymap.c's two base layers and info.json's layout. Layers are written in QMK's
/// spelling, one keycode per matrix column 0…7: lower left, upper left, top left, top right,
/// upper right, lower right, left wheel press, right wheel press.
final class LayerMirrorTests: XCTestCase {
    private let mirror = DeviceProfile.aplus.layerMirror!
    private let qmk = APlusSourceFixtures.qmk
    private let columns = APlusSourceFixtures.columns

    // MARK: The factory layers

    /// keymap.c's LAYER_NAV_LEFT_HANDED is LAYER_NAV_RIGHT_HANDED mirrored: every button takes
    /// its mirror image's action, except that Back stays to the left of Forward.
    func testFactoryBaseLayerMirrorsToTheFactoryLeftHandedLayer() throws {
        let stock = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        let base = Array(stock[0..<8])
        let leftHanded = Array(stock[8..<16])

        XCTAssertEqual(mirror.mirrored(base, columns: columns), leftHanded)
        XCTAssertEqual(mirror.mirrored(leftHanded, columns: columns), base, "and back")
        XCTAssertTrue(mirror.reorders(base, columns: columns), "a plain mirror image would swap Back and Forward")
    }

    func testMirrorsTheBaseLayerOntoTheLeftHandedLayer() {
        XCTAssertEqual(mirror.source, 0)
        XCTAssertEqual(mirror.target, 1)
        XCTAssertEqual(DeviceProfile.aplus.layerInfo(1).name, "Left-handed base")
        XCTAssertEqual(mirror.keptInOrder, [try qmk.evaluate("MS_BTN4"), try qmk.evaluate("MS_BTN5")])
    }

    /// The rows are info.json's rows, each from left to right, and the buttons that trade
    /// actions are mirror images of each other across the layout's vertical centre line.
    func testRowsAreTheLayoutsRowsAndPartnersAreMirrorImages() throws {
        let frames = Dictionary(uniqueKeysWithValues: APlusSourceFixtures.layout.map {
            (MatrixPosition(row: $0.row, column: $0.column), $0.frame)
        })
        let bounds = frames.values.reduce(CGRect.null) { $0.union($1) }
        let positions = mirror.rows.joined()
        XCTAssertEqual(Set(positions), Set(frames.keys), "every button is in a row")
        XCTAssertEqual(positions.count, frames.count, "and in only one")

        for row in mirror.rows {
            let rowFrames = try row.map { try XCTUnwrap(frames[$0]) }
            XCTAssertEqual(Set(rowFrames.map(\.minY)).count, 1, "\(row) is one row")
            XCTAssertEqual(rowFrames.map(\.minX), rowFrames.map(\.minX).sorted(), "\(row) runs left to right")
            for (frame, partner) in zip(rowFrames, rowFrames.reversed()) {
                let image = CGRect(x: bounds.minX + bounds.maxX - frame.maxX, y: frame.minY,
                                   width: frame.width, height: frame.height)
                XCTAssertEqual(image, partner, "\(row)")
            }
        }
    }

    // MARK: Other base layers

    func testEveryButtonTakesItsMirrorImagesAction() throws {
        let base = try layer("KC_A", "KC_B", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H")

        let mirrored = mirror.mirrored(base, columns: columns)

        XCTAssertEqual(mirrored, try layer("KC_F", "KC_E", "KC_D", "KC_C", "KC_B", "KC_A", "KC_H", "KC_G"))
        XCTAssertFalse(mirror.reorders(base, columns: columns))
    }

    /// Back and Forward side by side keep their order wherever they are, also when the base
    /// layer has Forward on the left.
    func testBackAndForwardInARowKeepTheirOrder() throws {
        let middle = try layer("KC_A", "KC_B", "MS_BTN4", "MS_BTN5", "KC_E", "KC_F", "KC_G", "KC_H")
        XCTAssertEqual(mirror.mirrored(middle, columns: columns),
                       try layer("KC_F", "KC_E", "MS_BTN4", "MS_BTN5", "KC_B", "KC_A", "KC_H", "KC_G"))

        let swapped = try layer("KC_A", "MS_BTN5", "MS_BTN4", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H")
        XCTAssertEqual(mirror.mirrored(swapped, columns: columns),
                       try layer("KC_F", "KC_E", "KC_D", "MS_BTN5", "MS_BTN4", "KC_A", "KC_H", "KC_G"))

        let apart = try layer("KC_A", "MS_BTN4", "KC_C", "MS_BTN5", "KC_E", "KC_F", "KC_G", "KC_H")
        XCTAssertEqual(mirror.mirrored(apart, columns: columns),
                       try layer("KC_F", "KC_E", "MS_BTN4", "KC_C", "MS_BTN5", "KC_A", "KC_H", "KC_G"))

        let wheels = try layer("KC_A", "KC_B", "KC_C", "KC_D", "KC_E", "KC_F", "MS_BTN4", "MS_BTN5")
        XCTAssertEqual(mirror.mirrored(wheels, columns: columns),
                       try layer("KC_F", "KC_E", "KC_D", "KC_C", "KC_B", "KC_A", "MS_BTN4", "MS_BTN5"))
    }

    /// Back and Forward in different rows, or only one of them in a row, are mirrored like any
    /// other action: there is no left-to-right order between them to keep.
    func testBackAndForwardInDifferentRowsAreMirrored() throws {
        let rows = try layer("MS_BTN4", "KC_B", "KC_C", "KC_D", "MS_BTN5", "KC_F", "KC_G", "KC_H")
        XCTAssertEqual(mirror.mirrored(rows, columns: columns),
                       try layer("KC_F", "MS_BTN5", "KC_D", "KC_C", "KC_B", "MS_BTN4", "KC_H", "KC_G"))
        XCTAssertFalse(mirror.reorders(rows, columns: columns))

        let backOnly = try layer("KC_A", "MS_BTN4", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H")
        XCTAssertEqual(mirror.mirrored(backOnly, columns: columns),
                       try layer("KC_F", "KC_E", "KC_D", "KC_C", "MS_BTN4", "KC_A", "KC_H", "KC_G"))
        XCTAssertFalse(mirror.reorders(backOnly, columns: columns))
    }

    /// A transparent key on the base layer does nothing. Copied as it is, it would fall through to
    /// the base layer's action in the same place, which isn't mirrored.
    func testTransparentKeysBecomeNothing() throws {
        let base = try layer("_______", "KC_B", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "XXXXXXX")

        let mirrored = mirror.mirrored(base, columns: columns)

        XCTAssertEqual(mirrored, try layer("KC_F", "KC_E", "KC_D", "KC_C", "KC_B", "KC_NO", "KC_NO", "KC_G"))
        XCTAssertFalse(mirrored.contains(try qmk.evaluate("KC_TRNS")))
    }

    /// Layer keys switch the same layers from either base layer, like the factory Control toggle.
    func testLayerKeysKeepTheirLayer() throws {
        let base = try layer("MO(3)", "TO(0)", "MO(1)", "PKC_TGL_MIRROR",
                             "LT(2, KC_A)", "DF(0)", "OSL(4)", "TG(LAYER_CONTROL)")

        let mirrored = mirror.mirrored(base, columns: columns)

        XCTAssertEqual(mirrored, try layer("DF(0)", "LT(2, KC_A)", "PKC_TGL_MIRROR", "MO(1)",
                                           "TO(0)", "MO(3)", "TG(LAYER_CONTROL)", "OSL(4)"))
    }

    /// Mirroring the mirror image gives back the base layer, Back and Forward included, as long
    /// as it has no transparent keys.
    func testMirroringTwiceGivesBackTheLayer() throws {
        let layers = try [
            layer("KC_A", "KC_B", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H"),
            layer("KC_A", "MS_BTN5", "MS_BTN4", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H"),
            layer("MS_BTN4", "MS_BTN5", "MS_BTN4", "KC_D", "MS_BTN5", "KC_F", "MS_BTN5", "MS_BTN4"),
            layer("MS_BTN1", "MS_BTN4", "KC_C", "MS_BTN5", "MS_BTN4", "KC_F", "KC_G", "XXXXXXX"),
        ]
        for base in layers {
            let mirrored = mirror.mirrored(base, columns: columns)
            XCTAssertEqual(mirror.mirrored(mirrored, columns: columns), base)
        }
    }

    func testLayerChangeListsTheKeysThatChange() throws {
        let change = LayerChange(layer: 1, before: try layer("KC_A", "KC_B", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "KC_H"),
                                 after: try layer("KC_A", "KC_X", "KC_C", "KC_D", "KC_E", "KC_F", "KC_G", "KC_Y"))
        XCTAssertEqual(change.changedKeys, [1, 7])
        XCTAssertFalse(change.isEmpty)
        XCTAssertTrue(LayerChange(layer: 1, before: change.before, after: change.before).isEmpty)
    }

    // MARK: Helpers

    /// One layer's keycodes from QMK expressions, in matrix order.
    private func layer(_ expressions: String...) throws -> [UInt16] {
        XCTAssertEqual(expressions.count, columns)
        return try expressions.map { try qmk.evaluate($0) }
    }
}
