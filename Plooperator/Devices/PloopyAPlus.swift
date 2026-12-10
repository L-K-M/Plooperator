import CoreGraphics
import Foundation

/// Ploopy A+ Trackball (firmware: ploopyco/qmk_firmware branch `ploopyco/a+`,
/// keyboard `ploopyco/aplus/rev2_001`, keymap `default`, VIA protocol 13).
extension DeviceProfile {
    static let ploopyVendorID = 0x5043

    static let aplus = DeviceProfile(
        id: "ploopy-aplus",
        name: "Ploopy A+ Trackball",
        vendorID: ploopyVendorID,
        productIDs: [0x81DB],
        rows: 1,
        columns: 8,
        buttons: [
            // Frames are QMK's layout (keyboards/ploopyco/aplus/info.json). Ploopy's published VIA
            // JSON swaps the two wheel presses; the firmware treats 0,6 as the left wheel.
            // Short names follow Ploopy's B<n> = matrix column n-1; only B4 (Drag Scroll) appears
            // in Ploopy's documentation, the rest are inferred.
            ButtonSpec(position: .init(row: 0, column: 1), name: "Upper left", shortName: "B2",
                       frame: CGRect(x: 0, y: 0, width: 1, height: 2), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 2), name: "Top left", shortName: "B3",
                       frame: CGRect(x: 1.25, y: 0, width: 1, height: 1.25), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 3), name: "Top right", shortName: "B4",
                       frame: CGRect(x: 2.5, y: 0, width: 1, height: 1.25), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 4), name: "Upper right", shortName: "B5",
                       frame: CGRect(x: 3.75, y: 0, width: 1, height: 2), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 0), name: "Lower left", shortName: "B1",
                       frame: CGRect(x: 0, y: 2.25, width: 1.75, height: 2), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 5), name: "Lower right", shortName: "B6",
                       frame: CGRect(x: 3, y: 2.25, width: 1.75, height: 2), kind: .button),
            ButtonSpec(position: .init(row: 0, column: 6), name: "Left wheel (press)", shortName: "B7",
                       frame: CGRect(x: 0.5, y: 4.5, width: 1.75, height: 1.5), kind: .wheelPress),
            ButtonSpec(position: .init(row: 0, column: 7), name: "Right wheel (press)", shortName: "B8",
                       frame: CGRect(x: 2.5, y: 4.5, width: 1.75, height: 1.5), kind: .wheelPress),
        ],
        customKeycodes: APlusKeycode.all,
        layers: [
            0: LayerInfo(name: "Base",
                         detail: "The everyday layer for right-handed use.",
                         tip: "In left-handed mode the trackball turns on the left-handed base layer on top of this one, so edit that layer instead. Plooperator can't read which mode your trackball is in. \(APlusLights.modeColours)"),
            1: LayerInfo(name: "Left-handed base",
                         detail: "A mirror image of the base layer. In left-handed mode the trackball turns it on at startup, on top of the base layer, so edit this layer if you use the A+ left-handed.",
                         tip: "Plooperator can't read which mode your trackball is in. \(APlusLights.modeColours) To switch modes, use Toggle Left-Handed Mode, the lower-left button on the Control layer by default."),
            // `layer_state_set_user` turns the lights red; `layer_state_is(LAYER_CONTROL)` turns
            // the wheels to volume. Both read `layer_state`, which DF and PDF don't change.
            2: LayerInfo(name: "Control",
                         detail: "Settings: DPI, left-handed mode, scroll types, drag-scroll mode and LED brightness. By default a wheel press switches this layer on and off. Turning it on makes the lights red, unless a higher layer is already turned on. While it is turned on, both wheels change the volume. Making it the base layer does neither. \(APlusLights.otherColours)",
                         tip: "Plooperator can't read these settings; the trackball keeps them to itself. The lights confirm each change, and Settings & Info explains what they mean."),
        ],
        factoryKeymap: [
            // Layer 0, matrix columns 0…7
            0x00D1, 0x00D4, 0x00D5, 0x7E45, 0x00D2, 0x00D3, 0x7E44, 0x5262,
            // Layer 1 (left-handed)
            0x00D3, 0x00D2, 0x7E45, 0x00D4, 0x00D5, 0x00D1, 0x5262, 0x7E44,
            // Layer 2 (control)
            0x7E40, 0x7E47, 0x7E46, 0x7E41, 0x7E42, 0x7E43, 0x5262, 0x5262,
        ] + Array(repeating: 0x0001, count: 5 * 8),
        illustration: .aplus,
        notes: [
            "DPI, left-handed mode, scroll types, drag-scroll mode and LED brightness are saved on the trackball, but apps can't read or change them. Use the Control-layer buttons; the lights blink to confirm each change.",
            "Mouse gestures send Control instead of Command for paste, copy, cut and undo, so most Mac apps ignore them (and in Terminal, Control-C and Control-Z stop the running program). This is built into the firmware. One workaround: in System Settings › Keyboard › Keyboard Shortcuts › Modifier Keys, choose the Ploopy A+ Trackball and set Control to Command. The left and right gestures then send Command-arrow instead of switching desktops.",
            "Pointer acceleration is on every time the trackball starts: slow movements are about five times finer than the DPI setting suggests. macOS adds its own acceleration on top.",
            "On a Mac, each wheel scrolls in coarse steps, 12 per full turn.",
            "Holding the lower-left button while plugging in the trackball starts its firmware updater and also erases everything stored on it: buttons, macros and settings. Back up first.",
            "Installing firmware with a different build date resets the buttons and macros to the factory state, but keeps DPI and the other settings.",
        ],
        startStates: [
            StartState(layers: [0], name: "right-handed mode"),
            // In left-handed mode the firmware turns layer 1 on at startup.
            StartState(layers: [0, 1], name: "left-handed mode"),
        ],
        layerKeys: [APlusKeycode.toggleLeftHanded: 1],
        // The rows are info.json's, each from left to right, with the wheel presses where QMK
        // puts them. Ploopy's left-handed layout keeps Back to the left of Forward.
        layerMirror: LayerMirror(
            source: 0, target: 1,
            rows: [
                [MatrixPosition(row: 0, column: 1), MatrixPosition(row: 0, column: 2),
                 MatrixPosition(row: 0, column: 3), MatrixPosition(row: 0, column: 4)],
                [MatrixPosition(row: 0, column: 0), MatrixPosition(row: 0, column: 5)],
                [MatrixPosition(row: 0, column: 6), MatrixPosition(row: 0, column: 7)],
            ],
            keptInOrder: [0x00D4, 0x00D5]) // MS_BTN4 (Back), MS_BTN5 (Forward)
    )
}

