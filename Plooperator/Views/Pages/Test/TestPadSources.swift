import Foundation

/// Answers “which trackball button sends this?” on the Test Buttons page for one mode: what each
/// button sends before anything is pressed and on the layers buttons switch to from there,
/// including the tap of a tap-hold key and what the macros it plays send. A shortcut put
/// together from a modifier on one button and a key on another isn't found, nor are firmware
/// functions Plooperator doesn't know, so the page reports what it found.
struct TestPadSources {
    /// A button as the page names it (“Upper left”, “Upper left on layer 3”) and a keycode it runs.
    private struct Assignment: Equatable {
        let name: String
        let keycode: UInt16
    }

    /// What a keycode or macro sends to the Mac, as the pad reports it.
    struct Output: Equatable {
        /// Keys and shortcuts, modifiers without their side. A modifier key pressed and let go
        /// on its own has no modifiers, as ButtonTester logs it.
        var keys: Set<TestPadEvent.Key> = []
        /// Mouse buttons, 1 (left) to 8.
        var mouseButtons: Set<Int> = []

        /// Pressing `usage` with `modifiers` held: a click for MS_BTN1…MS_BTN8, nothing for QMK's
        /// other mouse keys (pointer and wheel, which the page names no buttons for), and a key
        /// or shortcut otherwise.
        fileprivate mutating func add(_ usage: UInt8, with modifiers: ModifierMask) {
            switch usage {
            case TestPadSources.mouseButtonUsages:
                mouseButtons.insert(Int(usage - TestPadSources.mouseButtonUsages.lowerBound) + 1)
            case TestPadSources.mouseKeyUsages:
                break
            default:
                keys.insert(TestPadEvent.Key(modifiers: modifiers.withoutSide, usage: usage))
            }
        }

        /// The modifier key that holding a mod-tap or layer-mod key presses, if `mask` has just
        /// one: let go with nothing pressed in between, the pad logs it on its own.
        fileprivate mutating func addModifierKey(for mask: ModifierMask) {
            let usages = MacroCodec.modifierKeys(for: mask)
            guard usages.count == 1 else { return }
            keys.insert(TestPadEvent.Key(modifiers: [], usage: usages[0]))
        }
    }

    private let assignments: [Assignment]
    /// What each macro sends, by macro number. Empty while the firmware plays no macro or may play
    /// other macros than Plooperator's copy shows (`macrosAreUncertain`).
    private let macroOutputs: [Output]
    /// Whether the A+'s firmware is behind the keycodes, with its mouse gestures and wheels.
    let isAPlus: Bool

    private init(assignments: [Assignment], macros: [Macro], isAPlus: Bool) {
        self.assignments = assignments
        macroOutputs = macros.map { Self.output(of: $0) }
        self.isAPlus = isAPlus
    }

    /// QMK's MS_BTN1, the left mouse button. MS_BTN2 to MS_BTN8 follow it.
    static let firstMouseButtonKeycode: UInt16 = 0x00D1
    private static let mouseButtonUsages = UInt8(firstMouseButtonKeycode)...UInt8(firstMouseButtonKeycode + 7)
    /// QMK's mouse keys, MS_UP to MS_ACL2 (`MacroCodec.isMacroKey`).
    private static let mouseKeyUsages: ClosedRange<UInt8> = 0xCD...0xDF

    /// Names of the trackball buttons found to click mouse button `number` (1 = left, up to 8).
    func buttons(forMouseButton number: Int) -> [String] {
        names { $0.mouseButtons.contains(number) }
    }

