import Carbon.HIToolbox
import XCTest
@testable import Plooperator

/// Typing text with keyboard layouts other than U.S. English: the firmware's U.S. key presses,
/// text converted to key presses for a layout, key presses read back as text, and the macro
/// editor's draft. Most tests use small layouts built by hand; the last ones read layouts from
/// macOS.
final class KeyboardLayoutTextTests: XCTestCase {
    // MARK: Layouts built by hand

    /// U.S. English: every printable ASCII character on the key the firmware presses for it.
    private static let us: KeyboardLayoutMap = {
        var characters: [LayoutKeyStroke: String] = [:]
        for byte in UInt8(0x20)...0x7E {
            let character = Character(UnicodeScalar(byte))
            if let stroke = KeyboardLayoutText.firmwareStroke(for: character) {
                characters[stroke] = String(character)
            }
        }
        return KeyboardLayoutMap(identifier: "test.us", name: "U.S.", characters: characters)
    }()

    private static let caret = LayoutKeyStroke(0x2E)
    private static let tilde = LayoutKeyStroke(0x11, [.option])
    private static let space = LayoutKeyStroke(0x2C)

    /// Part of Swiss German: Y and Z swapped, the Swiss characters on Shift and the digits, @ on
    /// Option-G, ü and è on the U.S. [ key, the keypad's 1, ^ as a dead key on the U.S. = key (and
    /// on its own with Shift-Option), and ~ as a dead key on Option-N.
    private static let swiss: KeyboardLayoutMap = {
        var characters: [LayoutKeyStroke: String] = [:]
        for (offset, letter) in "abcdefghijklmnopqrstuvwxzy".enumerated() {
            characters[LayoutKeyStroke(0x04 + UInt8(offset))] = String(letter)
            characters[LayoutKeyStroke(0x04 + UInt8(offset), [.shift])] = letter.uppercased()
        }
        for (offset, (digit, shifted)) in zip("1234567890", "+\"*ç%&/()=").enumerated() {
            characters[LayoutKeyStroke(0x1E + UInt8(offset))] = String(digit)
            characters[LayoutKeyStroke(0x1E + UInt8(offset), [.shift])] = String(shifted)
        }
        characters[space] = " "
        characters[LayoutKeyStroke(0x59)] = "1"
        characters[LayoutKeyStroke(0x0A, [.option])] = "@"
        characters[LayoutKeyStroke(0x2F)] = "ü"
        characters[LayoutKeyStroke(0x2F, [.shift])] = "è"
        characters[LayoutKeyStroke(0x36)] = ","
        characters[LayoutKeyStroke(0x37)] = "."
        characters[LayoutKeyStroke(0x2E, [.shift, .option])] = "^"
        let deadKeys: [LayoutKeyStroke: [LayoutKeyStroke: String]] = [
            caret: [space: "^", LayoutKeyStroke(0x04): "â", LayoutKeyStroke(0x08): "ê", LayoutKeyStroke(0x14): "^q"],
            tilde: [space: "~", LayoutKeyStroke(0x04): "ã", LayoutKeyStroke(0x11): "ñ"],
        ]
        return KeyboardLayoutMap(identifier: "test.swiss", name: "Swiss German", characters: characters,
                                 deadKeys: deadKeys)
    }()

    // MARK: The firmware's U.S. text

