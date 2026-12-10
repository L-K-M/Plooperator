import XCTest
@testable import Plooperator

/// Layer reachability, checked against how QMK resolves layers: `layer_switch_get_layer` in
/// `quantum/action_layer.c` uses the highest active layer whose key isn't KC_TRNS, the A+ keymap
/// turns the left-handed layer on at startup in left-handed mode, and its PKC_TGL_MIRROR key calls
/// `layer_on`/`layer_off(LAYER_NAV_LEFT_HANDED)`.
final class LayerAnalysisTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk
    /// Matrix columns of the wheel presses ("Knob Left" and "Knob Right" in info.json).
    private let leftWheel = 6
    private let rightWheel = 7

    private func aplusAnalysis(_ keymap: [UInt16], customLayerKeys: [UInt16: Int]? = nil) -> LayerAnalysis {
        let profile = DeviceProfile.aplus
        return LayerAnalysis(keymap: keymap, layerCount: APlusSourceFixtures.layerCount,
                             keyCount: APlusSourceFixtures.rows * APlusSourceFixtures.columns,
                             startStates: profile.startStates, customLayerKeys: customLayerKeys ?? profile.layerKeys)
    }

    /// The stock A+ keymap from keymap.c, with some keys replaced.
    private func stockKeymap(changing changes: [(layer: Int, column: Int, keycode: String)] = []) throws -> [UInt16] {
        var keymap = try APlusSourceFixtures.stockKeymapInMatrixOrder()
        for change in changes {
            keymap[change.layer * APlusSourceFixtures.columns + change.column] = try qmk.evaluate(change.keycode)
        }
        return keymap
    }

    /// A keymap for a generic device, given layer by layer in QMK spelling.
    private func generic(_ layers: [[String]]) throws -> LayerAnalysis {
        let keymap = try layers.flatMap { try $0.map(qmk.evaluate) }
        return LayerAnalysis(keymap: keymap, layerCount: layers.count, keyCount: layers[0].count)
    }

    /// The same keymap, read with QMK's layer rules and no custom layer keys.
    private func layerKeymap(_ layers: [[String]]) throws -> LayerKeymap {
        let keymap = try layers.flatMap { try $0.map(qmk.evaluate) }
        return LayerKeymap(keymap: keymap, keyCount: layers[0].count, layerCount: layers.count, customLayerKeys: [:])
    }

    /// Key `key` sends `keycode` (QMK spelling), from `layer`, or before anything is pressed if nil.
    private func reachable(_ key: Int, _ keycode: String, layer: Int?) throws -> ReachableKeycode {
        ReachableKeycode(key: key, keycode: try qmk.evaluate(keycode), layer: layer)
    }

    // MARK: Ploopy A+

    func testStockKeymapHasNoWarnings() throws {
        XCTAssertEqual(aplusAnalysis(try stockKeymap()).warnings, [])
    }

    /// Without TG(LAYER_CONTROL) on layer 0, right-handed users can't reach the Control layer, nor
    /// the left-handed layer, which only the Control layer's PKC_TGL_MIRROR turns on. In
    /// left-handed mode, layer 1's own TG(LAYER_CONTROL) still works.
    func testRemovingTheBaseLayerControlKeyLosesControlInRightHandedMode() throws {
        let keymap = try stockKeymap(changing: [(0, rightWheel, "KC_NO")])
        XCTAssertEqual(aplusAnalysis(keymap).warnings, [
            .unreachable(layer: 1, mode: "right-handed mode"),
            .unreachable(layer: 2, mode: "right-handed mode"),
        ])
    }

    func testRemovingBothNavigationControlKeysLosesControlInEveryMode() throws {
        let keymap = try stockKeymap(changing: [(0, rightWheel, "KC_NO"), (1, leftWheel, "KC_NO")])
        XCTAssertEqual(aplusAnalysis(keymap).warnings, [
            .unreachable(layer: 1, mode: "right-handed mode"),
            .unreachable(layer: 2, mode: nil),
        ])
    }

    func testControlLayerWithoutItsToggleHasNoWayBack() throws {
        let keymap = try stockKeymap(changing: [(2, leftWheel, "KC_NO"), (2, rightWheel, "KC_NO")])
        XCTAssertEqual(aplusAnalysis(keymap).warnings, [.noWayBack(layer: 2, mode: nil)])
    }

    func testLayerWithButtonsButNoWayInIsUnreachable() throws {
        let keymap = try stockKeymap(changing: [(3, 0, "KC_A")])
        XCTAssertEqual(aplusAnalysis(keymap).warnings, [.unreachable(layer: 3, mode: nil)])
    }

    /// With KC_TRNS on the Control layer's wheel presses, the right wheel press falls through to
    /// layer 0's TG(LAYER_CONTROL) (and, in left-handed mode, the left one to layer 1's).
    func testTransparentExitsFallThroughToTheLayersBelow() throws {
        let keymap = try stockKeymap(changing: [(2, leftWheel, "_______"), (2, rightWheel, "_______")])
        XCTAssertEqual(aplusAnalysis(keymap).warnings, [])
    }

    /// PKC_TGL_MIRROR is the only way to the left-handed layer in right-handed mode.
    func testMirrorKeyCountsAsALayerSwitch() throws {
        let withoutCustomKeys = aplusAnalysis(try stockKeymap(), customLayerKeys: [:])
        XCTAssertEqual(withoutCustomKeys.warnings, [.unreachable(layer: 1, mode: "right-handed mode")])
    }

    /// In left-handed mode, layer 1 is on at startup and has no KC_TRNS, so it covers every
    /// layer-0 key; only the Control layer's PKC_TGL_MIRROR can turn it off. Without layer 1's
    /// TG(LAYER_CONTROL), left-handed users lose the Control layer (and with it DPI and the
    /// left-handed setting itself).
    func testLeftHandedLayerCoversTheBaseLayersControlKey() throws {
        let keymap = try stockKeymap(changing: [(1, leftWheel, "KC_NO")])
        let warnings = aplusAnalysis(keymap).warnings
        XCTAssertTrue(warnings.contains(.unreachable(layer: 2, mode: "left-handed mode")), "\(warnings)")
    }

    /// TG(3) on layer 0's lower-right button; layer 3 has one key and is transparent elsewhere, so
    /// that button falls through to layer 0's TG(3) and switches layer 3 off again. The Control
    /// layer, whose keys would cover it, is never on together with layer 3 when that matters:
    /// its own TG(LAYER_CONTROL) (reached through layer 3's transparent wheel press) turns it off.
    func testFallThroughExitIsNotCoveredByAnInactiveLayer() throws {
        let keymap = try stockKeymap(changing: [(0, 5, "TG(3)"), (3, 0, "KC_A")])
        let warnings = aplusAnalysis(keymap).warnings
        XCTAssertEqual(warnings, [])
    }

    // MARK: QMK layer semantics

    func testEffectiveKeycodeFollowsTransparentKeysThroughActiveLayers() throws {
        let analysis = try generic([
            ["KC_A", "KC_B", "KC_C", "KC_D"],
            ["_______", "KC_X", "_______", "_______"],
            ["_______", "_______", "KC_Y", "_______"],
            ["_______", "_______", "_______", "_______"],
        ])
        XCTAssertEqual(analysis.effectiveKeycode(layer: 2, key: 0, active: [0, 1, 2]), try qmk.evaluate("KC_A"))
        XCTAssertEqual(analysis.effectiveKeycode(layer: 2, key: 1, active: [0, 1, 2]), try qmk.evaluate("KC_X"))
        XCTAssertEqual(analysis.effectiveKeycode(layer: 2, key: 2, active: [0, 1, 2]), try qmk.evaluate("KC_Y"))
        // Inactive layers are skipped.
        XCTAssertEqual(analysis.effectiveKeycode(layer: 2, key: 1, active: [0, 2]), try qmk.evaluate("KC_B"))
        XCTAssertEqual(analysis.effectiveKeycode(layer: 3, key: 3, active: [0, 3]), try qmk.evaluate("KC_D"))
        // Layers above the top layer don't count.
        XCTAssertEqual(analysis.effectiveKeycode(layer: 1, key: 2, active: [0, 1, 2]), try qmk.evaluate("KC_C"))
    }

    /// When every active layer is transparent, QMK ends at layer 0's KC_TRNS, which does nothing.
    func testAllTransparentKeyDoesNothing() throws {
        let analysis = try generic([["_______", "KC_A"], ["_______", "_______"]])
        let value = analysis.effectiveKeycode(layer: 1, key: 0, active: [0, 1])
        XCTAssertTrue([0x0000, 0x0001].contains(value), String(format: "0x%04X", value))
    }

    /// Keys only fall through to layers that are on: layer 1's TG(2) can't get anyone out of
    /// layer 2, because nothing turns layer 1 on.
    func testTransparentKeysOnlyReachActiveLayers() throws {
        let analysis = try generic([
            ["TG(2)", "KC_A"],
            ["KC_X", "TG(2)"],
            ["KC_B", "_______"],
        ])
        XCTAssertEqual(analysis.warnings, [.unreachable(layer: 1, mode: nil), .noWayBack(layer: 2, mode: nil)])
    }

    /// MO, LT and LM turn their layer off on release, OSL after the next key press.
    func testMomentaryAndOneShotLayersNeedNoWayBack() throws {
        let analysis = try generic([
            ["MO(1)", "LT(2, KC_A)", "LM(3, MOD_LSFT)", "OSL(4)"],
            ["KC_B", "KC_B", "KC_B", "KC_B"],
            ["KC_C", "KC_C", "KC_C", "KC_C"],
            ["KC_D", "KC_D", "KC_D", "KC_D"],
            ["KC_E", "KC_E", "KC_E", "KC_E"],
        ])
        XCTAssertEqual(analysis.reachableLayers(from: [0]), [0, 1, 2, 3, 4])
        XCTAssertEqual(analysis.warnings, [])
    }

    /// TG toggles; TT toggles when tapped; TO(n) leaves every layer but n and the default layer.
    func testLatchedLayersAndTheirExits() throws {
        XCTAssertEqual(try generic([["TG(1)", "KC_A"], ["KC_B", "TG(1)"]]).warnings, [])
        XCTAssertEqual(try generic([["TT(1)", "KC_A"], ["KC_B", "TT(1)"]]).warnings, [])
        XCTAssertEqual(try generic([["TO(1)", "KC_A"], ["KC_B", "TO(0)"]]).warnings, [])
        XCTAssertEqual(try generic([["TG(1)", "KC_A"], ["KC_B", "KC_C"]]).warnings, [.noWayBack(layer: 1, mode: nil)])
        XCTAssertEqual(try generic([["TO(1)", "KC_A"], ["KC_B", "TO(1)"]]).warnings, [.noWayBack(layer: 1, mode: nil)])
    }

    /// MO(n) is ACTION_LAYER_ON_OFF: `layer_on` on press and `layer_off` on release
    /// (quantum/action.c, OP_ON_OFF), so pressing the layer-0 MO(1) that layer 1's KC_TRNS falls
    /// through to also switches off a layer 1 that TG(1) latched on.
    func testReleasingMomentaryKeyTurnsOffAToggledLayer() throws {
        let warnings = try generic([["MO(1)", "TG(1)"], ["_______", "KC_X"]]).warnings
        XCTAssertEqual(warnings, [])
    }

    /// DF(1) makes layer 1 the default layer (`default_layer_set`, quantum/action.c), and DF(0)
    /// on it makes layer 0 the default again, which is a way back.
    func testDefaultLayerSwitchesBack() throws {
        let warnings = try generic([["DF(1)", "KC_A"], ["DF(0)", "KC_B"]]).warnings
        XCTAssertEqual(warnings, [])
    }

    /// TO(0) only turns off the layers above the default layer (`layer_move` sets `layer_state`;
    /// `default_layer_state` stays), so it doesn't undo DF(1).
    func testDefaultLayerWithoutADefaultLayerKeyHasNoWayBack() throws {
        XCTAssertEqual(try generic([["DF(1)", "KC_A"], ["TO(0)", "KC_B"]]).warnings, [.noWayBack(layer: 1, mode: nil)])
    }

    /// Fifteen independent toggles make 2^15 combinations, more than the search follows. The
    /// analysis then reports nothing rather than guessing, and counts every layer as reachable.
    func testTooManyLayerCombinationsGiveNoWarnings() throws {
        let toggles = (1...15).map { "TG(\($0))" }
        var layers = [toggles + ["KC_A"]]
        layers += (1...15).map { _ in Array(repeating: "_______", count: 16) }
        layers.append(Array(repeating: "KC_B", count: 16)) // layer 16: nothing turns it on
        let analysis = try generic(layers)
        XCTAssertEqual(analysis.warnings, [])
        XCTAssertEqual(analysis.reachableLayers(from: [0]), Set(0...16))
    }

    func testLayersBeyondTheLayerCountAreIgnored() throws {
        let analysis = try generic([["TG(9)", "KC_A"], ["KC_B", "TG(1)"]])
        XCTAssertEqual(analysis.reachableLayers(from: [0]), [0])
        XCTAssertEqual(analysis.warnings, [.unreachable(layer: 1, mode: nil)])
    }

    func testKeymapIsReadInMatrixOrder() throws {
        let analysis = try generic([["KC_A", "KC_B", "KC_C"], ["KC_D", "KC_E", "KC_F"]])
        XCTAssertEqual(analysis.keycode(layer: 1, key: 2), try qmk.evaluate("KC_F"))
        XCTAssertEqual(analysis.keycode(layer: 0, key: 1), try qmk.evaluate("KC_B"))
    }

    func testDefaultStartStateIsTheBaseLayer() {
        let base = [StartState(layers: [0], name: nil)]
        XCTAssertEqual(LayerAnalysis(keymap: [], layerCount: 1, keyCount: 1).startStates, base)
        XCTAssertEqual(LayerAnalysis(keymap: [], layerCount: 1, keyCount: 1, startStates: []).startStates, base)
    }

    // MARK: What keys send after layer changes

    /// While MO(1) is held, key 1 sends layer 1's KC_B. Key 0 is the one held, so layer 1's KC_X
    /// can't be pressed.
    func testReachableKeycodesNameTheLayerAndSkipTheHeldKey() throws {
        let keys = try layerKeymap([["MO(1)", "KC_A"], ["KC_X", "KC_B"]])
        XCTAssertEqual(keys.reachableKeycodes(from: LayerState(startingWith: [0])), [
            try reachable(0, "MO(1)", layer: nil),
            try reachable(1, "KC_A", layer: nil),
            try reachable(1, "KC_B", layer: 1),
        ])
    }

    /// Base layer 0 with layer 1 on, like the A+ in left-handed mode. TO(2) turns layer 1 off
    /// (`layer_move`), so key 1, transparent on layer 2, falls through to the base layer's KC_B.
    func testReachableKeycodesFollowToAndFallThroughToTheBase() throws {
        let keys = try layerKeymap([["KC_A", "KC_B"], ["TO(2)", "KC_C"], ["TO(1)", "_______"]])
        XCTAssertEqual(keys.reachableKeycodes(from: LayerState(startingWith: [0, 1])), [
            try reachable(0, "TO(2)", layer: nil),
            try reachable(1, "KC_C", layer: nil),
            try reachable(1, "KC_B", layer: 0),
            try reachable(0, "TO(1)", layer: 2),
        ])
    }

    /// LM(1, MOD_LGUI) holds ⌘ down along with layer 1 (`ACT_LAYER_MODS` in `action.c`), so key 1
    /// sends ⌘B there, which takes two keys: layer 1's KC_B isn't listed. Layer 2, which key 2
    /// turns on meanwhile, stays on after letting go, so layer 2's KC_C is.
    func testReachableKeycodesSkipMomentsWithALayerModKeyHeld() throws {
        let keys = try layerKeymap([["LM(1, MOD_LGUI)", "KC_A", "KC_NO"],
                                    ["_______", "KC_B", "TG(2)"],
                                    ["_______", "KC_C", "_______"]])
        XCTAssertEqual(keys.reachableKeycodes(from: LayerState(startingWith: [0])), [
            try reachable(0, "LM(1, MOD_LGUI)", layer: nil),
            try reachable(1, "KC_A", layer: nil),
            try reachable(2, "KC_NO", layer: nil),
            try reachable(1, "KC_C", layer: 2),
        ])
    }

    /// Key 2 holds TG(1), and key 1 sends C only on layer 1. A search that presses only keys 0
    /// and 1, the way a device without a button at key 2 is used, never turns layer 1 on. Keys
    /// outside the matrix are ignored.
    func testReachableKeycodesPressOnlyTheGivenKeys() throws {
        let layers = [["KC_A", "KC_B", "TG(1)"], ["_______", "KC_C", "_______"]]
        let keymap = try layers.flatMap { try $0.map(qmk.evaluate) }
        let start = LayerState(startingWith: [0])
        let buttons = LayerKeymap(keymap: keymap, keyCount: 3, layerCount: 2, customLayerKeys: [:], pressing: [1, 0, 7])
        XCTAssertEqual(buttons.reachableKeycodes(from: start), [
            try reachable(0, "KC_A", layer: nil),
            try reachable(1, "KC_B", layer: nil),
        ])
        XCTAssertEqual(try layerKeymap(layers).reachableKeycodes(from: start), [
            try reachable(0, "KC_A", layer: nil),
            try reachable(1, "KC_B", layer: nil),
            try reachable(2, "TG(1)", layer: nil),
            try reachable(1, "KC_C", layer: 1),
        ])
    }

    /// Which keys end a one-shot layer as they go down (`process_action` in `action.c`): all but
    /// one-shot modifiers and keys whose action carries a modifier key's code
    /// (`IS_MODIFIER_KEYCODE`). Mod-taps count by their tap; one with KC_NO or KC_TRNS to tap is
    /// a one-shot modifier or a modifier toggle (`MODS_ONESHOT`, `MODS_TAP_TOGGLE`). LM keeps
    /// right-hand modifiers in the high four bits of that code, and TO, DF and TG a layer's group
    /// of four in the high three bits.
    func testWhichKeysEndAOneShotLayer() throws {
        let ending = ["KC_A", "KC_NO", "_______", "MS_BTN1", "MS_UP", "KC_AUDIO_MUTE", "LGUI(KC_C)",
                      "MT(MOD_LCTL, KC_A)", "LT(1, KC_A)", "LT(1, KC_NO)", "LM(1, MOD_LSFT)", "LM(1, MOD_RSFT)",
                      "MO(1)", "OSL(1)", "TT(1)", "TG(1)", "TO(1)", "DF(1)", "PDF(1)", "TG(27)", "TO(31)",
                      "QK_MACRO_0", "QK_KB_0", "QK_USER_0"]
        let notEnding = ["KC_LEFT_CTRL", "KC_RIGHT_GUI", "LCTL(KC_LEFT_SHIFT)", "MT(MOD_LCTL, KC_LEFT_SHIFT)",
                         "MT(MOD_LCTL, KC_NO)", "MT(MOD_LCTL, _______)", "LT(1, KC_LEFT_SHIFT)", "OSM(MOD_LSFT)",
                         "LM(1, MOD_RSFT | MOD_RALT | MOD_RGUI)", "TO(28)", "DF(29)", "TG(30)"]
        for keycode in ending {
            XCTAssertTrue(LayerKeymap.endsOneShotLayer(KeyAction(rawValue: try qmk.evaluate(keycode))), keycode)
        }
        for keycode in notEnding {
            XCTAssertFalse(LayerKeymap.endsOneShotLayer(KeyAction(rawValue: try qmk.evaluate(keycode))), keycode)
        }
    }

    /// OSL(2) turns layer 2 on until a key that isn't a modifier goes down (`process_action` in
    /// `action.c`), and LT(1, KC_LEFT_SHIFT) counts as a modifier there. Every key on layer 2 is
    /// one, so layer 2 stays on, and its KC_LEFT_CTRL covers layer 1's KC_X: key 2 never sends X,
    /// whether OSL(2) is tapped first or still held when LT(1, KC_LEFT_SHIFT) goes down.
    func testOneShotLayerStaysOnWhileOnlyModifiersGoDown() throws {
        let keys = try layerKeymap([["OSL(2)", "KC_B", "KC_C"],
                                    ["_______", "_______", "KC_X"],
                                    ["KC_LEFT_CTRL", "LT(1, KC_LEFT_SHIFT)", "KC_LEFT_CTRL"]])
        XCTAssertEqual(keys.reachableKeycodes(from: LayerState(startingWith: [0])), [
            try reachable(0, "OSL(2)", layer: nil),
            try reachable(1, "KC_B", layer: nil),
            try reachable(2, "KC_C", layer: nil),
            try reachable(0, "KC_LEFT_CTRL", layer: 2),
            try reachable(1, "LT(1, KC_LEFT_SHIFT)", layer: 2),
            try reachable(2, "KC_LEFT_CTRL", layer: 2),
        ])
    }

    /// A key that isn't a modifier ends the one-shot layer as it goes down, before its own action,
    /// or, while the OSL button is still held, when that is let go (`clear_oneshot_layer_state`).
    /// Layer 2's MO(1) does: with it held, key 2 sends layer 1's KC_X, and layer 2's KC_Y only
    /// until the OSL button is let go.
    func testKeyThatIsNotAModifierEndsTheOneShotLayer() throws {
        let keys = try layerKeymap([["OSL(2)", "KC_B", "KC_C"],
                                    ["_______", "_______", "KC_X"],
                                    ["_______", "MO(1)", "KC_Y"]])
        XCTAssertEqual(keys.reachableKeycodes(from: LayerState(startingWith: [0])), [
            try reachable(0, "OSL(2)", layer: nil),
            try reachable(1, "KC_B", layer: nil),
            try reachable(2, "KC_C", layer: nil),
            try reachable(2, "KC_X", layer: 1),
            try reachable(1, "MO(1)", layer: 2),
            try reachable(2, "KC_Y", layer: 2),
        ])
    }

    /// A custom key runs before QMK ends a one-shot layer (`process_record_quantum` comes before
    /// `process_action`), so one that toggles the one-shot layer itself leaves it off.
    func testCustomLayerKeyRunsBeforeTheOneShotLayerEnds() throws {
        let toggle = try qmk.evaluate("QK_KB_0")
        let transparent = try qmk.evaluate("_______")
        let keys = LayerKeymap(keymap: [try qmk.evaluate("OSL(1)"), toggle, transparent, transparent],
                               keyCount: 2, layerCount: 2, customLayerKeys: [toggle: 1])
        let graph = try XCTUnwrap(keys.graph(from: LayerState(startingWith: [0])))
        let waiting = graph.moments.filter { !$0.isAtRest && $0.held.isEmpty }
        XCTAssertFalse(waiting.isEmpty, "tapping OSL(1) leaves layer 1 waiting for a press")
        for moment in waiting {
            for (next, keycode) in keys.successors(of: moment) where keycode == toggle {
                XCTAssertFalse(next.layers.active.contains(1), "\(moment) -> \(next)")
            }
        }
    }

    /// A quick second tap of OSL turns its layer off as it is let go, even a layer TG turned on
    /// (OP_ONESHOT with `tap_count > 1` in `process_action`). Here that is the only way back
    /// from layer 1: its other keys are modifiers, which don't end a one-shot layer, and a slow
    /// second tap only starts the one-shot layer again.
    func testQuickSecondTapOfOneShotLayerKeyIsAWayBack() throws {
        let analysis = try generic([["TG(1)", "OSL(1)", "KC_A"],
                                    ["KC_LEFT_SHIFT", "_______", "KC_LEFT_CTRL"]])
        XCTAssertEqual(analysis.warnings, [])
    }

    /// A one-shot layer stays on until a key that isn't a modifier goes down (`process_action` in
    /// `action.c`). Every key on layer 1 is a modifier, and KC_LEFT_CTRL covers the OSL button,
    /// so after a tap of OSL(1) nothing turns layer 1 off again, though no button is held.
    func testOneShotLayerWithOnlyModifiersHasNoWayBack() throws {
        XCTAssertEqual(try generic([["OSL(1)", "KC_A"], ["KC_LEFT_CTRL", "KC_LEFT_SHIFT"]]).warnings,
                       [.noWayBack(layer: 1, mode: nil)])
    }

    /// QMK keeps one one-shot layer (`set_oneshot_layer` in `action_util.c` overwrites it). Hold
    /// OSL(1), tap OSL(2), let go of OSL(1) and press KC_C: layer 2 goes off, but layer 1 stays on
    /// with nothing left to turn it off, because KC_LEFT_CTRL is a modifier and layer 1's OSL(2)
    /// only turns layer 2 on and off again.
    func testOneShotLayerTakenOverByAnotherHasNoWayBack() throws {
        XCTAssertEqual(try generic([["OSL(1)", "KC_A", "KC_B"],
                                    ["KC_LEFT_CTRL", "OSL(2)", "KC_C"],
                                    ["KC_LEFT_CTRL", "KC_LEFT_CTRL", "KC_C"]]).warnings,
                       [.noWayBack(layer: 1, mode: nil)])
    }

    /// Letting go of any OSL button clears the one-shot layer's ONESHOT_PRESSED
    /// (`clear_oneshot_layer_state` in `action_util.c`), whichever button turned it on. Hold
    /// OSL(1), hold OSL(2), press KC_X and let go of OSL(1): layer 2 goes off while OSL(2) is
    /// still held, and layer 1 stays on.
    func testLettingGoOfAnyOneShotButtonCanEndTheOneShotLayer() throws {
        let keys = try layerKeymap([["OSL(1)", "KC_A", "KC_B"],
                                    ["_______", "OSL(2)", "KC_C"],
                                    ["_______", "_______", "KC_X"]])
        let graph = try XCTUnwrap(keys.graph(from: LayerState(startingWith: [0])))
        XCTAssertTrue(graph.moments.contains { $0.held == [1: 2] && $0.oneShot == nil && $0.layers.active == [0, 1] },
                      "OSL(2) held, layer 2 off, layer 1 on")
    }

    /// A key ends a one-shot layer before its own action runs (`process_action` in `action.c`),
    /// so TG(1) pressed while one-shot layer 1 waits turns it off and then on again.
    func testToggleForAWaitingOneShotLayerTurnsItOnAgain() throws {
        let keys = try layerKeymap([["TG(1)", "KC_A"], ["OSL(1)", "TG(1)"]])
        let toggle = try qmk.evaluate("TG(1)")
        var waiting = LayerMoment(layers: LayerState(startingWith: [0]))
        waiting.layers.on.insert(1)
        waiting.oneShot = OneShotLayer(layer: 1, isPressed: false, waitsForPress: true)
        let presses = keys.successors(of: waiting).filter { $0.keycode == toggle }
        XCTAssertEqual(presses.count, 1)
        XCTAssertEqual(presses.first?.moment.layers.active, [0, 1])
        XCTAssertNil(presses.first?.moment.oneShot)
    }

    /// Past the search limit, only the moments found first count: layer 1, which the first
    /// toggle turns on, is among them, and layer 16, which nothing turns on, never is.
    func testReachableKeycodesPastTheSearchLimitListOnlyReachableLayers() throws {
        let toggles = (1...15).map { "TG(\($0))" }
        var layers = [toggles + ["KC_A"]]
        layers.append(Array(repeating: "_______", count: 15) + ["KC_C"])
        layers += (2...15).map { _ in Array(repeating: "_______", count: 16) }
        layers.append(Array(repeating: "KC_B", count: 16)) // layer 16: nothing turns it on
        let keys = try layerKeymap(layers)
        let start = LayerState(startingWith: [0])
        XCTAssertNil(keys.graph(from: start))
        let found = keys.reachableKeycodes(from: start)
        XCTAssertTrue(found.contains(try reachable(15, "KC_C", layer: 1)), "\(found)")
        XCTAssertFalse(found.contains { $0.layer == 16 }, "\(found)")
    }
}
