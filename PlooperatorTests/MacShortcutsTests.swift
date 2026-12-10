import XCTest
@testable import Plooperator

/// Standard macOS shortcuts (Apple's "Mac keyboard shortcuts" guide), written as QMK keycodes.
final class MacShortcutsTests: XCTestCase {
    private let qmk = QMKExpression()

    private static let expected: [String: String] = [
        "Copy": "LGUI(KC_C)", "Paste": "LGUI(KC_V)", "Cut": "LGUI(KC_X)", "Undo": "LGUI(KC_Z)",
        "Redo": "LSFT(LGUI(KC_Z))", "Select All": "LGUI(KC_A)", "Find": "LGUI(KC_F)", "Save": "LGUI(KC_S)",
        "Print": "LGUI(KC_P)", "Move to Trash": "LGUI(KC_BACKSPACE)",
        "Back": "LGUI(KC_LEFT_BRACKET)", "Forward": "LGUI(KC_RIGHT_BRACKET)", "Reload": "LGUI(KC_R)",
        "Zoom In": "LGUI(KC_EQUAL)", "Zoom Out": "LGUI(KC_MINUS)", "Actual Size": "LGUI(KC_0)", "Open": "LGUI(KC_O)",
        "New Tab": "LGUI(KC_T)", "Reopen Closed Tab": "LSFT(LGUI(KC_T))", "Close Tab or Window": "LGUI(KC_W)",
        "Next Tab": "LCTL(KC_TAB)", "Previous Tab": "LCTL(LSFT(KC_TAB))", "New Window": "LGUI(KC_N)",
        "Next Window of App": "LGUI(KC_GRAVE)", "Minimize Window": "LGUI(KC_M)", "Full Screen": "LCTL(LGUI(KC_F))",
        "Hide App": "LGUI(KC_H)", "Quit App": "LGUI(KC_Q)", "Switch Apps": "LGUI(KC_TAB)",
        "Mission Control": "LCTL(KC_UP)", "App Windows": "LCTL(KC_DOWN)", "Previous Desktop": "LCTL(KC_LEFT)",
        "Next Desktop": "LCTL(KC_RIGHT)", "Spotlight": "LGUI(KC_SPACE)", "Screenshot": "LSFT(LGUI(KC_3))",
        "Screenshot of Selection": "LSFT(LGUI(KC_4))", "Screenshot & Recording": "LSFT(LGUI(KC_5))",
        "Emoji & Symbols": "LCTL(LGUI(KC_SPACE))", "Settings": "LGUI(KC_COMMA)",
        "Force Quit": "LALT(LGUI(KC_ESCAPE))", "Lock Screen": "LCTL(LGUI(KC_Q))",
    ]

    func testPresetsAreTheStandardShortcuts() throws {
        XCTAssertEqual(Set(MacShortcuts.presets.map(\.name)), Set(Self.expected.keys))
        for shortcut in MacShortcuts.presets {
            guard let expression = Self.expected[shortcut.name] else { continue }
            let value = try qmk.evaluate(expression)
            XCTAssertEqual(shortcut.keycode, value, "\(shortcut.name) should be \(expression)")
            XCTAssertEqual(KeyAction(rawValue: value), .modified(shortcut.modifiers, shortcut.key), shortcut.name)
        }
    }

    /// The picker identifies presets by keycode, so no two may share one.
    func testPresetKeycodesAreUnique() {
        let keycodes = MacShortcuts.presets.map(\.id)
        XCTAssertEqual(Set(keycodes).count, keycodes.count)
    }

    func testNamesForRecordedCombinations() throws {
        func name(_ expression: String) throws -> String? {
            guard case .modified(let modifiers, let key) = KeyAction(rawValue: try qmk.evaluate(expression)) else {
                return nil
            }
            return MacShortcuts.name(modifiers: modifiers, key: key)
        }
        XCTAssertEqual(try name("LGUI(KC_C)"), "Copy")
        // macOS doesn't tell left and right modifiers apart for shortcuts.
        XCTAssertEqual(try name("RGUI(KC_C)"), "Copy")
        XCTAssertEqual(try name("RSFT(RGUI(KC_Z))"), "Redo")
        XCTAssertEqual(try name("LSFT(LGUI(KC_RIGHT_BRACKET))"), "Next Tab")
        XCTAssertEqual(try name("LSFT(LGUI(KC_LEFT_BRACKET))"), "Previous Tab")
        XCTAssertEqual(try name("LGUI(KC_UP)"), "Top of Document")
        XCTAssertEqual(try name("LALT(KC_LEFT)"), "Previous Word")
        XCTAssertNil(try name("LCTL(LALT(KC_T))"))
        XCTAssertNil(try name("LCTL(KC_C)"))
    }
}
