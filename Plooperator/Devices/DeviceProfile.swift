import CoreGraphics
import Foundation

/// One physical control on a device, addressed by its switch-matrix position.
struct ButtonSpec: Identifiable, Hashable, Sendable {
    var id: MatrixPosition { position }
    let position: MatrixPosition
    /// Human name, e.g. "Upper left".
    let name: String
    /// Short name used where space is tight, e.g. Ploopy's "B2".
    let shortName: String?
    /// Location in layout units (VIA/KLE units: 1 = one standard key).
    let frame: CGRect
    let kind: Kind

    enum Kind: Hashable, Sendable {
        case button
        /// The push action of a scroll wheel.
        case wheelPress
    }
}

struct MatrixPosition: Hashable, Comparable, Sendable, CustomStringConvertible {
    let row: Int
    let column: Int

    static func < (lhs: MatrixPosition, rhs: MatrixPosition) -> Bool {
        (lhs.row, lhs.column) < (rhs.row, rhs.column)
    }

    var description: String { "\(row),\(column)" }
}

/// A device-specific meaning for a custom keycode (QK_KB or QK_USER range).
struct CustomKeycode: Hashable, Sendable, Identifiable {
    var id: UInt16 { value }
    let value: UInt16
    let name: String
    let shortName: String
    let detail: String
    /// Recommended in the picker. Non-preferred entries still decode and display.
    var preferred: Bool = true
    /// The firmware's own name for it, e.g. `PKC_GESTURE`.
    var firmwareName: String? = nil
}

struct LayerInfo: Hashable, Sendable {
    let name: String
    let detail: String
    /// More about the layer, shown in an ⓘ after `detail`.
    var tip: String? = nil
}

/// Layers that are on when a device starts up, before any button is pressed.
struct StartState: Hashable, Sendable {
    let layers: Set<Int>
    /// Names the state in warnings ("left-handed mode"); nil when a device has only one.
    let name: String?
}

/// Everything the app knows about a device model beyond what VIA reports.
struct DeviceProfile: Sendable, Identifiable {
    let id: String
    let name: String
    let vendorID: Int
    let productIDs: Set<Int>
    let rows: Int
    let columns: Int
    let buttons: [ButtonSpec]
    let customKeycodes: [CustomKeycode]
    /// Per-layer names and explanations; missing layers get generic text.
    let layers: [Int: LayerInfo]
    /// Factory keymap in matrix order (layer-major, then row, then column), if known.
    let factoryKeymap: [UInt16]?
    let illustration: Illustration
    let notes: [String]
    /// The layers that can be on without any button press, used to check that every layer stays
    /// reachable. Most devices start with just the base layer.
    var startStates: [StartState] = [StartState(layers: [0], name: nil)]
    /// Custom keycodes that switch a layer on or off, for the same check.
    var layerKeys: [UInt16: Int] = [:]
    /// The layer that mirrors the base layer for the other hand, if the device has one.
    var layerMirror: LayerMirror? = nil

    enum Illustration: Sendable {
        /// Generic rounded keys laid out from `ButtonSpec.frame`.
        case grid
        /// The A+ body with ball and wheels.
        case aplus
    }

    var keyCount: Int { rows * columns }

    func matches(vendorID: Int, productID: Int) -> Bool {
        vendorID == self.vendorID && productIDs.contains(productID)
    }

    func layerInfo(_ layer: Int) -> LayerInfo {
        layers[layer] ?? LayerInfo(name: "Layer \(layer)", detail: "")
    }

    func customKeycode(_ value: UInt16) -> CustomKeycode? {
        customKeycodes.first { $0.value == value }
    }

    func factoryKeycode(layer: Int, position: MatrixPosition) -> UInt16? {
        guard let factoryKeymap else { return nil }
        let index = (layer * rows + position.row) * columns + position.column
        return factoryKeymap.indices.contains(index) ? factoryKeymap[index] : nil
    }

    /// Bounding box of all buttons, in layout units.
    var layoutBounds: CGRect {
        buttons.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }
}

// MARK: - VIA definitions (KLE layouts)

/// Builds a profile from a VIA v3 definition (`name`, `vendorId`, `productId`, `matrix`,
/// `customKeycodes`, `layouts.keymap` in keyboard-layout-editor format).
enum VIADefinitionParser {
    enum ParseError: LocalizedError {
        case invalidJSON
        case missingField(String)
        case badLayout(String)

        var errorDescription: String? {
            switch self {
            case .invalidJSON: "The file is not a valid VIA definition (JSON)."
            case .missingField(let field): "The VIA definition is missing “\(field)”."
            case .badLayout(let detail): "The VIA layout could not be read: \(detail)."
            }
        }
    }