    /// `ascii_to_keycode_lut` in QMK's `quantum/send_string/send_string.c` for 0x20–0x7E.
    private static let sendStringKeys = """
        KC_SPACE KC_1 KC_QUOTE KC_3 KC_4 KC_5 KC_7 KC_QUOTE KC_9 KC_0 KC_8 KC_EQUAL KC_COMMA KC_MINUS KC_DOT KC_SLASH \
        KC_0 KC_1 KC_2 KC_3 KC_4 KC_5 KC_6 KC_7 KC_8 KC_9 KC_SEMICOLON KC_SEMICOLON KC_COMMA KC_EQUAL KC_DOT KC_SLASH \
        KC_2 KC_A KC_B KC_C KC_D KC_E KC_F KC_G KC_H KC_I KC_J KC_K KC_L KC_M KC_N KC_O \
        KC_P KC_Q KC_R KC_S KC_T KC_U KC_V KC_W KC_X KC_Y KC_Z KC_LEFT_BRACKET KC_BACKSLASH KC_RIGHT_BRACKET KC_6 KC_MINUS \
        KC_GRAVE KC_A KC_B KC_C KC_D KC_E KC_F KC_G KC_H KC_I KC_J KC_K KC_L KC_M KC_N KC_O \
        KC_P KC_Q KC_R KC_S KC_T KC_U KC_V KC_W KC_X KC_Y KC_Z KC_LEFT_BRACKET KC_BACKSLASH KC_RIGHT_BRACKET KC_GRAVE
        """

    /// The characters `ascii_to_shift_lut` types with Shift.
    private static let sendStringShifted = "!\"#$%&()*+:<>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ^_{|}~"

    func testFirmwareTypesASCIIWithSendStringKeys() throws {
        let names = Self.sendStringKeys.split(whereSeparator: \.isWhitespace)
        XCTAssertEqual(names.count, 0x7E - 0x20 + 1)
        for (offset, name) in names.enumerated() {
            let character = Character(UnicodeScalar(UInt8(0x20 + offset)))
            let usage = try XCTUnwrap(QMKBasicKeycodes.values[String(name)], String(name))
            let modifiers: ModifierMask = Self.sendStringShifted.contains(character) ? [.shift] : []
            XCTAssertEqual(KeyboardLayoutText.firmwareStroke(for: character), LayoutKeyStroke(UInt8(usage), modifiers),
                           "“\(character)”")
        }
    }

    /// BS, TAB, LF, ESC and DEL are the control characters `ascii_to_keycode_lut` has keys for.
    func testFirmwareTypesControlCharactersWithTheirKeys() throws {
        let expected: [(Character, String)] = [
            ("\u{08}", "KC_BACKSPACE"), ("\t", "KC_TAB"), ("\n", "KC_ENTER"), ("\u{1B}", "KC_ESCAPE"),
            ("\u{7F}", "KC_DELETE"),
        ]
        for (character, name) in expected {
            let usage = try XCTUnwrap(QMKBasicKeycodes.values[name], name)
            XCTAssertEqual(KeyboardLayoutText.firmwareStroke(for: character), LayoutKeyStroke(UInt8(usage)), name)
        }
        XCTAssertNil(KeyboardLayoutText.firmwareStroke(for: "\u{07}"))
        XCTAssertNil(KeyboardLayoutText.firmwareStroke(for: "é"))
    }

    /// The firmware has keys for exactly the characters a text step can hold. (CR is stored as LF.)
    func testFirmwareTypesWhatTextStepsHold() {
        for byte in UInt8(0)...0x7F where byte != 0x0D {
            let character = Character(UnicodeScalar(byte))
            let encodes = (try? MacroCodec.encode(Macro(steps: [.text(String(character))]))) != nil
            XCTAssertEqual(KeyboardLayoutText.firmwareStroke(for: character) != nil, encodes,
                           String(format: "0x%02X", byte))
        }
    }

    func testUSLayoutTypesTextAsWritten() {
        XCTAssertTrue(Self.us.typesUSTextCorrectly)
        XCTAssertTrue(KeyboardLayoutText.mismatches(on: Self.us).isEmpty)
        XCTAssertEqual(KeyboardLayoutText.firmwareOutput("Hi, it's ~5 °C\n", on: Self.us), "Hi, it's ~5 C\n")
    }

    func testOtherLayoutsChangeUSText() {
        XCTAssertFalse(Self.swiss.typesUSTextCorrectly)
        XCTAssertEqual(KeyboardLayoutText.firmwareOutput("Hey, zoo!", on: Self.swiss), "Hez, yoo+")
        let mismatches = KeyboardLayoutText.mismatches(on: Self.swiss)
        XCTAssertEqual(mismatches.map(\.written), ["z", "y", "@"])
        XCTAssertEqual(mismatches.map(\.typed), ["y", "z", "\""])
    }

