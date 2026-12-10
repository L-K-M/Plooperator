import Foundation

/// How to change the settings an A+ trackball keeps to itself, worked out from the current
/// keymap so it stays true after buttons are remapped: which buttons turn the Control layer on
/// in each start state (right-handed or left-handed mode), what the Control layer's buttons do,
/// and how to leave it again.
///
/// Layers follow QMK's rules. The active layers are the ones turned on plus the base (default)
/// layer, and a press runs the keycode of the highest active layer that isn't transparent at
/// that button, or layer 0's keycode if all of them are.
struct ControlLayerGuide {
    /// A button and the keycode it sends.
    struct Step: Identifiable, Hashable {
        var id: MatrixPosition { button.position }
        let button: ButtonSpec
        let keycode: UInt16
    }

    /// A button on the Control layer that runs one of the device's own functions.
    struct Setting: Identifiable, Hashable {
        var id: MatrixPosition { button.position }
        let button: ButtonSpec
        let function: CustomKeycode
    }

    /// How a way into the layer behaves, which decides how to leave it.
    enum EntryKind: Hashable {
        /// On while the button is held (MO, LT, LM).
        case hold
        /// On for the next press only (OSL).
        case oneShot
        /// Stays on until something turns it off (TG, TT, TO, custom layer keys).
        case latch
        /// Becomes the base layer until the trackball restarts (DF).
        case base
        /// Becomes the base layer, saved on the trackball so it stays after a restart (PDF).
        case savedBase
    }

    /// The layer in one start state.
    struct Mode: Hashable {
        let state: StartState
        /// Buttons that turn the layer on right after the trackball starts in this state.
        let ways: [Step]
        /// How the layer can be turned on in this state, directly or through other layers.
        let entryKinds: Set<EntryKind>
        /// Whether some sequence of presses turns the layer on, possibly through other layers.
        let isReachable: Bool
        /// Buttons on the layer that turn it off again once it is on (TG, TT, TO).
        let exits: [Step]
        /// Buttons that make another layer the base again once this layer is the base (DF, PDF).
        let baseExits: [Step]
    }

    let layer: Int
    let modes: [Mode]
    /// The layer's buttons that run one of the device's own functions, in drawing order.
    let settings: [Setting]

    init(profile: DeviceProfile, keymap: [UInt16], layerCount: Int, layer: Int = 2) {
        self.layer = layer
        let keys = LayerKeymap(keymap: keymap, keyCount: profile.keyCount, layerCount: layerCount,
                               customLayerKeys: profile.layerKeys)
        let exists = layer < layerCount
        let startStates = profile.startStates.isEmpty ? [StartState(layers: [0], name: nil)] : profile.startStates

        /// The buttons whose keycode in `state` passes `test`.
        func steps(in state: LayerState, where test: (UInt16) -> Bool) -> [Step] {
            profile.buttons.compactMap { button in
                let value = keys.effective(button.position.row * profile.columns + button.position.column, in: state)
                return test(value) ? Step(button: button, keycode: value) : nil
            }
        }

        modes = startStates.map { state in
            let start = LayerState(startingWith: state.layers)
            let ways = steps(in: start) { Self.entryKind($0, layer: layer, customLayerKeys: profile.layerKeys) != nil }
            guard exists else {
                return Mode(state: state, ways: ways, entryKinds: [], isReachable: false, exits: [], baseExits: [])
            }
            let entries = keys.entries(into: layer, from: start)
            var turnedOn = start
            turnedOn.on.insert(layer)
            var madeBase = start
            madeBase.base = layer
            return Mode(state: state, ways: ways, entryKinds: entries.kinds,
                        isReachable: !entries.kinds.isEmpty || entries.gaveUp,
                        exits: steps(in: turnedOn) { Self.leaves($0, layer: layer, customLayerKeys: profile.layerKeys) },
                        baseExits: steps(in: madeBase) { Self.changesBase($0, from: layer) })
        }
        settings = exists ? profile.buttons.compactMap { button in
            let key = button.position.row * profile.columns + button.position.column
            return profile.customKeycode(keys.keycode(layer: layer, key: key))
                .map { Setting(button: button, function: $0) }
        } : []
    }

    /// True if no start state can reach the layer.
    var isUnreachable: Bool { modes.allSatisfy { !$0.isReachable } }

