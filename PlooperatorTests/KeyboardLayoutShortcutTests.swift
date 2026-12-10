import Carbon.HIToolbox
import XCTest
@testable import Plooperator

/// Labels, shortcut names and shortcut presets with keyboard layouts other than U.S. English.
/// Most tests use small layouts built by hand; the last ones read layouts from macOS.
final class KeyboardLayoutShortcutTests: XCTestCase {
    // MARK: Layouts built by hand

    private static func layout(_ name: String, letters: String = "abcdefghijklmnopqrstuvwxyz",
                               extra: [UInt8: String] = [:], shifted: [UInt8: String] = [:],
                               deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]] = [:]) -> KeyboardLayoutMap {
        var characters: [LayoutKeyStroke: String] = [:]
        for (offset, letter) in letters.enumerated() {
            characters[LayoutKeyStroke(0x04 + UInt8(offset))] = String(letter)
            characters[LayoutKeyStroke(0x04 + UInt8(offset), [.shift])] = letter.uppercased()
        }
        for (offset, digit) in "1234567890".enumerated() {
            characters[LayoutKeyStroke(0x1E + UInt8(offset))] = String(digit)
        }
        characters[LayoutKeyStroke(0x2C)] = " "
        for (usage, text) in extra { characters[LayoutKeyStroke(usage)] = text }
        for (usage, text) in shifted { characters[LayoutKeyStroke(usage, [.shift])] = text }
        return KeyboardLayoutMap(identifier: "test.\(name)", name: name, characters: characters, deadKeys: deadKeys)
    }

    /// Part of Swiss German: Y and Z swapped, ' on the U.S. - key, ü on the U.S. [ key, - on the
    /// U.S. / key, ^ as a dead key on the U.S. = key, = on Shift-0, and no [ without a modifier.
    private static let swiss = layout("Swiss German", letters: "abcdefghijklmnopqrstuvwxzy",
                                      extra: [0x2D: "'", 0x2F: "ü", 0x30: "¨", 0x33: "ö", 0x34: "ä", 0x36: ",",
                                              0x37: ".", 0x38: "-"],
                                      shifted: [0x27: "="],
                                      deadKeys: [LayoutKeyStroke(0x2E): [LayoutKeyStroke(0x2C): "^"]])

    /// Cyrillic letters on the letter keys, as on Russian - PC, which also types . with the U.S.
    /// / key.
    private static let cyrillic = layout("Cyrillic", letters: "фисвуапршолдьтщзйкыегмцчня",
                                         extra: [0x36: "б", 0x37: "ю", 0x38: "."])

    /// U.S. letters, but - on the U.S. = key and ß on the U.S. - key, with = only on Shift, and &
    /// on the 1 key: ⌘ and the U.S. = key is Zoom Out there.
    private static let moved = layout("Moved", extra: [0x2E: "-", 0x2D: "ß", 0x1E: "&"], shifted: [0x2E: "="])

    private static func preset(_ name: String) throws -> MacShortcut {
        try XCTUnwrap(MacShortcuts.presets.first { $0.name == name }, name)
    }

    // MARK: Presets

    func testPresetsPressTheKeyThatTypesTheirCharacter() throws {
        let undo = try Self.preset("Undo")
        XCTAssertEqual(undo.key(on: Self.swiss), 0x1C, "z is on the U.S. Y key")
        XCTAssertEqual(undo.keycode(on: Self.swiss), 0x081C, "LGUI(KC_Y)")
        XCTAssertEqual(try Self.preset("Redo").keycode(on: Self.swiss), 0x0A1C, "LSFT(LGUI(KC_Y))")
        XCTAssertEqual(try Self.preset("Zoom Out").key(on: Self.swiss), 0x38, "- is on the U.S. / key")
        XCTAssertEqual(try Self.preset("Copy").keycode(on: Self.swiss), 0x0806, "c stays")
        XCTAssertEqual(undo.keycode(on: nil), undo.keycode)
    }

    func testPresetsKeepKeysWhoseCharacterNeedsAModifier() throws {
        // = needs Shift and [ a modifier, so these keys stay where U.S. keyboards have them.
        XCTAssertEqual(try Self.preset("Zoom In").key(on: Self.swiss), 0x2E)
        XCTAssertEqual(try Self.preset("Back").key(on: Self.swiss), 0x2F)
        XCTAssertTrue(try Self.preset("Back").isAvailable(on: Self.swiss))
        // Keys that type no character never move.
        XCTAssertEqual(try Self.preset("Spotlight").key(on: Self.swiss), 0x2C)
        XCTAssertEqual(try Self.preset("Next Tab").key(on: Self.swiss), 0x2B)
    }

    func testPickerOffersPresetsForTheLayout() throws {
        let editing = ActionCatalog.shortcuts(in: .editing, on: Self.swiss)
        let undo = try XCTUnwrap(editing.first { $0.title == "Undo" })
        XCTAssertEqual(undo.keycode, 0x081C)
        XCTAssertEqual(undo.trailing, "⌘Z")

        let navigation = ActionCatalog.shortcuts(in: .navigation, on: Self.swiss)
        XCTAssertEqual(navigation.first { $0.title == "Back" }?.trailing, "⌘Ü")
        XCTAssertEqual(navigation.first { $0.title == "Zoom Out" }?.trailing, "⌘-")

        let us = ActionCatalog.shortcuts(in: .editing, on: nil)
        XCTAssertEqual(us.first { $0.title == "Undo" }?.keycode, 0x081D)
        XCTAssertEqual(us.first { $0.title == "Undo" }?.trailing, "⌘Z")
    }

    /// A preset whose key would trigger another shortcut with the layout is left out.
    func testPresetsThatTheLayoutCantPressAreLeftOut() throws {
        XCTAssertEqual(try Self.preset("Zoom Out").keycode(on: Self.moved), 0x082E)
        XCTAssertFalse(try Self.preset("Zoom In").isAvailable(on: Self.moved), "⌘ and that key is Zoom Out")
        let navigation = ActionCatalog.shortcuts(in: .navigation, on: Self.moved)
        XCTAssertNil(navigation.first { $0.title == "Zoom In" })
        XCTAssertEqual(navigation.first { $0.title == "Zoom Out" }?.keycode, 0x082E)
    }

    func testPresetKeycodesStayUniqueWithALayout() {
        for layout in [Self.swiss, Self.cyrillic, Self.moved] {
            for group in MacShortcut.Group.allCases {
                let keycodes = ActionCatalog.shortcuts(in: group, on: layout).map(\.keycode)
                XCTAssertEqual(Set(keycodes).count, keycodes.count, "\(layout.name), \(group.rawValue)")
            }
        }
    }

    // MARK: Shortcut names

    func testShortcutNamesFollowTheLayout() {
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x1C, on: Self.swiss), "Undo")
        XCTAssertEqual(MacShortcuts.name(modifiers: [.shift, .command], key: 0x1C, on: Self.swiss), "Redo")
        XCTAssertEqual(MacShortcuts.name(modifiers: [.command, .rightSide], key: 0x1C, on: Self.swiss), "Undo")
        XCTAssertNil(MacShortcuts.name(modifiers: .command, key: 0x1D, on: Self.swiss), "⌘Y on Swiss German")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x38, on: Self.swiss), "Zoom Out")
        XCTAssertNil(MacShortcuts.name(modifiers: .command, key: 0x2D, on: Self.swiss), "⌘' on Swiss German")
        // Keys whose U.S. character the layout types only with a modifier keep their U.S. names.
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x2F, on: Self.swiss), "Back")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x2E, on: Self.swiss), "Zoom In")
        // Without a layout, keys are U.S. keys.
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x1D), "Undo")
    }

    func testAKeyWhoseCharacterMovedHasNoNameAtItsUSPosition() {
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x2E, on: Self.moved), "Zoom Out")
        XCTAssertNil(MacShortcuts.name(modifiers: .command, key: 0x2D, on: Self.moved),
                     "ß is no U.S. character, and the layout types - with another key")
    }

    /// Without a map of what the keys type while ⌘ is held (`CommandKeyMaps`), layouts for other
    /// scripts are taken to type QWERTY letters while ⌘ is held, as most do, so shortcuts keep the
    /// U.S. keys and caps.
    func testOtherScriptsUseUSKeysForShortcuts() throws {
        XCTAssertNil(MacShortcuts.shortcutLayout(Self.cyrillic))
        XCTAssertNotNil(MacShortcuts.shortcutLayout(Self.swiss))
        XCTAssertEqual(try Self.preset("Copy").keycode(on: Self.cyrillic), 0x0806)
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x06, on: Self.cyrillic), "Copy")
        XCTAssertNil(MacShortcuts.name(modifiers: .command, key: 0x37, on: Self.cyrillic))
        XCTAssertEqual(KeyDescriber.combination(.command, 0x06, on: Self.cyrillic), "⌘C")
        XCTAssertEqual(KeyDescriber.keyTitle(0x06, on: Self.cyrillic), "С", "the key types Cyrillic с")
        for group in MacShortcut.Group.allCases {
            XCTAssertEqual(ActionCatalog.shortcuts(in: group, on: Self.cyrillic).map(\.keycode),
                           MacShortcuts.presets.filter { $0.group == group }.map(\.keycode), group.rawValue)
        }
    }

    /// What the keys type while ⌘ is held decides shortcuts, when it is known: here Tifinagh-like
    /// letters, but AZERTY letters with ⌘, as on Tifinagh - AZERTY.
    func testCommandKeysDecideShortcuts() throws {
        // AZERTY on the U.S. letter keys a to z, with m on the U.S. ; key.
        var commandCharacters: [LayoutKeyStroke: String] = [LayoutKeyStroke(0x33): "m"]
        for (offset, character) in "qbcdefghijkl,noparstuvzxyw".enumerated() {
            commandCharacters[LayoutKeyStroke(0x04 + UInt8(offset))] = String(character)
        }
        let typing = Self.layout("Tifinagh-like", letters: "ⴰⴱⵛⴷⴻⴼⴳⵀⵉⵊⴽⵍⵎⵏⵓⵒⵇⵔⵙⵜⵓⵖⵡⵅⵢⵣ")
        CommandKeyMaps.register(KeyboardLayoutMap(identifier: typing.identifier, name: typing.name,
                                                  characters: commandCharacters))
        XCTAssertEqual(try Self.preset("Select All").keycode(on: typing), 0x0814, "LGUI(KC_Q)")
        XCTAssertEqual(try Self.preset("Undo").keycode(on: typing), 0x081A, "LGUI(KC_W)")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x04, on: typing), "Quit App")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x14, on: typing), "Select All")
        XCTAssertEqual(KeyDescriber.combination(.command, 0x14, on: typing), "⌘A")
        XCTAssertEqual(KeyDescriber.keyTitle(0x14, on: typing), "ⵇ", "without ⌘ the key types Tifinagh")
        XCTAssertEqual(KeyDescriber.combination(.control, 0x14, on: typing), "⌃ⵇ", "the ⌘ letters are for ⌘ only")
        XCTAssertEqual(KeyDescriber.combination([.control, .command], 0x14, on: typing), "⌃⌘A")
    }

    /// The macro editor's key menu picks keys for steps with ⌘ as shortcuts are picked.
    @MainActor
    func testMacroKeyMenuPicksKeysForCommandByTheCommandKeys() {
        let typing = Self.layout("Tifinagh-like menu", letters: "ⴰⴱⵛⴷⴻⴼⴳⵀⵉⵊⴽⵍⵎⵏⵓⵒⵇⵔⵙⵜⵓⵖⵡⵅⵢⵣ")
        var commandCharacters: [LayoutKeyStroke: String] = [LayoutKeyStroke(0x33): "m"]
        for (offset, character) in "qbcdefghijkl,noparstuvzxyw".enumerated() {
            commandCharacters[LayoutKeyStroke(0x04 + UInt8(offset))] = String(character)
        }
        CommandKeyMaps.register(KeyboardLayoutMap(identifier: typing.identifier, name: typing.name,
                                                  characters: commandCharacters))
        let withCommand = MacroKeyMenu.choice(for: 0x04, modifiers: .command, layout: typing)
        XCTAssertEqual(withCommand.usage, 0x14, "a is on the U.S. Q key while ⌘ is held")
        XCTAssertNil(withCommand.cap)
        let plain = MacroKeyMenu.choice(for: 0x04, modifiers: [], layout: typing)
        XCTAssertEqual(plain.usage, 0x04, "the layout types no a without ⌘")
        XCTAssertEqual(plain.cap, "ⴰ")
        XCTAssertEqual(MacroKeyMenu.choice(for: 0x1D, modifiers: [], layout: Self.swiss).usage, 0x1C)
    }

    // MARK: Labels

    func testKeysAreLabeledAsTheLayoutLabelsThem() {
        let describer = KeyDescriber(layout: Self.swiss)
        let y = describer.describe(0x1C)
        XCTAssertEqual(y.title, "Z")
        XCTAssertNil(y.caption)
        XCTAssertEqual(y.detail, "Presses the Z key.")
        XCTAssertEqual(y.qmkName, "KC_Y", "QMK names don't depend on the layout")
        XCTAssertEqual(describer.describe(0x2F).title, "Ü")
        XCTAssertEqual(describer.describe(0x2F).qmkName, "KC_LEFT_BRACKET")
        XCTAssertEqual(describer.describe(0x38).title, "Minus")
        XCTAssertEqual(describer.describe(0x38).caption, "-")
        XCTAssertEqual(KeyDescriber.keyTitle(0x1E, on: Self.moved), "&")
        XCTAssertEqual(KeyDescriber(layout: nil).describe(0x1C).title, "Y")
    }

    func testKeysThatTypeNoCharacterKeepTheirNames() {
        let swiss = KeyDescriber(layout: Self.swiss)
        let us = KeyDescriber()
        for usage: UInt16 in [0x28, 0x29, 0x2B, 0x2C, 0x3A, 0x4F, 0x59, 0xE3] {
            XCTAssertEqual(swiss.describe(usage), us.describe(usage), String(format: "0x%02X", usage))
        }
    }

    func testShortcutsAreNamedAndLabeledWithTheLayout() {
        let describer = KeyDescriber(layout: Self.swiss)
        let undo = describer.describe(0x081C)
        XCTAssertEqual(undo.title, "Undo")
        XCTAssertEqual(undo.caption, "⌘Z")
        XCTAssertEqual(undo.qmkName, "LGUI(KC_Y)")
        let y = describer.describe(0x081D)
        XCTAssertEqual(y.title, "⌘Y")
        XCTAssertNil(y.caption)
        XCTAssertEqual(y.qmkName, "LGUI(KC_Z)")
        XCTAssertEqual(describer.describe(0x082E).caption, "⌘^", "Zoom In with the key that types ^")
        XCTAssertEqual(describer.describe(0x221C).title, "Z · hold for ⇧", "MT(MOD_LSFT, KC_Y)")
        XCTAssertEqual(describer.describe(0x411C).title, "Z · hold for layer 1", "LT(1, KC_Y)")
    }

    func testRecorderAndTestPadUseTheLayout() {
        XCTAssertEqual(RecordedShortcut(modifiers: .command, usage: 0x1C).label(on: Self.swiss), "⌘Z")
        XCTAssertEqual(RecordedShortcut(modifiers: [], usage: 0x1C).label(on: Self.swiss), "Z")
        XCTAssertEqual(RecordedShortcut(modifiers: [], usage: 0x28).label(on: Self.swiss), "Return")
        XCTAssertEqual(RecordedShortcut(modifiers: .command, usage: 0x1D).label(on: nil), "⌘Z")

        let undo = TestPadEvent.Key(modifiers: .command, usage: 0x1C)
        XCTAssertEqual(undo.combination(on: Self.swiss), "⌘Z")
        XCTAssertEqual(undo.name(on: Self.swiss), "Undo")
        XCTAssertEqual(undo.spoken(on: Self.swiss), "Command + Z")
        XCTAssertNil(TestPadEvent.Key(modifiers: .command, usage: 0x1D).name(on: Self.swiss))
        XCTAssertNil(TestPadEvent.Key(modifiers: [], usage: 0x1C).name(on: Self.swiss))
        let down = TestPadEvent.Key(modifiers: [], usage: 0x51)
        XCTAssertEqual(down.name(on: Self.swiss), down.name(on: nil))
    }

    // MARK: Layouts from macOS

    @MainActor
    private static func installedLayout(_ identifier: String) throws -> KeyboardLayoutMap {
        let filter = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = sources.first else {
            throw XCTSkip("macOS has no \(identifier) layout")
        }
        let layout = try XCTUnwrap(KeyboardLayoutMap(source: source))
        // What the keys type while ⌘ is held, as KeyboardLayoutMonitor reads it.
        CommandKeyMaps.read(source: source)
        return layout
    }

    @MainActor
    func testSwissGermanFromMacOS() throws {
        let swiss = try Self.installedLayout("com.apple.keylayout.SwissGerman")
        XCTAssertEqual(try Self.preset("Undo").keycode(on: swiss), 0x081C)
        XCTAssertEqual(try Self.preset("Zoom Out").key(on: swiss), 0x38)
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x1C, on: swiss), "Undo")
        XCTAssertNil(MacShortcuts.name(modifiers: .command, key: 0x1D, on: swiss))
        let describer = KeyDescriber(layout: swiss)
        XCTAssertEqual(describer.describe(0x1C).title, "Z")
        XCTAssertEqual(describer.describe(0x2F).title, "Ü")
        XCTAssertEqual(describer.describe(0x081C).title, "Undo")
        XCTAssertEqual(describer.describe(0x081C).caption, "⌘Z")
        XCTAssertEqual(ActionCatalog.shortcuts(in: .editing, on: swiss).first { $0.title == "Undo" }?.trailing, "⌘Z")
    }

    @MainActor
    func testOtherScriptsFromMacOS() throws {
        let russian = try Self.installedLayout("com.apple.keylayout.Russian")
        XCTAssertEqual(try Self.preset("Copy").keycode(on: russian), 0x0806)
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x06, on: russian), "Copy")
        XCTAssertEqual(KeyDescriber.combination(.command, 0x06, on: russian), "⌘C")
        XCTAssertEqual(KeyDescriber.keyTitle(0x06, on: russian), "С")

        // The Q key types ; with Greek; ⌘ with it still quits.
        let greek = try Self.installedLayout("com.apple.keylayout.Greek")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x14, on: greek), "Quit App")
    }

    /// Tifinagh - AZERTY types Tifinagh letters, but AZERTY letters while ⌘ is held: ⌘ and the U.S.
    /// A key is ⌘Q there, and Select All needs the U.S. Q key.
    @MainActor
    func testCommandKeysDecideShortcutsFromMacOS() throws {
        let tifinagh = try Self.installedLayout("com.apple.keylayout.Tifinagh-AZERTY")
        XCTAssertEqual(try Self.preset("Select All").keycode(on: tifinagh), 0x0814, "LGUI(KC_Q)")
        XCTAssertEqual(try Self.preset("Undo").keycode(on: tifinagh), 0x081A, "LGUI(KC_W)")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x04, on: tifinagh), "Quit App")
        XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x14, on: tifinagh), "Select All")
        XCTAssertEqual(KeyDescriber.combination(.command, 0x14, on: tifinagh), "⌘A")
    }

    /// Every layout macOS has: presets press keys that type their characters while ⌘ is held,
    /// keep distinct keycodes, and are named as themselves; ⌘ and the U.S. Z key is Undo only
    /// where it types z with ⌘.
    @MainActor
    func testEveryInstalledLayout() throws {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        let sources = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
        let layouts = sources.compactMap { source in
            KeyboardLayoutMap(source: source).map { (typing: $0, command: CommandKeyMaps.read(source: source)) }
        }
        guard !layouts.isEmpty else { throw XCTSkip("macOS lists no keyboard layouts") }
        let letterPresets = ["Copy", "Paste", "Cut", "Undo", "Redo", "Select All", "Find", "Save"]
        for (layout, command) in layouts {
            let command = try XCTUnwrap(command, layout.identifier)
            let available = MacShortcuts.presets.filter { $0.isAvailable(on: layout) }
            let keycodes = available.map { $0.keycode(on: layout) }
            XCTAssertEqual(Set(keycodes).count, keycodes.count, layout.identifier)
            for preset in available {
                let key = preset.key(on: layout)
                XCTAssertEqual(MacShortcuts.name(modifiers: preset.modifiers, key: key, on: layout), preset.name,
                               "\(layout.identifier): \(preset.name)")
                guard key != preset.key else { continue }
                XCTAssertEqual(command.keyCap(for: key)?.lowercased(), KeyDescriber.keyCap(preset.key).lowercased(),
                               "\(layout.identifier): \(preset.name) presses a key that types its character")
            }
            let typesLatinLetters = "abcdefghijklmnopqrstuvwxyz".allSatisfy { letter in
                command.strokes(for: letter).map { $0.count == 1 && $0[0].modifiers.isEmpty } ?? false
            }
            guard typesLatinLetters else { continue }
            for name in letterPresets {
                XCTAssertTrue(available.contains { $0.name == name }, "\(layout.identifier): \(name)")
            }
            XCTAssertEqual(MacShortcuts.name(modifiers: .command, key: 0x1D, on: layout) == "Undo",
                           command.keyCap(for: 0x1D) == "Z", layout.identifier)
        }
    }
}
