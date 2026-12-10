import Foundation

/// Layer numbers, kept the way QMK keeps `layer_state`: one bit per layer. QMK has at most 32
/// layers, so higher numbers are ignored.
struct LayerSet: Hashable, ExpressibleByArrayLiteral {
    static let capacity = 32

    private(set) var bits: UInt32 = 0

    init() {}

    init(_ layers: some Sequence<Int>) {
        for layer in layers { insert(layer) }
    }

    init(arrayLiteral layers: Int...) {
        self.init(layers)
    }

    func contains(_ layer: Int) -> Bool {
        Self.isValid(layer) && bits & Self.bit(layer) != 0
    }

    mutating func insert(_ layer: Int) {
        guard Self.isValid(layer) else { return }
        bits |= Self.bit(layer)
    }

    mutating func remove(_ layer: Int) {
        guard Self.isValid(layer) else { return }
        bits &= ~Self.bit(layer)
    }

    /// Turns `layer` off if it is on and on if it is off (QMK's `layer_invert`).
    mutating func toggle(_ layer: Int) {
        guard Self.isValid(layer) else { return }
        bits ^= Self.bit(layer)
    }

    func union(_ other: LayerSet) -> LayerSet {
        var result = self
        result.bits |= other.bits
        return result
    }

    /// The layers below `count`, highest first.
    func descending(below count: Int) -> some Sequence<Int> {
        stride(from: min(count, Self.capacity) - 1, through: 0, by: -1).lazy.filter { contains($0) }
    }

    private static func isValid(_ layer: Int) -> Bool { (0..<capacity).contains(layer) }
    private static func bit(_ layer: Int) -> UInt32 { 1 << UInt32(layer) }
}

/// The layers on at one moment, as QMK keeps them: the layers turned on (`layer_state`) and the
/// base layer (`default_layer_state`, which DF and PDF set to a single layer).
struct LayerState: Hashable {
    var on: LayerSet
    var base: Int

    /// A start state's layers: the lowest is the base, the others are turned on.
    init(startingWith layers: Set<Int>) {
        base = layers.min() ?? 0
        on = LayerSet(layers.subtracting([base]))
    }

    var active: LayerSet {
        var result = on
        result.insert(base)
        return result
    }
}

/// A moment in a sequence of presses and releases. A button held down to keep a layer on can't
/// be pressed again until it is let go, which turns its layer off. Letting go of an OSL button
/// changes only the one-shot layer QMK keeps, see `OneShotLayer`.
struct LayerMoment: Hashable {
    var layers: LayerState
    /// Held buttons (key indices) and the layer each one turned on.
    var held: [Int: Int] = [:]
    /// The held buttons that are OSL buttons.
    var heldOneShotKeys: Set<Int> = []
    /// The one-shot layer (OSL) that is on, if any.
    var oneShot: OneShotLayer?

    /// No button is held and no one-shot layer waits for a press, so the layers stay as they are
    /// until the next press.
    var isAtRest: Bool { held.isEmpty && oneShot == nil }
}

/// A one-shot layer that is on, kept as QMK keeps it (`oneshot_layer_data` in `action_util.c`):
/// it goes off when a key that isn't a modifier goes down, or, if an OSL button is still held
/// then, when that is let go. QMK keeps one: an OSL press replaces it, and a layer that an
/// earlier OSL press turned on then stays on until something else turns it off.
struct OneShotLayer: Hashable {
    let layer: Int
    /// Whether no OSL button has been let go since the OSL press that turned the layer on
    /// (`ONESHOT_PRESSED`). QMK keeps this flag for the one-shot layer, not for each button, so
    /// letting go of any OSL button clears it.
    var isPressed: Bool
    /// Whether no key that ends the layer has gone down yet (`ONESHOT_OTHER_KEY_PRESSED`).
    var waitsForPress: Bool
}

