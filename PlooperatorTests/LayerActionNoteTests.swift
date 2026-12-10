import XCTest
@testable import Plooperator

/// The note the action picker shows under a layer action, checked against QMK's layer handling
/// (quantum/action.c and quantum/action_layer.c) and against the app's own layer model.
final class LayerActionNoteTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk
    private let generic = KeyDescriber()
    private let aplus = KeyDescriber(profile: .aplus)

    /// QMK reads a button from layer 0 whenever the layers that are on leave it transparent
    /// (`layer_switch_get_layer`), so switching layer 0 on or off gives no button a different
    /// action, whichever layer the button is on. On its own layer, MO turns that layer off when let
    /// go (OP_ON_OFF calls `layer_off`), OSL after the next press of another button
    /// (`clear_oneshot_layer_state`), and TT on a hold or the fifth tap (OP_TAP_TOGGLE inverts the
    /// layer).
    func testNotesOnTheButtonsOwnLayer() throws {
        let aplusLayerZero = LayerActionNote(kind: .noEffect, text: "The Base layer is always on underneath the other layers, so turning it on or off doesn't give any button a different action.")
        for action in ["MO(0)", "OSL(0)", "TG(0)", "TT(0)"] {
            for layer in [0, 2] {
                XCTAssertEqual(aplus.layerNote(for: try qmk.evaluate(action), onLayer: layer), aplusLayerZero,
                               "\(action) on layer \(layer)")
            }
        }
        let genericLayerZero = "Layer 0 is always on underneath the other layers, so turning it on or off doesn't give any button a different action."
        XCTAssertEqual(generic.layerNote(for: try qmk.evaluate("MO(0)"), onLayer: 0)?.text, genericLayerZero)
        XCTAssertEqual(generic.layerNote(for: try qmk.evaluate("TG(0)"), onLayer: 1)?.text, genericLayerZero)

        XCTAssertEqual(aplus.layerNote(for: try qmk.evaluate("MO(LAYER_CONTROL)"), onLayer: 2),
                       LayerActionNote(kind: .turnsLayerOff, text: "Letting go of this button turns the Control layer off, unless you made it the base layer."))
        XCTAssertEqual(aplus.layerNote(for: try qmk.evaluate("OSL(LAYER_CONTROL)"), onLayer: 2),
                       LayerActionNote(kind: .turnsLayerOff, text: "If you tap this button once, the Control layer turns off after your next press of another button, unless that button turns it on again or you made it the base layer. Modifier keys such as Shift don't count, and neither does holding a key for its modifier. Shortcuts such as ⌘C count."))
        XCTAssertEqual(aplus.layerNote(for: try qmk.evaluate("TT(LAYER_CONTROL)"), onLayer: 2),
                       LayerActionNote(kind: .turnsLayerOff, text: "Because this button is on the Control layer, it works the other way round: holding it turns the layer off until you let go, and tapping it several times in a row (5 by default) turns it off, unless you made it the base layer."))
        XCTAssertEqual(aplus.layerNote(for: try qmk.evaluate("MO(LAYER_NAV_LEFT_HANDED)"), onLayer: 1)?.text,
                       "Letting go of this button turns the Left-handed base layer off, unless you made it the base layer.")
        XCTAssertEqual(generic.layerNote(for: try qmk.evaluate("OSL(3)"), onLayer: 3)?.text,
                       "If you tap this button once, layer 3 turns off after your next press of another button, unless that button turns it on again or you made it the base layer. Modifier keys such as Shift don't count, and neither does holding a key for its modifier. Shortcuts such as ⌘C count.")

        // Their descriptions say it all: TG, TO, DF and PDF on their own layer, TO, DF and PDF of
        // layer 0 anywhere, actions for another layer than layer 0 or the button's own, and
        // anything that isn't a layer action.
        let withoutNote: [(action: String, layer: Int)] = [
            ("TG(2)", 2), ("TO(2)", 2), ("DF(2)", 2), ("PDF(2)", 2),
            ("TO(0)", 0), ("DF(0)", 0), ("PDF(0)", 0), ("TO(0)", 2), ("DF(0)", 2), ("PDF(0)", 2),
            ("MO(2)", 0), ("MO(1)", 2), ("MS_BTN1", 0),
        ]
        for (action, layer) in withoutNote {
            XCTAssertNil(aplus.layerNote(for: try qmk.evaluate(action), onLayer: layer), "\(action) on layer \(layer)")
        }
    }

    /// What ends a one-shot layer, from `process_action` in quantum/action.c: the next press of
    /// any action, except one whose low byte is a modifier keycode (KC_LCTL to KC_RGUI), a
    /// one-shot modifier, or a mod-tap held rather than tapped (ACT_MODS_TAP with tap count 0).
    /// Media keys (ACT_USAGE) end it whatever their low byte, so Mute (usage 0xE2) does too.
    /// Modified keys such as LGUI(KC_C) have no modifier keycode in their low byte, so they end
    /// it. LM (ACT_LAYER_MODS) usually ends it too, but not with right ⇧⌥⌘, whose modifier byte
    /// 0xE0 reads as KC_LCTL; the action picker doesn't offer LM, so the note leaves it out. A
    /// quick second tap of OSL ends it when let go (tap count 2), so the note describes a single
    /// tap.
    func testOneShotNoteNamesWhatEndsTheLayer() throws {
        for (describer, layer) in [(aplus, 2), (generic, 3)] {
            let text = try XCTUnwrap(describer.layerNote(for: KeyAction.layer(.oneShot, layer).rawValue,
                                                         onLayer: layer)?.text)
            XCTAssertTrue(text.hasPrefix("If you tap this button once,"), text)
            XCTAssertTrue(text.contains("Modifier keys such as Shift don't count"), "KC_LSFT: \(text)")
            XCTAssertTrue(text.contains("neither does holding a key for its modifier"), "LSFT_T(KC_A) held: \(text)")
            XCTAssertTrue(text.contains("Shortcuts such as ⌘C count"), "LGUI(KC_C): \(text)")
            XCTAssertFalse(text.contains("layer actions"),
                           "LM(3, MOD_RSFT | MOD_RALT | MOD_RGUI) doesn't end it, so the note leaves LM out: \(text)")
            XCTAssertFalse(text.contains("hold a modifier key, such as Shift, don't count"),
                           "shortcuts hold a modifier too, and they count: \(text)")
        }
    }

    /// The notes agree with `LayerKeymap`, the model behind the layer page's warnings: an action
    /// that gets out of its own layer is never called useless, and an action warned about as
    /// changing nothing gives no button a different action.
    func testNotesAgreeWithTheLayerModel() throws {
        let toggle = try qmk.evaluate("QK_KB_0")
        let keyA = try qmk.evaluate("KC_A")
        let keyB = try qmk.evaluate("KC_B")
        let transparent = try qmk.evaluate("_______")

        // A custom key turns layer 1 on, and the only way out of it is the action on key 1.
        for operation in LayerOperation.allCases {
            let action = KeyAction.layer(operation, 1).rawValue
            let analysis = LayerAnalysis(keymap: [toggle, keyA, keyB, action], layerCount: 2, keyCount: 2,
                                         customLayerKeys: [toggle: 1])
            let isWayBack = analysis.warnings.isEmpty
            XCTAssertEqual(isWayBack, [LayerOperation.momentary, .toggle, .oneShot, .tapToggle].contains(operation),
                           "\(operation)")
            if isWayBack {
                XCTAssertNotEqual(generic.layerNote(for: action, onLayer: 1)?.kind, .noEffect, "\(operation)")
            }
        }

        // Key 1 has the layer-0 action on both layers. Key 0 falls through to the custom key on
        // layer 1, and key 2 sends B while layer 1 is on and A while it is off.
        for operation in LayerOperation.allCases {
            let action = KeyAction.layer(operation, 0).rawValue
            let keys = LayerKeymap(keymap: [toggle, action, keyA, transparent, action, keyB], keyCount: 3,
                                   layerCount: 2, customLayerKeys: [toggle: 1])
            let graph = try XCTUnwrap(keys.graph(from: LayerState(startingWith: [0])))
            var changesWhatButtonsSend = false
            for moment in graph.moments {
                let before = (0..<3).map { keys.effective($0, in: moment.layers) }
                for (next, keycode) in keys.successors(of: moment) {
                    let pressesTheAction = keycode == action
                    let letsGoOfKey1 = keycode == nil && moment.held[1] != nil && next.held[1] == nil
                    guard pressesTheAction || letsGoOfKey1 else { continue }
                    if (0..<3).map({ keys.effective($0, in: next.layers) }) != before {
                        changesWhatButtonsSend = true
                    }
                }
            }
            XCTAssertEqual(changesWhatButtonsSend, operation == .to, "\(operation)")
            for layer in [0, 1] where generic.layerNote(for: action, onLayer: layer)?.kind == .noEffect {
                XCTAssertFalse(changesWhatButtonsSend, "\(operation) on layer \(layer)")
            }
        }
    }
}