    /// Where a key or shortcut can come from: the buttons found to send it and, on the A+, the
    /// mouse gestures and the wheels' arrow-key mode, which the firmware builds in.
    func sources(for key: TestPadEvent.Key) -> [String] {
        let modifiers = key.modifiers.withoutSide
        let wanted = TestPadEvent.Key(modifiers: modifiers, usage: key.usage)
        var result = names { $0.keys.contains(wanted) }
        guard isAPlus else { return result }
        if Self.gestureShortcuts.contains(where: { $0.modifiers == modifiers && $0.usage == key.usage }) {
            result += assignments.filter { $0.keycode == APlusKeycode.gesture }.map { "Gesture with \($0.name)" }
        }
        if modifiers.isEmpty {
            switch key.usage {
            case Self.upArrow, Self.downArrow: result.append("Vertical wheel in arrow-key mode")
            case Self.leftArrow, Self.rightArrow: result.append("Horizontal wheel in arrow-key mode")
            default: break
            }
        }
        return result
    }

    private static let rightArrow: UInt8 = 0x4F
    private static let leftArrow: UInt8 = 0x50
    private static let downArrow: UInt8 = 0x51
    private static let upArrow: UInt8 = 0x52

    /// What the A+ mouse gestures send to a Mac (keymap.c): ⌃→ and ⌃← to the right and left,
    /// ⌃V, ⌃C, ⌃X and ⌃Z diagonally and down, and ⇧⌘Z up and to the right. Straight up is
    /// Play/Pause, which never reaches the pad.
    private static let gestureShortcuts: [(modifiers: ModifierMask, usage: UInt8)] = [
        (.control, rightArrow), (.control, leftArrow),
        (.control, 0x19), (.control, 0x06), (.control, 0x1B), (.control, 0x1D),
        ([.shift, .command], 0x1D),
    ]

    /// The buttons whose keycode, or the macro it plays, sends something `test` accepts:
    /// “Upper left”, or “Macro 2 on Upper left” for a macro.
    private func names(sending test: (Output) -> Bool) -> [String] {
        assignments.compactMap { assignment in
            let action = KeyAction(rawValue: assignment.keycode)
            guard case .macro(let number) = action else {
                return test(Self.output(of: action)) ? assignment.name : nil
            }
            guard macroOutputs.indices.contains(number), test(macroOutputs[number]) else { return nil }
            return "Macro \(number) on \(assignment.name)"
        }
    }

    /// What a button with `action` sends: its key, shortcut or click, the tap of a tap-hold key,
    /// and the modifier key that holding a mod-tap or layer-mod key presses. Layer, macro and
    /// device keycodes send nothing themselves.
    static func output(of action: KeyAction) -> Output {
        var output = Output()
        switch action {
        case .basic(let usage), .layerTap(_, let usage):
            output.add(usage, with: [])
        case .modified(let modifiers, let usage):
            output.add(usage, with: modifiers)
        case .modTap(let modifiers, let usage):
            output.add(usage, with: [])
            output.addModifierKey(for: modifiers)
        case .layerMod(_, let modifiers):
            output.addModifierKey(for: modifiers)
        default:
            break
        }
        return output
    }

    /// Left Shift, which the firmware presses for a shifted character of a text step and lets go
    /// of afterwards (`send_char_with_delay` in `send_string.c`).
    private static let leftShift: UInt8 = 0xE1

