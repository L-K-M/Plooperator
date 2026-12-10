import Foundation

/// A layer that holds the mirror image of the base layer, for using the device with the other
/// hand: the A+ left-handed layer.
///
/// Each button takes the action of its mirror image, the button in the same place on the other
/// side of the device. The exception is `keptInOrder`: those actions keep their left-to-right
/// order within a row. Ploopy's left-handed A+ layout (the firmware's keymap and the printed
/// keymap card) mirrors every button except Back and Forward, which stay Back on the left and
/// Forward on the right, the way they point.
///
/// Two more rules make the mirror image behave like the base layer:
/// - A transparent key does nothing on the base layer, since no layer is below it. On the
///   mirrored layer it would fall through to the base layer's action in the same place, which
///   isn't mirrored, so it becomes Nothing (`KC_NO`).
/// - Layer keys keep their layer. They switch the same layers whichever hand uses the device,
///   as the factory A+ keymap's Control-layer toggle does from both wheels. That includes keys
///   for the two base layers themselves: left-handed mode is the left-handed layer on top of the
///   base layer, so no keycode stands for "the other hand's base layer".
struct LayerMirror: Sendable {
    /// The base layer, which is mirrored.
    let source: Int
    /// The layer that holds the mirror image.
    let target: Int
    /// The buttons row by row, each row from left to right. Mirroring reverses every row: its
    /// first and last buttons trade actions, and so on inwards. A button in no row sits on the
    /// centre line and keeps its own action.
    let rows: [[MatrixPosition]]
    /// Keycodes that keep their left-to-right order within a row instead of being mirrored.
    let keptInOrder: Set<UInt16>

    private static let nothing: UInt16 = 0x0000
    private static let transparent: UInt16 = 0x0001

    /// The mirror image of the base layer's keycodes, both in matrix order with `columns` keys
    /// per matrix row.
    func mirrored(_ layer: [UInt16], columns: Int) -> [UInt16] {
        mirrored(layer, columns: columns, keepingOrder: true)
    }

    /// Whether keeping `keptInOrder` in order puts any of them somewhere other than their mirror
    /// images, so the result differs from a plain mirror image.
    func reorders(_ layer: [UInt16], columns: Int) -> Bool {
        mirrored(layer, columns: columns, keepingOrder: true) != mirrored(layer, columns: columns, keepingOrder: false)
    }

    private func mirrored(_ layer: [UInt16], columns: Int, keepingOrder: Bool) -> [UInt16] {
        let keyRows = rows.map { row in row.map { $0.row * columns + $0.column } }
        precondition(keyRows.joined().allSatisfy(layer.indices.contains), "a mirrored button is outside the layer")
        var result = layer
        for keys in keyRows {
            for (key, image) in zip(keys, keys.reversed()) {
                result[key] = layer[image]
            }
            guard keepingOrder else { continue }
            // Mirroring reverses the order of the kept keycodes in the row. Put them back in the
            // places they now take, in the order they had: [Back, Forward] stays [Back, Forward].
            let kept = keys.filter { keptInOrder.contains(layer[$0]) }
            let places = keys.filter { keptInOrder.contains(result[$0]) }
            for (place, key) in zip(places, kept) {
                result[place] = layer[key]
            }
        }
        return result.map { $0 == Self.transparent ? Self.nothing : $0 }
    }
}

/// One layer's keycodes before and after a change, in matrix order.
struct LayerChange: Equatable, Sendable {
    let layer: Int
    let before: [UInt16]
    let after: [UInt16]

    /// The keys, as indices within the layer, whose keycode changes.
    var changedKeys: [Int] {
        before.indices.filter { after.indices.contains($0) && before[$0] != after[$0] }
    }

    var isEmpty: Bool { before == after }
}