    /// VIA numbers `customKeycodes` from QK_KB (0x7E00) up to 0x7EFF (`_QK_KB_MAX` in VIA's
    /// keycode tables for protocols 12 and 13), so entries past the 64th name keycodes in QMK's
    /// QK_USER range, where keymaps put their own (the A+'s start at SAFE_RANGE, 0x7E40).
    private static let lastCustomKeycode: UInt16 = 0x7EFF
    private static let maximumMatrixSide = Int(UInt8.max)
    private static let maximumLayerBytes = Int(UInt16.max)

    static func profile(fromJSON data: Data) throws -> DeviceProfile {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.invalidJSON
        }
        guard let name = root["name"] as? String else { throw ParseError.missingField("name") }
        guard let vendorID = parseHex(root["vendorId"]) else { throw ParseError.missingField("vendorId") }
        guard let productID = parseHex(root["productId"]) else { throw ParseError.missingField("productId") }
        guard let matrix = root["matrix"] as? [String: Any],
              let rows = matrix["rows"] as? Int, let columns = matrix["cols"] as? Int,
              rows > 0, columns > 0 else { throw ParseError.missingField("matrix") }
        // VIA addresses rows and columns with one byte each, and the keymap with 16-bit offsets,
        // so at least one layer (two bytes per key) has to fit in 64 KB.
        guard rows <= maximumMatrixSide, columns <= maximumMatrixSide,
              rows * columns * 2 <= maximumLayerBytes else {
            throw ParseError.badLayout("a \(rows) × \(columns) matrix is larger than VIA can address")
        }
        guard let layouts = root["layouts"] as? [String: Any],
              let keymap = layouts["keymap"] as? [Any] else { throw ParseError.missingField("layouts.keymap") }

        let buttons = try parseKLE(keymap, rows: rows, columns: columns)
        var custom: [CustomKeycode] = []
        if let list = root["customKeycodes"] as? [[String: Any]] {
            for (index, entry) in list.enumerated() where index <= Int(lastCustomKeycode - KeyAction.keyboardBase) {
                let title = (entry["title"] as? String) ?? (entry["name"] as? String) ?? "Custom \(index)"
                custom.append(CustomKeycode(value: KeyAction.keyboardBase + UInt16(index),
                                            name: (entry["name"] as? String) ?? title,
                                            shortName: (entry["shortName"] as? String) ?? title,
                                            detail: title == (entry["name"] as? String) ? "" : title))
            }
        }
        return DeviceProfile(id: String(format: "via-%04x-%04x", vendorID, productID), name: name,
                             vendorID: vendorID, productIDs: [productID], rows: rows, columns: columns,
                             buttons: buttons, customKeycodes: custom, layers: [:], factoryKeymap: nil,
                             illustration: .grid, notes: [])
    }

    /// Parses the subset of KLE that VIA uses: rows of key labels ("row,col") interleaved with
    /// property objects (x, y, w, h). Rotation and secondary rectangles are ignored.
    static func parseKLE(_ rows: [Any], rows matrixRows: Int, columns matrixColumns: Int) throws -> [ButtonSpec] {
        var buttons: [ButtonSpec] = []
        var seen = Set<MatrixPosition>()
        var cursorY = 0.0
        for case let row as [Any] in rows {
            var cursorX = 0.0
            var width = 1.0
            var height = 1.0
            for item in row {
                if let properties = item as? [String: Any] {
                    if let x = number(properties["x"]) { cursorX += x }
                    if let y = number(properties["y"]) { cursorY += y }
                    if let w = number(properties["w"]) { width = w }
                    if let h = number(properties["h"]) { height = h }
                } else if let label = item as? String {
                    let first = label.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
                    let parts = first.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    if parts.count == 2, (0..<matrixRows).contains(parts[0]), (0..<matrixColumns).contains(parts[1]) {
                        let position = MatrixPosition(row: parts[0], column: parts[1])
                        if seen.insert(position).inserted {
                            buttons.append(ButtonSpec(position: position, name: "Key \(position)", shortName: nil,
                                                      frame: CGRect(x: cursorX, y: cursorY, width: width, height: height),
                                                      kind: .button))
                        }
                    }
                    cursorX += width
                    width = 1
                    height = 1
                }
            }
            cursorY += 1
        }
        guard !buttons.isEmpty else { throw ParseError.badLayout("no keys with a matrix position") }
        return buttons
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func parseHex(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        guard var string = value as? String else { return nil }
        string = string.trimmingCharacters(in: .whitespaces).lowercased()
        if string.hasPrefix("0x") { string.removeFirst(2) }
        return Int(string, radix: 16)
    }
}
