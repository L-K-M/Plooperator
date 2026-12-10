import Foundation

/// Checks a keymap for layers that can no longer be reached, or not left again, so the app can
/// warn before someone locks themselves out of, say, the A+ Control layer (the only place to
/// change DPI).
///
/// The check follows every sequence of presses and releases with QMK's layer rules
/// (`LayerKeymap`), so a layer that covers another one hides that layer's keys, and a key that
/// falls through to a layer below only works while that layer is on.
///
/// It runs once per start state, because some devices start differently: the A+ starts with
/// only the base layer in right-handed mode, but with the left-handed layer on top of it in
/// left-handed mode, and a Control layer that only the left-handed layer can reach is lost to
/// right-handed users.
struct LayerAnalysis {
    let keymap: [UInt16]
    let layerCount: Int
    let keyCount: Int
    /// The layers that can be on before any button is pressed.
    let startStates: [StartState]
    /// Custom keycodes that toggle a layer (e.g. the A+ "toggle left-handed mode").
    let customLayerKeys: [UInt16: Int]

    enum Warning: Hashable {
        /// Layer has buttons assigned, but nothing turns it on. `mode` names the start state this
        /// only happens in, or is nil if it happens in all of them.
        case unreachable(layer: Int, mode: String?)
        /// Layer can be turned on, but some sequence of presses leaves it on with no way to turn
        /// it off again.
        case noWayBack(layer: Int, mode: String?)
    }

    init(keymap: [UInt16], layerCount: Int, keyCount: Int,
         startStates: [StartState] = [StartState(layers: [0], name: nil)],
         customLayerKeys: [UInt16: Int] = [:]) {
        self.keymap = keymap
        self.layerCount = layerCount
        self.keyCount = keyCount
        self.startStates = startStates.isEmpty ? [StartState(layers: [0], name: nil)] : startStates
        self.customLayerKeys = customLayerKeys
    }

    func keycode(layer: Int, key: Int) -> UInt16 {
        keys.keycode(layer: layer, key: key)
    }

    /// The keycode that runs when `layer` is the highest active layer, following transparent
    /// keys down through the other active layers, and to layer 0 if they are all transparent.
    func effectiveKeycode(layer: Int, key: Int, active: Set<Int>) -> UInt16 {
        var layers = LayerSet(active.filter { $0 < layer })
        layers.insert(layer)
        return keys.effective(key, among: layers)
    }

    /// Layers some sequence of presses can turn on, starting with `start` on. A keymap with too
    /// many combinations of layers to follow has every layer counted as reachable.
    func reachableLayers(from start: Set<Int>) -> Set<Int> {
        let reachable = keys.graph(from: LayerState(startingWith: start))?.activeLayers
        return Set((0..<layerCount).filter { reachable?.contains($0) ?? true })
    }

    var warnings: [Warning] {
        let found = startStates.map { problems(startingWith: $0.layers) }
        var result: [Warning] = []
        for problem in Set(found.flatMap { $0 }).sorted() {
            let states = startStates.indices.filter { found[$0].contains(problem) }
            let names = states.compactMap { startStates[$0].name }
            let mode = states.count == startStates.count || names.isEmpty ? nil : names.joined(separator: " and ")
            switch problem.kind {
            case .unreachable: result.append(.unreachable(layer: problem.layer, mode: mode))
            case .noWayBack: result.append(.noWayBack(layer: problem.layer, mode: mode))
            }
        }
        return result
    }

    // MARK: Private

    private struct Problem: Hashable, Comparable {
        enum Kind: Int { case unreachable, noWayBack }
        let kind: Kind
        let layer: Int

        static func < (lhs: Problem, rhs: Problem) -> Bool {
            (lhs.layer, lhs.kind.rawValue) < (rhs.layer, rhs.kind.rawValue)
        }
    }

    private var keys: LayerKeymap {
        LayerKeymap(keymap: keymap, keyCount: keyCount, layerCount: layerCount, customLayerKeys: customLayerKeys)
    }

    /// A keymap with too many combinations of layers to follow gets no warnings rather than
    /// guessed ones.
    private func problems(startingWith layers: Set<Int>) -> Set<Problem> {
        let start = LayerState(startingWith: layers)
        guard let graph = keys.graph(from: start) else { return [] }
        let reachable = graph.activeLayers
        var result = Set<Problem>()
        for layer in 0..<min(layerCount, LayerSet.capacity) {
            if !reachable.contains(layer) {
                if hasContent(layer) { result.insert(Problem(kind: .unreachable, layer: layer)) }
            } else if !start.active.contains(layer) && isTrap(layer, in: graph) {
                result.insert(Problem(kind: .noWayBack, layer: layer))
            }
        }
        return result
    }

    /// Whether some moment leaves `layer` on, with no button held, and no sequence of presses
    /// from there turns it off. Layers that are only on while a button is held never qualify,
    /// because letting go turns them off. A one-shot layer waiting for a press does: if every
    /// key on it is a modifier, it never ends.
    private func isTrap(_ layer: Int, in graph: LayerGraph) -> Bool {
        let canLeave = graph.moments(leadingTo: { !$0.layers.active.contains(layer) })
        return graph.moments.indices.contains { index in
            let moment = graph.moments[index]
            return moment.held.isEmpty && moment.layers.active.contains(layer) && !canLeave.contains(index)
        }
    }

    private func hasContent(_ layer: Int) -> Bool {
        (0..<keyCount).contains { keycode(layer: layer, key: $0) != 0x0001 }
    }
}
