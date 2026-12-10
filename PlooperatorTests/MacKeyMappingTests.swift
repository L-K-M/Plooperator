import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Plooperator

/// macOS virtual key codes (Carbon `kVK_*`) to the QMK keycodes for the same physical keys.
final class MacKeyMappingTests: XCTestCase {
    private let qmk = QMKExpression()

    private static let letters = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_H,
        kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P,
        kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z,
    ]
    private static let digits = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0,
    ]
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let keypadDigits = [
        kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
        kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9, kVK_ANSI_Keypad0,
    ]

    private static let named: [(Int, String)] = [
        (kVK_Return, "KC_ENTER"), (kVK_Escape, "KC_ESCAPE"), (kVK_Delete, "KC_BACKSPACE"),
        (kVK_ForwardDelete, "KC_DELETE"), (kVK_Tab, "KC_TAB"), (kVK_Space, "KC_SPACE"),
        (kVK_ANSI_Minus, "KC_MINUS"), (kVK_ANSI_Equal, "KC_EQUAL"),
        (kVK_ANSI_LeftBracket, "KC_LEFT_BRACKET"), (kVK_ANSI_RightBracket, "KC_RIGHT_BRACKET"),
        (kVK_ANSI_Backslash, "KC_BACKSLASH"), (kVK_ANSI_Semicolon, "KC_SEMICOLON"), (kVK_ANSI_Quote, "KC_QUOTE"),
        (kVK_ANSI_Grave, "KC_GRAVE"), (kVK_ANSI_Comma, "KC_COMMA"), (kVK_ANSI_Period, "KC_DOT"),
        (kVK_ANSI_Slash, "KC_SLASH"), (kVK_CapsLock, "KC_CAPS_LOCK"),
        // A PC keyboard's Insert key arrives as kVK_Help.
        (kVK_Help, "KC_INSERT"), (kVK_Home, "KC_HOME"), (kVK_End, "KC_END"),
        (kVK_PageUp, "KC_PAGE_UP"), (kVK_PageDown, "KC_PAGE_DOWN"),
        (kVK_LeftArrow, "KC_LEFT"), (kVK_RightArrow, "KC_RIGHT"), (kVK_UpArrow, "KC_UP"), (kVK_DownArrow, "KC_DOWN"),
        (kVK_ANSI_KeypadClear, "KC_NUM_LOCK"), (kVK_ANSI_KeypadDivide, "KC_KP_SLASH"),
        (kVK_ANSI_KeypadMultiply, "KC_KP_ASTERISK"), (kVK_ANSI_KeypadMinus, "KC_KP_MINUS"),
        (kVK_ANSI_KeypadPlus, "KC_KP_PLUS"), (kVK_ANSI_KeypadEnter, "KC_KP_ENTER"),
        (kVK_ANSI_KeypadDecimal, "KC_KP_DOT"), (kVK_ANSI_KeypadEquals, "KC_KP_EQUAL"),
        (kVK_ContextualMenu, "KC_APPLICATION"), (kVK_JIS_KeypadComma, "KC_KP_COMMA"),
        (kVK_JIS_Underscore, "KC_INTERNATIONAL_1"), (kVK_JIS_Yen, "KC_INTERNATIONAL_3"),
        (kVK_JIS_Kana, "KC_LANGUAGE_1"), (kVK_JIS_Eisu, "KC_LANGUAGE_2"),
        (kVK_Mute, "KC_AUDIO_MUTE"), (kVK_VolumeUp, "KC_AUDIO_VOL_UP"), (kVK_VolumeDown, "KC_AUDIO_VOL_DOWN"),
        (kVK_Control, "KC_LEFT_CTRL"), (kVK_Shift, "KC_LEFT_SHIFT"), (kVK_Option, "KC_LEFT_ALT"),
        (kVK_Command, "KC_LEFT_GUI"), (kVK_RightControl, "KC_RIGHT_CTRL"), (kVK_RightShift, "KC_RIGHT_SHIFT"),
        (kVK_RightOption, "KC_RIGHT_ALT"), (kVK_RightCommand, "KC_RIGHT_GUI"),
    ]

    private func usage(_ virtualKey: Int) -> UInt8? {
        MacKeyMapping.hidUsage(forVirtualKey: UInt16(virtualKey))
    }

    private func expectedUsage(_ name: String) throws -> UInt8 {
        UInt8(try qmk.evaluate(name))
    }

    func testLettersDigitsAndFunctionKeys() throws {
        for (key, letter) in zip(Self.letters, "ABCDEFGHIJKLMNOPQRSTUVWXYZ") {
            XCTAssertEqual(usage(key), try expectedUsage("KC_\(letter)"), "\(letter)")
        }
        for (key, digit) in zip(Self.digits, "1234567890") {
            XCTAssertEqual(usage(key), try expectedUsage("KC_\(digit)"), "\(digit)")
        }
        for (index, key) in Self.functionKeys.enumerated() {
            XCTAssertEqual(usage(key), try expectedUsage("KC_F\(index + 1)"), "F\(index + 1)")
        }
        for (key, digit) in zip(Self.keypadDigits, "1234567890") {
            XCTAssertEqual(usage(key), try expectedUsage("KC_KP_\(digit)"), "keypad \(digit)")
        }
    }

    func testOtherKeys() throws {
        for (key, name) in Self.named {
            XCTAssertEqual(usage(key), try expectedUsage(name), name)
        }
    }

    /// Different physical keys must not record as the same keycode, and every mapped keycode is a
    /// basic or modifier keycode from keycodes.h.
    func testMappingIsOneToOneOntoQMKKeycodes() {
        let defined = Set(QMKBasicKeycodes.values.values)
        var seen: [UInt8: Int] = [:]
        for virtualKey in 0..<128 {
            guard let usage = usage(virtualKey) else { continue }
            XCTAssertTrue(defined.contains(UInt16(usage)), String(format: "kVK 0x%02X → 0x%02X", virtualKey, usage))
            if let other = seen.updateValue(virtualKey, forKey: usage) {
                XCTFail(String(format: "kVK 0x%02X and 0x%02X both map to 0x%02X", other, virtualKey, usage))
            }
        }
    }

    func testUnmappedKeys() {
        XCTAssertNil(usage(kVK_Function))
        XCTAssertNil(usage(0x7F))
        XCTAssertNil(usage(0xFFFF))
    }

    func testModifierKeys() throws {
        let expected = try ["KC_LEFT_CTRL", "KC_LEFT_SHIFT", "KC_LEFT_ALT", "KC_LEFT_GUI",
                            "KC_RIGHT_CTRL", "KC_RIGHT_SHIFT", "KC_RIGHT_ALT", "KC_RIGHT_GUI"].map(expectedUsage)
        XCTAssertEqual(MacKeyMapping.modifierUsages, Set(expected))
    }

    func testModifierFlags() {
        XCTAssertEqual(MacKeyMapping.modifiers(from: [.command]), .command)
        XCTAssertEqual(MacKeyMapping.modifiers(from: [.shift, .command]), [.shift, .command])
        XCTAssertEqual(MacKeyMapping.modifiers(from: [.control, .option, .shift, .command]),
                       [.control, .option, .shift, .command])
        XCTAssertEqual(MacKeyMapping.modifiers(from: [.capsLock, .function, .numericPad]), [])
    }
}