    /// A dead key for an ASCII character changes the character after it, as ' then e types é on
    /// U.S. International.
    func testDeadKeysForASCIICharactersChangeUSText() {
        let quote = LayoutKeyStroke(0x34)
        var characters = Self.us.characters
        characters[quote] = nil
        let international = KeyboardLayoutMap(identifier: "test.international", name: "U.S. International",
                                              characters: characters,
                                              deadKeys: [quote: [Self.space: "'", LayoutKeyStroke(0x08): "é"]])
        XCTAssertFalse(international.typesUSTextCorrectly)
        XCTAssertEqual(KeyboardLayoutText.firmwareOutput("it's 'em", on: international), "it's ém")
        let mismatches = KeyboardLayoutText.mismatches(on: international)
        XCTAssertEqual(mismatches.map(\.written), ["'e"])
        XCTAssertEqual(mismatches.map(\.typed), ["é"])
    }

    // MARK: Text to key presses

    func testConvertUsesTheLayoutsKeys() throws {
        let steps = KeyboardLayoutText.convert("Zy@", for: Self.swiss).steps
        XCTAssertEqual(steps, [.tap([.shift], 0x1C), .tap([], 0x1D), .tap([.option], 0x0A)])
        // A tap is three bytes, and six more for each modifier held around it.
        let bytes = try MacroCodec.encode(Macro(steps: steps))
        XCTAssertEqual(bytes, [
            0x01, 0x02, 0xE1, 0x01, 0x01, 0x1C, 0x01, 0x03, 0xE1,
            0x01, 0x01, 0x1D,
            0x01, 0x02, 0xE2, 0x01, 0x01, 0x0A, 0x01, 0x03, 0xE2,
        ])
        XCTAssertEqual(MacroCodec.decodeSteps(bytes), steps, "the trackball gives the same taps back")
    }

    func testConvertListsCharactersTheLayoutCantTypeOnceInOrder() {
        let conversion = KeyboardLayoutText.convert("a€b→€", for: Self.swiss)
        XCTAssertEqual(conversion.strokes, [LayoutKeyStroke(0x04), LayoutKeyStroke(0x05)])
        XCTAssertEqual(conversion.untypeable, ["€", "→"])
    }

    func testConvertTypesLineBreaksAndTabsWithTheirKeys() {
        let conversion = KeyboardLayoutText.convert("a\r\nb\rc\td", for: Self.swiss)
        XCTAssertEqual(conversion.strokes.map(\.usage), [0x04, 0x28, 0x05, 0x28, 0x06, 0x2B, 0x07])
        XCTAssertTrue(conversion.untypeable.isEmpty)
        XCTAssertEqual(Self.swiss.text(typedBy: conversion.strokes), "a\nb\nc\td")
    }

    func testDeadKeys() {
        let q = LayoutKeyStroke(0x14), b = LayoutKeyStroke(0x05)
        XCTAssertEqual(Self.swiss.strokes(for: "ê"), [Self.caret, LayoutKeyStroke(0x08)])
        XCTAssertEqual(Self.swiss.strokes(for: "ñ"), [Self.tilde, LayoutKeyStroke(0x11)])
        XCTAssertEqual(Self.swiss.strokes(for: "~"), [Self.tilde, Self.space])
        XCTAssertEqual(Self.swiss.strokes(for: "^"), [LayoutKeyStroke(0x2E, [.shift, .option])],
                       "one key beats a dead key and a space")
        XCTAssertEqual(Self.swiss.text(typedBy: [Self.caret, q]), "^q")
        XCTAssertNil(Self.swiss.text(typedBy: [q, Self.caret]), "ends on a dead key")
        XCTAssertEqual(Self.swiss.approximateText(typedBy: [q, Self.caret]), "q^")
        XCTAssertNil(Self.swiss.text(typedBy: [Self.caret, b]), "the layout data has nothing for b after ^")
        XCTAssertEqual(Self.swiss.approximateText(typedBy: [Self.caret, b]), "^b")
    }