/// A keycode a key sends, and the layer it comes from.
struct ReachableKeycode: Hashable {
    let key: Int
    let keycode: UInt16
    /// Nil when the key sends it before anything is pressed.
    let layer: Int?
}

/// A keymap read with QMK's layer rules (`quantum/action_layer.c` and `quantum/action.c`), for
/// working out which layers sequences of presses and releases turn on and off.
///
/// The model follows each button press and release:
/// - TG and custom layer keys toggle their layer, TO turns every other layer off, and DF and PDF
///   make their layer the base.
/// - MO, LT and LM keep their layer on while held, and letting go turns it off, even if
///   something else had turned it on.
/// - OSL turns its layer on until a key that isn't a modifier goes down, or, if an OSL button is
///   still held then, until that is let go (`endsOneShotLayer(_:)`). Tapped again quickly while
///   its layer waits for a press, it turns the layer off as it is let go. Pressed while another
///   OSL button is held, it takes over the one-shot layer, and the other layer stays on.
/// - TT toggles when tapped and works like MO when held.
///
/// Approximations: TT held while its layer is on turns it off in QMK but keeps it on in the
/// model. A quick second tap of OSL counts for any OSL button of the waiting layer, though QMK
/// needs the same button, tapped again before any other key; that can only add ways back. Keys
/// that switch to a layer at or above `layerCount` are taken to do nothing (see there). One-shot
/// keys are taken to be on, as QMK has them by default (Plooperator can't read `keymap_config`),
/// with no ONESHOT_TIMEOUT or ONESHOT_TAP_TOGGLE, as the A+ firmware is built.
struct LayerKeymap {
    /// The most moments a search visits. Stock-like keymaps need a few dozen; one that needs more
    /// has so many combinations of layers that the callers stop following it.
    static let stateLimit = 20_000

    private static let transparent: UInt16 = 0x0001

    let keymap: [UInt16]
    let keyCount: Int
    /// Layers at or above this number aren't in the keymap. QMK still turns them on, as far as
    /// its layer state (`layer_state_t`) has bits for them, and every key on them reads as
    /// KC_NO (`keycode_at_keymap_location` in `dynamic_keymap.c`), so no button does anything
    /// while one is on. The model takes keys that switch to them to do nothing; the action
    /// picker doesn't offer them.
    let layerCount: Int
    /// Custom keycodes that toggle a layer (e.g. the A+ "toggle left-handed mode").
    let customLayerKeys: [UInt16: Int]
    /// The keys that sequences of presses press, in order.
    private let pressableKeys: [Int]

    /// MODS_TAP_TOGGLE (`action_code.h`): a mod-tap whose tap key is this or lower (MODS_ONESHOT)
    /// works as a one-shot modifier or a modifier toggle instead.
    private static let modsTapToggle: UInt8 = 0x01

    /// A keymap whose searches press every matrix position.
    init(keymap: [UInt16], keyCount: Int, layerCount: Int, customLayerKeys: [UInt16: Int]) {
        self.init(keymap: keymap, keyCount: keyCount, layerCount: layerCount, customLayerKeys: customLayerKeys,
                  pressing: 0..<keyCount)
    }

    /// A keymap whose searches press only `keys` (key indices), such as the matrix positions a
    /// device has buttons at. QMK runs a position's keycode only when a switch there goes down.
    init(keymap: [UInt16], keyCount: Int, layerCount: Int, customLayerKeys: [UInt16: Int],
         pressing keys: some Sequence<Int>) {
        self.keymap = keymap
        self.keyCount = keyCount
        self.layerCount = min(layerCount, LayerSet.capacity)
        self.customLayerKeys = customLayerKeys
        pressableKeys = Set(keys).filter { (0..<keyCount).contains($0) }.sorted()
    }

    func keycode(layer: Int, key: Int) -> UInt16 {
        let index = layer * keyCount + key
        return keymap.indices.contains(index) ? keymap[index] : 0x0000
    }

