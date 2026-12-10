import CoreGraphics
import Foundation

/// Facts about the stock Ploopy A+ firmware, written the way its sources spell them
/// (ploopyco/qmk_firmware branch `ploopyco/a+`, commit ed6bc42), so tests compare the app
/// against the firmware rather than against itself.
enum APlusSourceFixtures {
    /// `enum my_keycodes` in `keyboards/ploopyco/aplus/keymaps/default/keymap.c`, which starts at
    /// `SAFE_RANGE`.
    static let keymapKeycodes = [
        "PKC_TGL_MIRROR", "PKC_TGL_VERT_SCRL", "PKC_TGL_HORIZ_SCRL", "PKC_TGL_DRAG_SCRL",
        "PKC_GESTURE", "PKC_DRAG_SCROLL", "PKC_ADJUST_LED_BRIGHTNESS", "PKC_BLINKY_DPI_CONFIG",
    ]

    /// `enum ploopy_keycodes` in `keyboards/ploopyco/ploopyco.h`, which starts at `QK_KB_0`.
    static let keyboardKeycodes = ["DPI_CONFIG", "DRAG_SCROLL"]

    /// The first community-module keycode: `QK_COMMUNITY_MODULE` (0x77C0) goes to the first keycode
    /// of the first module in `keymap.json`, `drashna/pointing_device_accel`'s `MA_TOGG`.
    static let moduleKeycodes = ["MA_TOGG": UInt16(0x77C0)]

    /// The layer enum in keymap.c.
    static let layerNames = ["LAYER_NAV_RIGHT_HANDED": 0, "LAYER_NAV_LEFT_HANDED": 1, "LAYER_CONTROL": 2]

    /// Every keymap- and keyboard-level name above, for `QMKExpression`.
    static var names: [String: UInt16] {
        var names = moduleKeycodes
        for (index, name) in keymapKeycodes.enumerated() { names[name] = 0x7E40 + UInt16(index) }
        for (index, name) in keyboardKeycodes.enumerated() { names[name] = 0x7E00 + UInt16(index) }
        for (name, layer) in layerNames { names[name] = UInt16(layer) }
        return names
    }

    static let qmk = QMKExpression(names: names)

    /// `keymaps[][MATRIX_ROWS][MATRIX_COLS]` in keymap.c, in `LAYOUT(...)` argument order.
    static let keymapLayouts: [[String]] = [
        ["MS_BTN4", "MS_BTN5", "PKC_DRAG_SCROLL", "MS_BTN2",
         "MS_BTN1", "MS_BTN3",
         "PKC_GESTURE", "TG(LAYER_CONTROL)"],
        ["MS_BTN2", "PKC_DRAG_SCROLL", "MS_BTN4", "MS_BTN5",
         "MS_BTN3", "MS_BTN1",
         "TG(LAYER_CONTROL)", "PKC_GESTURE"],
        ["PKC_BLINKY_DPI_CONFIG", "PKC_ADJUST_LED_BRIGHTNESS", "PKC_TGL_VERT_SCRL", "PKC_TGL_HORIZ_SCRL",
         "PKC_TGL_MIRROR", "PKC_TGL_DRAG_SCRL",
         "TG(LAYER_CONTROL)", "TG(LAYER_CONTROL)"],
    ] + Array(repeating: Array(repeating: "_______", count: 8), count: 5)

    /// One entry of `layouts.LAYOUT.layout` in `keyboards/ploopyco/aplus/info.json`.
    struct LayoutKey {
        let row: Int
        let column: Int
        let label: String
        /// x, y, w, h in key units; `w` and `h` default to 1 where info.json omits them.
        let frame: CGRect
    }

    /// info.json's `LAYOUT`, in the order of the `LAYOUT(...)` macro's arguments.
    static let layout: [LayoutKey] = [
        LayoutKey(row: 0, column: 1, label: "Top Left Left", frame: CGRect(x: 0, y: 0, width: 1, height: 2)),
        LayoutKey(row: 0, column: 2, label: "Top Left", frame: CGRect(x: 1.25, y: 0, width: 1, height: 1.25)),
        LayoutKey(row: 0, column: 3, label: "Top Right", frame: CGRect(x: 2.5, y: 0, width: 1, height: 1.25)),
        LayoutKey(row: 0, column: 4, label: "Top Right Right", frame: CGRect(x: 3.75, y: 0, width: 1, height: 2)),
        LayoutKey(row: 0, column: 0, label: "Bottom Left", frame: CGRect(x: 0, y: 2.25, width: 1.75, height: 2)),
        LayoutKey(row: 0, column: 5, label: "Bottom Right", frame: CGRect(x: 3, y: 2.25, width: 1.75, height: 2)),
        LayoutKey(row: 0, column: 6, label: "Knob Left", frame: CGRect(x: 0.5, y: 4.5, width: 1.75, height: 1.5)),
        LayoutKey(row: 0, column: 7, label: "Knob Right", frame: CGRect(x: 2.5, y: 4.5, width: 1.75, height: 1.5)),
    ]

    /// info.json: `"matrix"` sizes, `"usb"` IDs and `dynamic_keymap.layer_count` (= keymap config.h).
    static let rows = 1
    static let columns = 8
    static let layerCount = 8
    static let vendorID = 0x5043
    static let productID = 0x81DB

    /// The stock keymap in matrix (VIA / EEPROM) order: layer-major, then row, then column.
    static func stockKeymapInMatrixOrder() throws -> [UInt16] {
        var keymap = [UInt16](repeating: 0, count: keymapLayouts.count * rows * columns)
        for (layer, arguments) in keymapLayouts.enumerated() {
            for (key, argument) in zip(layout, arguments) {
                keymap[(layer * rows + key.row) * columns + key.column] = try qmk.evaluate(argument)
            }
        }
        return keymap
    }

    /// Ploopy's VIA definition for the A+, verbatim from `docs/appendices/via.md` in
    /// ploopyco/aplus-trackball (commit f487412).
    static let viaDefinition = """
    {
      "name": "Ploopy A+ Trackball",
      "vendorId": "0x5043",
      "productId": "0x81DB",
      "matrix": {
        "rows": 1,
        "cols": 8
      },
      "customKeycodes": [
        {
          "name": "DPI Config",
          "title": "DPI Config",
          "shortName": "DPI"
        },
        {
          "name": "Drag Scroll",
          "title": "Drag Scroll",
          "shortName": "DragScl"
        }
      ],
      "layouts": {
        "keymap": [
          [
            {
              "h": 2
            },
            "0,1",
            {
              "x": 0.25,
              "h": 1.25
            },
            "0,2",
            {
              "x": 0.25,
              "h": 1.25
            },
            "0,3",
            {
              "x": 0.25,
              "h": 2
            },
            "0,4"
          ],
          [
            {
              "y": 1.25,
              "w": 1.75,
              "h": 2
            },
            "0,0",
            {
              "x": 1.25,
              "w": 1.75,
              "h": 2
            },
            "0,5"
          ],
          [
            {
              "x": 0.5,
              "y": 1.25,
              "w": 1.5,
              "h": 1.5
            },
            "0,7",
            {
              "x": 0.75,
              "w": 1.5,
              "h": 1.5
            },
            "0,6"
          ]
        ]
      }
    }
    """
}