    /// True if every start state has the same buttons into the layer.
    var waysAreTheSameInEveryMode: Bool { Set(modes.map(\.ways)).count <= 1 }

    /// True if every start state has the same buttons out of the layer.
    var exitsAreTheSameInEveryMode: Bool { Set(modes.map { [$0.exits, $0.baseExits] }).count <= 1 }

    /// How the layer can be turned on, over all start states, directly or through other layers.
    var entryKinds: Set<EntryKind> { modes.reduce(into: []) { $0.formUnion($1.entryKinds) } }

    /// How to leave `layerName` when only buttons held down or one-shot buttons turn it on, or
    /// nil when other buttons turn it on too. A one-shot layer stays on while its OSL button is
    /// held, and an OSL pressed meanwhile takes it over and leaves it on (`OneShotLayer`), so the
    /// text speaks of a tap. A next press that turns the layer on again, such as TG for it, ends
    /// the one-shot layer first and then turns it back on.
    static func leavingText(for kinds: Set<EntryKind>, layerName: String) -> String? {
        guard !kinds.isEmpty, kinds.isSubset(of: [.hold, .oneShot]) else { return nil }
        let afterATap = "turns off after your next press of another button, unless that button turns it on again. Modifier keys such as Shift don't count."
        switch (kinds.contains(.hold), kinds.contains(.oneShot)) {
        case (true, false):
            return "Let go of the button: \(layerName) is only on while you hold it."
        case (false, true):
            return "If you tap the button that turns it on, \(layerName) \(afterATap)"
        default:
            return "A button that keeps \(layerName) on while you hold it turns it off when you let go. If you tap a one-shot button instead, it \(afterATap)"
        }
    }

    /// How `keycode` turns `layer` on, or nil if it doesn't.
    static func entryKind(_ keycode: UInt16, layer: Int, customLayerKeys: [UInt16: Int]) -> EntryKind? {
        if let target = customLayerKeys[keycode] { return target == layer ? .latch : nil }
        switch KeyAction(rawValue: keycode) {
        case .layer(.momentary, layer), .layerTap(layer, _), .layerMod(layer, _): return .hold
        case .layer(.oneShot, layer): return .oneShot
        case .layer(.defaultLayer, layer): return .base
        case .layer(.persistentDefault, layer): return .savedBase
        case .layer(_, layer): return .latch
        default: return nil
        }
    }

    /// Whether pressing `keycode` while `layer` is turned on (and isn't the base) turns it off.
    static func leaves(_ keycode: UInt16, layer: Int, customLayerKeys: [UInt16: Int]) -> Bool {
        if let target = customLayerKeys[keycode] { return target == layer }
        switch KeyAction(rawValue: keycode) {
        case .layer(.toggle, layer), .layer(.tapToggle, layer): return true
        case .layer(.to, let target): return target != layer
        default: return false
        }
    }

    /// Whether pressing `keycode` while `layer` is the base layer makes another layer the base.
    static func changesBase(_ keycode: UInt16, from layer: Int) -> Bool {
        switch KeyAction(rawValue: keycode) {
        case .layer(.defaultLayer, let target), .layer(.persistentDefault, let target): target != layer
        default: false
        }
    }
}

private extension LayerKeymap {
    /// How the presses that turn `target` on work, over every sequence of presses and releases
    /// from `start` that doesn't turn it on earlier, and whether the search gave up first.
    func entries(into target: Int, from start: LayerState) -> (kinds: Set<ControlLayerGuide.EntryKind>, gaveUp: Bool) {
        if start.active.contains(target) { return ([.latch], false) }
        let first = LayerMoment(layers: start)
        var seen: Set<LayerMoment> = [first]
        var queue = [first]
        var kinds: Set<ControlLayerGuide.EntryKind> = []
        while let moment = queue.popLast() {
            guard seen.count < Self.stateLimit else { return (kinds, true) }
            for (next, keycode) in successors(of: moment) {
                if next.layers.active.contains(target) {
                    if let keycode,
                       let kind = ControlLayerGuide.entryKind(keycode, layer: target, customLayerKeys: customLayerKeys) {
                        kinds.insert(kind)
                    }
                } else if seen.insert(next).inserted {
                    queue.append(next)
                }
            }
        }
        return (kinds, false)
    }
}