    func testPrefersMainKeysThenFewerModifiersThenLowerUsages() {
        let layout = KeyboardLayoutMap(identifier: "test.choices", name: "Choices", characters: [
            LayoutKeyStroke(0x59): "1", LayoutKeyStroke(0x1E, [.shift]): "1",
            LayoutKeyStroke(0x24, [.shift, .option]): "|", LayoutKeyStroke(0x25, [.option]): "|",
            LayoutKeyStroke(0x64): "x", LayoutKeyStroke(0x1B): "x",
        ])
        XCTAssertEqual(layout.strokes(for: "1"), [LayoutKeyStroke(0x1E, [.shift])])
        XCTAssertEqual(layout.strokes(for: "|"), [LayoutKeyStroke(0x25, [.option])])
        XCTAssertEqual(layout.strokes(for: "x"), [LayoutKeyStroke(0x1B)])
        XCTAssertNil(layout.strokes(for: "y"))
    }

    func testKeyCapsAreWhatTheKeysType() {
        XCTAssertEqual(Self.swiss.keyCap(for: 0x1C), "Z")
        XCTAssertEqual(Self.swiss.keyCap(for: 0x2F), "Ü")
        XCTAssertEqual(Self.swiss.keyCap(for: 0x2E), "^", "a dead key shows its accent")
        XCTAssertNil(Self.swiss.keyCap(for: 0x2C), "space")
        XCTAssertNil(Self.swiss.keyCap(for: 0x3A), "F1 types nothing")
    }

    // MARK: Key presses back to text

    func testSegmentsTurnTypedRunsBackIntoText() {
        let typed = KeyboardLayoutText.convert("Zoo ê", for: Self.swiss).strokes
        let steps: [MacroStep] = typed.map(\.step) + [
            .tap(.command, 0x06), .delay(100),
            .tap([], 0x1D), .tap(.command, 0x19),
            .tap([], 0x2C), .tap([], 0x2C), .press(0xE1),
            .tap([], 0x1B), .tap([], 0x2E),
        ]
        XCTAssertEqual(KeyboardLayoutText.segments(of: steps, on: Self.swiss), [
            .text("Zoo ê", typed), .step(.tap(.command, 0x06)), .step(.delay(100)),
            .step(.tap([], 0x1D)), .step(.tap(.command, 0x19)),
            .step(.tap([], 0x2C)), .step(.tap([], 0x2C)), .step(.press(0xE1)),
            .step(.tap([], 0x1B)), .step(.tap([], 0x2E)),
        ])
    }

    // MARK: Describing and choosing keys