    /// What pressing `key` does with `active` layers on: the keycode of the highest active layer
    /// that isn't transparent there, or layer 0's keycode if they all are (QMK's
    /// `layer_switch_get_layer`).
    func effective(_ key: Int, among active: LayerSet) -> UInt16 {
        source(of: key, among: active).keycode
    }

    func effective(_ key: Int, in state: LayerState) -> UInt16 {
        effective(key, among: state.active)
    }

    /// The keycode `key` runs with `active` layers on, and the layer it comes from (QMK's
    /// `layer_switch_get_layer`): the highest active layer where it isn't transparent, or layer 0
    /// if it is transparent on all of them.
    private func source(of key: Int, among active: LayerSet) -> (keycode: UInt16, layer: Int) {
        for layer in active.descending(below: layerCount) {
            let value = keycode(layer: layer, key: key)
            if value != Self.transparent { return (value, layer) }
        }
        return (keycode(layer: 0, key: key), 0)
    }

    /// The moments one press or one release away from `moment`, each with the keycode pressed
    /// (nil for a release). Presses that change nothing are left out.
    func successors(of moment: LayerMoment) -> [(moment: LayerMoment, keycode: UInt16?)] {
        var result: [(moment: LayerMoment, keycode: UInt16?)] = []
        for (key, layer) in moment.held {
            result.append((releasing(key, holding: layer, in: moment), nil))
        }
        for key in pressableKeys where moment.held[key] == nil {
            let keycode = effective(key, in: moment.layers)
            result += pressing(keycode, key: key, in: moment).map { ($0, keycode) }
        }
        return result
    }

    /// Every moment that sequences of presses and releases reach from `start`, and the steps
    /// between them; nil if there are more than `stateLimit`.
    func graph(from start: LayerState) -> LayerGraph? {
        let found = search(from: start)
        return found.isComplete ? LayerGraph(moments: found.moments, next: found.next) : nil
    }

    /// What each key that searches press sends before anything is pressed (layer nil), then
    /// every other keycode it sends in the moments that presses and releases reach from `start`,
    /// with the layer that keycode comes from. A key held to keep a layer on sends nothing else
    /// while held, so it is skipped there, as in `successors(of:)`. Moments in which a layer-mod
    /// key may be held are skipped too (`mayHoldModifiers(_:)`). Past `stateLimit` moments only
    /// the moments found first count: everything listed is reachable, but some keycodes may be
    /// missing.
    func reachableKeycodes(from start: LayerState) -> [ReachableKeycode] {
        let first = pressableKeys.map { ReachableKeycode(key: $0, keycode: effective($0, in: start), layer: nil) }
        let initial = Dictionary(uniqueKeysWithValues: first.map { ($0.key, $0.keycode) })
        var later = Set<ReachableKeycode>()
        for moment in search(from: start).moments.dropFirst() where !mayHoldModifiers(moment) {
            for key in pressableKeys where moment.held[key] == nil {
                let found = source(of: key, among: moment.layers.active)
                guard found.keycode != initial[key] else { continue }
                later.insert(ReachableKeycode(key: key, keycode: found.keycode, layer: found.layer))
            }
        }
        return first + later.sorted { ($0.layer ?? 0, $0.key) < ($1.layer ?? 0, $1.key) }
    }

    /// Whether a key held in `moment` may be a layer-mod key (LM) with modifiers. QMK holds those
    /// down as long as the layer (`ACT_LAYER_MODS` in `action.c`), so every key pressed meanwhile
    /// sends them too: a shortcut that takes two keys. A moment doesn't record the keycode a held
    /// key was pressed as, so an LM for its layer on any layer of that key counts. That can only
    /// leave keycodes out, never list one a key doesn't send.
    private func mayHoldModifiers(_ moment: LayerMoment) -> Bool {
        for (key, layer) in moment.held {
            for keymapLayer in 0..<layerCount {
                if case .layerMod(layer, let modifiers) = KeyAction(rawValue: keycode(layer: keymapLayer, key: key)),
                   !modifiers.isEmpty {
                    return true
                }
            }
        }
        return false
    }