/// What the A+ lights show, in one place for the texts that explain them. keymap.c's
/// `layer_state_set_user` runs when the layers that are turned on (QMK's `layer_state`) change,
/// and picks the colour from the highest of them: blue for layer 0 or none, green for the
/// left-handed base layer, red for the Control layer; from layer 3 up the colour stays as it
/// was. So green and blue follow the left-handed base layer, not the saved mode: a layer action
/// can turn that layer on or off without changing the mode. DF and PDF change
/// `default_layer_state` and leave the colour alone.
enum APlusLights {
    /// The colour layers that cover the layer colour for a while: Mouse Gestures while held
    /// (`process_record_user`), and the blinks after a gesture, a setting or a DPI change.
    static let otherColours = "Holding a button set to Mouse Gestures, and the blinks that confirm a gesture or a setting, show other colours."

    /// What the colour says about the left-handed base layer, for texts that already say that
    /// Plooperator can't read the mode.
    fileprivate static let modeColours = "The lights show whether the left-handed base layer is turned on: green if it is, blue if it isn't, while no layer above it is turned on. \(otherColours)"

    /// How to tell the mode from the lights, where Plooperator asks which mode the trackball is
    /// in. `keyboard_post_init_user` turns the left-handed base layer on in left-handed mode.
    static let modeHelp = "Plooperator can't read which mode your trackball is in. In left-handed mode the trackball turns on the left-handed base layer when it starts. \(modeColours)"
}

/// The A+ keymap's own functions (QK_USER range, starting at SAFE_RANGE = 0x7E40), the Ploopy
/// keyboard-level keycodes (QK_KB range) and the community-module keycodes, as implemented in
/// the A+ firmware.
enum APlusKeycode {
    static let toggleLeftHanded: UInt16 = 0x7E40       // PKC_TGL_MIRROR
    static let toggleVerticalScroll: UInt16 = 0x7E41   // PKC_TGL_VERT_SCRL
    static let toggleHorizontalScroll: UInt16 = 0x7E42 // PKC_TGL_HORIZ_SCRL
    static let toggleDragScrollMode: UInt16 = 0x7E43   // PKC_TGL_DRAG_SCRL
    static let gesture: UInt16 = 0x7E44                // PKC_GESTURE
    static let dragScroll: UInt16 = 0x7E45             // PKC_DRAG_SCROLL
    static let ledBrightness: UInt16 = 0x7E46          // PKC_ADJUST_LED_BRIGHTNESS
    static let cycleDPI: UInt16 = 0x7E47               // PKC_BLINKY_DPI_CONFIG
    static let plainCycleDPI: UInt16 = 0x7E00          // DPI_CONFIG (ploopyco.h, QK_KB_0)
    static let plainDragScroll: UInt16 = 0x7E01        // DRAG_SCROLL (ploopyco.h, QK_KB_1)
    /// First community-module keycode. Module keycodes are numbered by build, in the order of
    /// the keymap's modules; the stock A+ build lists pointing_device_accel first.
    static let toggleAcceleration: UInt16 = 0x77C0     // MA_TOGG