    /// Shortcuts go by characters: ⌘Z must press the key that types z with the layout.
    func testKeysChosenByNamePressTheLayoutsKeyForTheCharacter() {
        XCTAssertEqual(KeyboardLayoutText.usCharacter(for: 0x1D), "z")
        XCTAssertEqual(KeyboardLayoutText.usCharacter(for: 0x2F), "[")
        XCTAssertNil(KeyboardLayoutText.usCharacter(for: 0x28))
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x1D, on: Self.swiss), 0x1C)
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x1C, on: Self.swiss), 0x1D)
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x06, on: Self.swiss), 0x06)
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x2F, on: Self.swiss), 0x2F, "no [ without a modifier")
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x28, on: Self.swiss), 0x28, "Return types no character")
        XCTAssertEqual(KeyboardLayoutText.layoutKey(forUSKey: 0x1D, on: nil), 0x1D)
    }

    func testDescribesKeysAsTheLayoutLabelsThem() {
        XCTAssertEqual(MacroKeyDescription.shortcut(modifiers: [], usage: 0x1D, layout: Self.swiss),
                       "Types “y” with Swiss German")
        XCTAssertEqual(MacroKeyDescription.shortcut(modifiers: [.shift], usage: 0x1E, layout: Self.swiss),
                       "Types “+” with Swiss German")
        XCTAssertEqual(MacroKeyDescription.shortcut(modifiers: .command, usage: 0x1D, layout: Self.swiss)?
            .hasPrefix("⌘Y with Swiss German"), true)
        XCTAssertNil(MacroKeyDescription.shortcut(modifiers: [], usage: 0x04, layout: Self.swiss))
        XCTAssertEqual(MacroKeyDescription.shortcut(modifiers: .command, usage: 0x06, layout: Self.swiss),
                       MacShortcuts.name(modifiers: .command, key: 0x06))
        XCTAssertEqual(MacroKeyDescription.key(usage: 0x1C, layout: Self.swiss), "The Z key with Swiss German")
        XCTAssertNil(MacroKeyDescription.key(usage: 0x04, layout: Self.swiss))
        XCTAssertNil(MacroKeyDescription.key(usage: 0x1C, layout: nil))
    }

    // MARK: The editor's draft

    @MainActor
    private static func draft(with macros: [[MacroStep]], layout: KeyboardLayoutMap? = nil) -> MacroDraft {
        let draft = MacroDraft()
        let device = macros.map { Macro(steps: $0) }
        draft.setLayout(layout, device: device)
        draft.sync(with: device)
        return draft
    }

    @MainActor
    func testDraftShowsConvertedTextAsOneStep() {
        let steps = KeyboardLayoutText.convert("Zoo", for: Self.swiss).steps + [.tap(.command, 0x06)]
        let draft = Self.draft(with: [steps], layout: Self.swiss)
        let contents = draft.macros[0].map(\.content)
        XCTAssertEqual(contents.count, 2)
        guard case .keyText(let keyText) = contents.first else { return XCTFail("\(contents)") }
        XCTAssertEqual(keyText.text, "Zoo")
        XCTAssertEqual(keyText.layoutID, "test.swiss")
        XCTAssertEqual(contents.last, .shortcut(.command, 0x06))
        XCTAssertEqual(draft.summary(ofMacro: 0), "“Zoo” ⌘C")
        XCTAssertFalse(draft.hasChanges(comparedTo: [Macro(steps: steps)]))
    }

    @MainActor
    func testDraftCountsBytesLikeTheCodec() throws {
        let draft = Self.draft(with: [[.text("ab")], [], [.tap(.command, 0x06)], []])
        XCTAssertEqual(draft.bytes(inMacro: 2), 9)
        XCTAssertEqual(draft.usedBytes, 2 + 1 + 1 + 9 + 1)
        XCTAssertEqual(draft.usedBytes, try MacroCodec.encode(draft.savedMacros).count)
    }

    /// A step with an error counts only the bytes it can store, so a last macro whose steps
    /// store nothing adds no end bytes.
    @MainActor
    func testUnfinishedStepsAddNoBytes() throws {
        let draft = Self.draft(with: [[.text("abc")], [], [], []])
        XCTAssertNotNil(draft.addStep(.shortcut, toMacro: 3, after: nil)) // no shortcut recorded yet
        XCTAssertEqual(draft.usedBytes, 4)
        draft.macros[3][0].content = .shortcut(.command, 0x06)
        XCTAssertEqual(draft.usedBytes, 3 + 1 + 1 + 1 + 9 + 1)
        XCTAssertEqual(draft.usedBytes, try MacroCodec.encode(draft.savedMacros).count)
    }

    @MainActor
    func testUnfinishedStepsKeepTheDraftFromBeingSaved() throws {
        let device = [Macro(), Macro()]
        let draft = Self.draft(with: [[], []])
        let id = try XCTUnwrap(draft.addStep(.shortcut, toMacro: 1, after: nil))
        XCTAssertNotNil(draft.statuses(inMacro: 1)[id]?.error)
        XCTAssertTrue(draft.hasErrors)
        XCTAssertNil(draft.savableMacros)
        draft.macros[1][0].content = .shortcut(.command, 0x06)
        XCTAssertFalse(draft.hasErrors)
        XCTAssertEqual(draft.savableMacros, [Macro(), Macro(steps: [.tap(.command, 0x06)])])
        XCTAssertTrue(draft.hasChanges(comparedTo: device))
        XCTAssertTrue(draft.hasChanges(inMacro: 1, comparedTo: device))
        XCTAssertFalse(draft.hasChanges(inMacro: 0, comparedTo: device))
    }

    @MainActor
    func testTextStepsMustBeASCIIUnlessTypedAsKeyPresses() {
        let draft = Self.draft(with: [[]], layout: Self.swiss)
        draft.macros[0] = [MacroDraftStep(.text("Grüezi"))]
        let id = draft.macros[0][0].id
        XCTAssertEqual(draft.statuses(inMacro: 0)[id]?.error?.contains("ü"), true)
        draft.macros[0][0].content = .keyText(MacroKeyText(text: "Grüezi", layout: Self.swiss))
        XCTAssertFalse(draft.hasErrors)
        // G is Shift-G (nine bytes); r, ü, e, z and i are three bytes each.
        XCTAssertEqual(draft.bytes(inMacro: 0), 9 + 5 * 3)
        draft.macros[0][0].content = .keyText(MacroKeyText(text: "a€", layout: Self.swiss))
        XCTAssertEqual(draft.statuses(inMacro: 0)[id]?.error?.contains("€"), true)
    }

    @MainActor
    func testReleaseStepsReleaseTheKeyStillHeld() {
        let leftShift: UInt8 = 0xE1
        let draft = Self.draft(with: [[.press(leftShift), .text("abc")]])
        let pressID = draft.macros[0][0].id
        XCTAssertNotNil(draft.statuses(inMacro: 0)[pressID]?.warning)
        draft.addStep(.release, toMacro: 0, after: nil)
        XCTAssertEqual(draft.macros[0].last?.content, .release(leftShift))
        XCTAssertNil(draft.statuses(inMacro: 0)[pressID]?.warning)
    }

    @MainActor
    func testMovingAndDeletingSteps() throws {
        let draft = Self.draft(with: [[.text("a"), .text("b"), .text("c")]])
        let ids = draft.macros[0].map(\.id)
        XCTAssertFalse(draft.canMoveStep(ids[0], by: -1, inMacro: 0))
        XCTAssertTrue(draft.canMoveStep(ids[0], by: 1, inMacro: 0))
        draft.moveStep(ids[0], by: 1, inMacro: 0)
        XCTAssertEqual(draft.savedMacros, [Macro(steps: [.text("b"), .text("a"), .text("c")])])
        XCTAssertEqual(draft.deleteStep(ids[0], fromMacro: 0), ids[2], "the next step takes its place")
        XCTAssertEqual(draft.deleteStep(ids[2], fromMacro: 0), ids[1], "or else the one before")
        let copy = try XCTUnwrap(draft.duplicateStep(ids[1], inMacro: 0))
        XCTAssertEqual(draft.macros[0].map(\.id), [ids[1], copy])
    }

    @MainActor
    func testDraftKeepsEditsWhenTheTrackballChanges() {
        let first = [Macro(steps: [.text("a")])]
        let second = [Macro(steps: [.text("b")])]
        let draft = Self.draft(with: [[.text("a")]])
        draft.macros[0][0].content = .text("edited")
        draft.sync(with: second)
        XCTAssertEqual(draft.savedMacros, [Macro(steps: [.text("edited")])], "edits are kept")
        XCTAssertTrue(draft.hasChanges(comparedTo: second))
        draft.revert(to: second)
        XCTAssertEqual(draft.savedMacros, second)
        draft.sync(with: first)
        XCTAssertEqual(draft.savedMacros, first, "an unedited draft follows the trackball")
    }

    /// Text with only untypeable characters stores nothing new, but it is still an edit.
    @MainActor
    func testEditsThatStoreNothingNewSurviveALayoutChange() {
        let device = [Macro(steps: KeyboardLayoutText.convert("ab", for: Self.swiss).steps)]
        let draft = Self.draft(with: [device[0].steps], layout: Self.swiss)
        draft.macros[0][0].content = .keyText(MacroKeyText(text: "ab🙂", layout: Self.swiss))
        XCTAssertFalse(draft.hasChanges(comparedTo: device))
        XCTAssertTrue(draft.hasErrors)
        draft.setLayout(Self.us, device: device)
        guard case .keyText(let keyText) = draft.macros[0].first?.content else { return XCTFail("the edit is gone") }
        XCTAssertEqual(keyText.text, "ab🙂")
    }

    @MainActor
    func testSavingDropsEmptyTextSteps() {
        let saved = [Macro(steps: [.text("a")])]
        let draft = Self.draft(with: [[.text("a")]])
        draft.addStep(.text, toMacro: 0, after: nil)
        XCTAssertEqual(draft.macros[0].count, 2)
        XCTAssertFalse(draft.hasChanges(comparedTo: saved), "an empty text step stores nothing")
        draft.didSave(saved)
        XCTAssertEqual(draft.macros[0].map(\.content), [.text("a")])
    }

    // MARK: Layouts from macOS

    @MainActor
    private static func installedLayout(_ identifier: String) throws -> KeyboardLayoutMap {
        let filter = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = sources.first else {
            throw XCTSkip("macOS has no \(identifier) layout")
        }
        return try XCTUnwrap(KeyboardLayoutMap(source: source))
    }

    @MainActor
    func testReadsUSEnglishFromMacOS() throws {
        let us = try Self.installedLayout("com.apple.keylayout.US")
        XCTAssertTrue(us.typesUSTextCorrectly)
        XCTAssertTrue(KeyboardLayoutText.mismatches(on: us).isEmpty)
        for byte in UInt8(0x20)...0x7E {
            let character = Character(UnicodeScalar(byte))
            XCTAssertEqual(us.strokes(for: character), KeyboardLayoutText.firmwareStroke(for: character).map { [$0] },
                           "“\(character)”")
        }
    }

    @MainActor
    func testReadsSwissGermanFromMacOS() throws {
        let swiss = try Self.installedLayout("com.apple.keylayout.SwissGerman")
        XCTAssertEqual(swiss.identifier, "com.apple.keylayout.SwissGerman")
        XCTAssertFalse(swiss.typesUSTextCorrectly)
        XCTAssertEqual(swiss.strokes(for: "z"), [LayoutKeyStroke(0x1C)])
        XCTAssertEqual(swiss.strokes(for: "Y"), [LayoutKeyStroke(0x1D, [.shift])])
        XCTAssertEqual(swiss.strokes(for: "@"), [LayoutKeyStroke(0x0A, [.option])])
        XCTAssertEqual(swiss.strokes(for: "ü"), [LayoutKeyStroke(0x2F)])
        XCTAssertEqual(swiss.strokes(for: "â"), [LayoutKeyStroke(0x2E), LayoutKeyStroke(0x04)])
        XCTAssertEqual(swiss.text(typedBy: [LayoutKeyStroke(0x2E), LayoutKeyStroke(0x14)]), "^q")
        XCTAssertEqual(swiss.keyCap(for: 0x1C), "Z")
        XCTAssertEqual(KeyboardLayoutText.firmwareOutput("zy", on: swiss), "yz")
        let text = "Grüezi @ Zürich, ~ç~ â"
        let conversion = KeyboardLayoutText.convert(text, for: swiss)
        XCTAssertEqual(conversion.untypeable, [])
        XCTAssertEqual(swiss.text(typedBy: conversion.strokes), text)
        XCTAssertEqual(KeyboardLayoutText.segments(of: conversion.steps, on: swiss).first,
                       .text(text, conversion.strokes))
    }
}