    /// Moments reached from `start` in breadth-first order and the steps between them, up to
    /// `stateLimit` moments. Every moment returned is reachable; `isComplete` is false when the
    /// search stopped with more to find.
    private func search(from start: LayerState) -> (moments: [LayerMoment], next: [[Int]], isComplete: Bool) {
        let first = LayerMoment(layers: start)
        var moments = [first]
        var indices = [first: 0]
        var next: [[Int]] = []
        var current = 0
        while current < moments.count {
            var targets = Set<Int>()
            for (moment, _) in successors(of: moments[current]) {
                if let index = indices[moment] {
                    targets.insert(index)
                    continue
                }
                guard moments.count < Self.stateLimit else { return (moments, next, false) }
                indices[moment] = moments.count
                targets.insert(moments.count)
                moments.append(moment)
            }
            next.append(targets.sorted())
            current += 1
        }
        return (moments, next, true)
    }

    /// The moments after pressing `key`, which sends `keycode`: both tapped and held where the
    /// keycode does either.
    private func pressing(_ keycode: UInt16, key: Int, in moment: LayerMoment) -> [LayerMoment] {
        var tapped = moment

        // A custom key runs in `process_record_quantum`, before QMK ends a one-shot layer.
        if let layer = customLayerKeys[keycode] {
            if layer < layerCount { tapped.layers.on.toggle(layer) }
            Self.endOneShotLayer(in: &tapped)
            return tapped == moment ? [] : [tapped]
        }

        // Any other key ends it first, unless it counts as a modifier.
        let action = KeyAction(rawValue: keycode)
        if Self.endsOneShotLayer(action) { Self.endOneShotLayer(in: &tapped) }
        let withoutLayerChange = tapped == moment ? [] : [tapped]

        guard let layer = action.targetLayer, layer < layerCount else { return withoutLayerChange }
        var held = tapped
        held.layers.on.insert(layer)
        held.held[key] = layer
        switch action {
        case .layer(.toggle, _):
            tapped.layers.on.toggle(layer)
            return [tapped]
        case .layer(.to, _):
            tapped.layers.on = [layer]
            return [tapped]
        case .layer(.defaultLayer, _), .layer(.persistentDefault, _):
            tapped.layers.base = layer
            return [tapped]
        case .layer(.oneShot, _):
            // `set_oneshot_layer` replaces the one-shot layer QMK keeps. A layer that an OSL
            // button still held turned on stays on, and nothing turns it off by itself any more.
            held.oneShot = OneShotLayer(layer: layer, isPressed: true, waitsForPress: true)
            held.heldOneShotKeys.insert(key)
            // Pressed while its layer waits for a press, it can also be the second tap of a quick
            // double tap, which turns the layer off as it is let go (OP_ONESHOT with
            // `tap_count > 1` in `process_action`). While an OSL button is held, it can't be.
            if let waiting = moment.oneShot, waiting.layer == layer, !waiting.isPressed { return [held, tapped] }
            return [held]
        case .layer(.tapToggle, _):
            tapped.layers.on.toggle(layer)
            return [tapped, held]
        case .layerTap:
            // Tapped, it sends its key, which may have ended a one-shot layer.
            return withoutLayerChange + [held]
        case .layer(.momentary, _), .layerMod:
            return [held]
        default:
            return withoutLayerChange
        }
    }