    /// What a macro sends, step by step, as the pad logs it (`ButtonTester`'s `keyPressed` and
    /// `modifiersChanged`): keys, shortcuts and clicks with the modifier keys held at the time,
    /// and a modifier key pressed while no other is held and let go with nothing pressed in
    /// between. Held modifier keys are kept left and right apart and let go of as the firmware
    /// does: a shifted character lets go of Left Shift, and a tap lets go of its key and its
    /// modifier keys, even ones an earlier step holds down (`send_string.c`; `tap_code` and
    /// `unregister_code` in `action.c`). Text is typed with the firmware's U.S. table, which has no
    /// key for most control characters: they send nothing. For a byte from 0x80 up the firmware
    /// reads past the end of its tables, so what that byte sends isn't known and isn't counted.
    /// It may let go of a modifier key a step holds, so if one is held, nothing after the byte
    /// counts.
    static func output(of macro: Macro) -> Output {
        var output = Output()
        var heldKeys: Set<UInt8> = []   // modifier keys (HID usages) the macro holds down
        var alone: UInt8?               // ButtonTester's loneModifier
        func held() -> ModifierMask {
            heldKeys.reduce(into: ModifierMask()) { $0.formUnion(modifierFlag(of: $1) ?? []) }
        }
        for step in macro.steps {
            switch step {
            case .text(let text):
                for character in text {
                    guard let stroke = KeyboardLayoutText.firmwareStroke(for: character) else { continue }
                    output.add(stroke.usage, with: held().union(stroke.modifiers))
                    if stroke.modifiers.contains(.shift) { heldKeys.remove(leftShift) }
                    alone = nil
                }
            case .tap(let modifiers, let usage):
                if modifierFlag(of: usage) == nil {
                    output.add(usage, with: held().union(modifiers))
                } else if heldKeys.isEmpty && modifiers.isEmpty {
                    output.keys.insert(TestPadEvent.Key(modifiers: [], usage: usage))
                }
                heldKeys.remove(usage)
                heldKeys.subtract(MacroCodec.modifierKeys(for: modifiers))
                alone = nil
            case .press(let usage):
                guard modifierFlag(of: usage) != nil else {
                    output.add(usage, with: held())
                    alone = nil
                    continue
                }
                alone = heldKeys.isEmpty ? usage : nil
                heldKeys.insert(usage)
            case .release(let usage):
                guard modifierFlag(of: usage) != nil else { continue }
                if alone == usage { output.keys.insert(TestPadEvent.Key(modifiers: [], usage: usage)) }
                alone = nil
                heldKeys.remove(usage)
            case .delay:
                break
            case .rawCharacter(let code):
                if code >= firstByteBeyondTheTables, !heldKeys.isEmpty { return output }
            }
        }
        return output
    }

    /// The first byte past the end of the firmware's character tables (`ascii_to_keycode_lut` and
    /// the others in `send_string.c`), which cover 7-bit ASCII.
    private static let firstByteBeyondTheTables: UInt8 = 0x80

    /// The modifier a modifier key stands for, without its side; nil for other keys.
    private static func modifierFlag(of usage: UInt8) -> ModifierMask? {
        guard MacroCodec.isModifierKey(usage) else { return nil }
        return MacroCodec.modifierMask(for: [usage])?.withoutSide
    }
}

extension TestPadSources {
    /// The sources for `session`'s trackball in `mode`: what each button sends before anything is
    /// pressed, under its name, then what it sends on layers buttons switch to (“Upper left on
    /// layer 3”), each group in the profile's button order. Macros count only while they are known
    /// to match the trackball's (`macrosAreUncertain`): while a save is interrupted the firmware
    /// plays none, and after a failed save that couldn't be read back, the trackball may hold
    /// other macros or an interrupted save.
    @MainActor
    init(session: DeviceSession, mode: StartState) {
        let profile = session.profile
        let describer = KeyDescriber(profile: profile)
        var buttonIndex: [Int: Int] = [:]   // row * columns + column -> index in profile.buttons
        for (index, button) in profile.buttons.enumerated() {
            let key = button.position.row * profile.columns + button.position.column
            if buttonIndex[key] == nil { buttonIndex[key] = index }
        }
        let ranked = session.reachableKeycodes(in: mode).compactMap { found -> (rank: (Int, Int), assignment: Assignment)? in
            guard let index = buttonIndex[found.key] else { return nil }
            let button = profile.buttons[index]
            let name = found.layer.map { "\(button.name) on \(describer.layerReference($0))" } ?? button.name
            return ((found.layer ?? -1, index), Assignment(name: name, keycode: found.keycode))
        }
        self.init(assignments: ranked.sorted { $0.rank < $1.rank }.map { $0.assignment },
                  macros: session.macrosAreUncertain ? [] : session.macros,
                  isAPlus: profile.id == DeviceProfile.aplus.id)
    }
}