    static let all: [CustomKeycode] = [
        CustomKeycode(value: dragScroll, name: "Drag Scroll", shortName: "Drag Scroll",
                      detail: "While it is on, moving the ball scrolls instead of moving the pointer. Hold it, or press it once to start and again to stop, depending on the drag-scroll mode.",
                      firmwareName: "PKC_DRAG_SCROLL"),
        CustomKeycode(value: gesture, name: "Mouse Gestures", shortName: "Gesture",
                      detail: "Hold, move the ball in a direction, then let go. Up: Play/Pause. Up-right: Redo (⇧⌘Z). Right and left: next and previous desktop. Down-right, down, down-left and up-left send ⌃V, ⌃C, ⌃X and ⌃Z, which most Mac apps ignore.",
                      firmwareName: "PKC_GESTURE"),
        CustomKeycode(value: cycleDPI, name: "Cycle DPI", shortName: "DPI",
                      detail: "Steps through 600, 900, 1200, 1600 and 2400 DPI, then starts over. The lights blink once for 600, twice for 900, and so on up to five times for 2400. 900 is the default. Saved on the trackball.",
                      firmwareName: "PKC_BLINKY_DPI_CONFIG"),
        CustomKeycode(value: toggleLeftHanded, name: "Toggle Left-Handed Mode", shortName: "Mirror",
                      detail: "Mirrors the buttons for left-handed use by switching the left-handed base layer on or off. Blinks once when left-handed mode turns on, twice when it turns off. Saved on the trackball.",
                      firmwareName: "PKC_TGL_MIRROR"),
        CustomKeycode(value: toggleVerticalScroll, name: "Toggle Vertical Scroll Type", shortName: "V-Scroll",
                      detail: "Switches the vertical-scroll wheel between scrolling and pressing ↑ and ↓ (handy for lists and sliders). Blinks once for arrow keys, twice for scrolling. Saved on the trackball.",
                      firmwareName: "PKC_TGL_VERT_SCRL"),
        CustomKeycode(value: toggleHorizontalScroll, name: "Toggle Horizontal Scroll Type", shortName: "H-Scroll",
                      detail: "Switches the horizontal-scroll wheel between scrolling and pressing ← and → (handy for text and video). Blinks once for arrow keys, twice for scrolling. Saved on the trackball.",
                      firmwareName: "PKC_TGL_HORIZ_SCRL"),
        CustomKeycode(value: toggleDragScrollMode, name: "Toggle Drag-Scroll Mode", shortName: "Drag Mode",
                      detail: "Switches Drag Scroll between hold-to-scroll (like Shift) and press-to-toggle (like Caps Lock). Blinks once for press-to-toggle, twice for hold. Saved on the trackball.",
                      firmwareName: "PKC_TGL_DRAG_SCRL"),
        CustomKeycode(value: ledBrightness, name: "Cycle LED Brightness", shortName: "LED",
                      detail: "Steps the lights through four brightness levels, then back to the dimmest. They can't be switched off completely. Saved on the trackball.",
                      firmwareName: "PKC_ADJUST_LED_BRIGHTNESS"),
        CustomKeycode(value: plainCycleDPI, name: "Cycle DPI (no blinking)", shortName: "DPI·",
                      detail: "Ploopy's generic DPI key: the same steps as Cycle DPI, without the lights blinking.",
                      preferred: false, firmwareName: "DPI_CONFIG"),
        CustomKeycode(value: plainDragScroll, name: "Drag Scroll (always hold)", shortName: "Drag·",
                      detail: "Ploopy's generic drag-scroll key: always hold-to-scroll, whatever the drag-scroll mode.",
                      preferred: false, firmwareName: "DRAG_SCROLL"),
        CustomKeycode(value: toggleAcceleration, name: "Toggle Pointer Acceleration", shortName: "Accel",
                      detail: "Switches the firmware's pointer acceleration off or on until the trackball restarts; it is on at every start. Works with firmware that includes Ploopy's acceleration module, as the stock A+ firmware does.",
                      preferred: false, firmwareName: "MA_TOGG"),
    ]
}