    /// The moment after letting go of `key`, which turned `layer` on. Letting go of an OSL button
    /// doesn't turn its own layer off: it clears the one-shot layer's ONESHOT_PRESSED, whichever
    /// layer that is by then (`clear_oneshot_layer_state` in `action_util.c`). The one-shot layer
    /// goes off if a key that ends it went down meanwhile; otherwise it waits for one.
    private func releasing(_ key: Int, holding layer: Int, in moment: LayerMoment) -> LayerMoment {
        var next = moment
        next.held[key] = nil
        guard next.heldOneShotKeys.remove(key) != nil else {
            next.layers.on.remove(layer)
            return next
        }
        guard var oneShot = next.oneShot, oneShot.isPressed else { return next }
        oneShot.isPressed = false
        if oneShot.waitsForPress {
            next.oneShot = oneShot
        } else {
            next.oneShot = nil
            next.layers.on.remove(oneShot.layer)
        }
        return next
    }

    /// Whether a key that runs `action` ends a one-shot layer as it goes down (`process_action`
    /// in `action.c`). Every key does but a one-shot modifier and a key whose action carries a
    /// modifier key's code (`IS_MODIFIER_KEYCODE`), such as LT(1, KC_LEFT_SHIFT). A mod-tap ends
    /// it only when tapped, and counts that way here: held, it leaves the moment as it was.
    static func endsOneShotLayer(_ action: KeyAction) -> Bool {
        switch action {
        case .basic(let key), .modified(_, let key), .layerTap(_, let key):
            return !MacroCodec.isModifierKey(key)
        case .modTap(_, let key):
            return key > modsTapToggle && !MacroCodec.isModifierKey(key)
        case .oneShotModifiers:
            return false
        case .layerMod(_, let modifiers):
            // ACTION_LAYER_MODS keeps right-hand modifiers in the high four bits of its key code.
            let code = modifiers.contains(.rightSide) ? (modifiers.rawValue & 0x0F) << 4 : modifiers.rawValue
            return !MacroCodec.isModifierKey(code)
        case .layer(.to, let layer), .layer(.defaultLayer, let layer), .layer(.toggle, let layer):
            // ACTION_LAYER_BITOP: the layer's group of four and its bit in that group. For
            // layers 28 to 30 that comes out as a modifier key's code.
            let code = UInt8(layer / 4) << 5 | 1 << UInt8(layer % 4)
            return !MacroCodec.isModifierKey(code)
        default:
            return true
        }
    }

    /// What a key that ends a one-shot layer does to it (`clear_oneshot_layer_state` with
    /// `ONESHOT_OTHER_KEY_PRESSED`): the layer goes off at once, or, while ONESHOT_PRESSED is
    /// set, when an OSL button is let go.
    private static func endOneShotLayer(in moment: inout LayerMoment) {
        guard var oneShot = moment.oneShot, oneShot.waitsForPress else { return }
        guard !oneShot.isPressed else {
            oneShot.waitsForPress = false
            moment.oneShot = oneShot
            return
        }
        moment.oneShot = nil
        moment.layers.on.remove(oneShot.layer)
    }
}

/// The moments reachable from a start state, and the presses and releases between them.
struct LayerGraph {
    let moments: [LayerMoment]
    /// For each moment, the moments one press or release away, as indices into `moments`.
    let next: [[Int]]
    /// The reverse of `next`.
    private let previous: [[Int]]

    init(moments: [LayerMoment], next: [[Int]]) {
        self.moments = moments
        self.next = next
        var previous = Array(repeating: [Int](), count: moments.count)
        for (from, targets) in next.enumerated() {
            for to in targets { previous[to].append(from) }
        }
        self.previous = previous
    }

    /// Every layer some moment has on.
    var activeLayers: LayerSet {
        moments.reduce(into: LayerSet()) { $0 = $0.union($1.layers.active) }
    }

    /// The moments from which some sequence of presses and releases leads to a moment that
    /// passes `test`, including the moments that pass it themselves (as indices).
    func moments(leadingTo test: (LayerMoment) -> Bool) -> Set<Int> {
        var found = Set(moments.indices.filter { test(moments[$0]) })
        var queue = Array(found)
        while let index = queue.popLast() {
            for from in previous[index] where found.insert(from).inserted {
                queue.append(from)
            }
        }
        return found
    }
}
