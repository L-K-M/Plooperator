import XCTest
@testable import Plooperator

/// The dynamic macro format, checked against QMK's `quantum/send_string/send_string.c`,
/// `send_string_keycodes.h` and `quantum/dynamic_keymap.c`.
final class MacroCodecTests: XCTestCase {
    // send_string_keycodes.h: SS_TAP(kc) "\1\1" kc, SS_DOWN(kc) "\1\2" kc, SS_UP(kc) "\1\3" kc,
    // SS_DELAY(ms) "\1\4" #ms "|".
    private static func ssTap(_ key: UInt8) -> [UInt8] { [0x01, 0x01, key] }
    private static func ssDown(_ key: UInt8) -> [UInt8] { [0x01, 0x02, key] }
    private static func ssUp(_ key: UInt8) -> [UInt8] { [0x01, 0x03, key] }
    private static func ssDelay(_ digits: String) -> [UInt8] { [0x01, 0x04] + Array(digits.utf8) + [UInt8(ascii: "|")] }

    // send_string_keycodes.h X_* values.
    private static let xA: UInt8 = 0x04, xC: UInt8 = 0x06, xZ: UInt8 = 0x1D, xEnter: UInt8 = 0x28
    private static let xLeftCtrl: UInt8 = 0xE0, xLeftShift: UInt8 = 0xE1, xLeftGUI: UInt8 = 0xE3
    private static let xRightAlt: UInt8 = 0xE6, xRightGUI: UInt8 = 0xE7, xMouseButton1: UInt8 = 0xD1

    /// The 8-bit keycodes `register_code` (quantum/action.c) acts on: IS_BASIC_KEYCODE
    /// (0x04-0xA4), IS_SYSTEM_KEYCODE (0xA5-0xA7), IS_CONSUMER_KEYCODE (0xA8-0xC2),
    /// IS_MOUSE_KEYCODE (0xCD-0xDF) and IS_MODIFIER_KEYCODE (0xE0-0xE7).
    private static let registerCodeKeys: [UInt8] = Array(0x04...0xA4) + Array(0xA5...0xA7) + Array(0xA8...0xC2)
        + Array(0xCD...0xDF) + Array(0xE0...0xE7)

    private func encode(_ steps: MacroStep...) throws -> [UInt8] {
        try MacroCodec.encode(Macro(steps: steps))
    }

    func testCodesMatchSendString() {
        XCTAssertEqual(MacroCodec.prefix, 1)     // SS_QMK_PREFIX
        XCTAssertEqual(MacroCodec.tapCode, 1)    // SS_TAP_CODE
        XCTAssertEqual(MacroCodec.downCode, 2)   // SS_DOWN_CODE
        XCTAssertEqual(MacroCodec.upCode, 3)     // SS_UP_CODE
        XCTAssertEqual(MacroCodec.delayCode, 4)  // SS_DELAY_CODE
        XCTAssertEqual(MacroCodec.delayTerminator, 0x7C)
    }

    // MARK: Encoding

    func testTextIsPlainASCII() throws {
        XCTAssertEqual(try encode(.text("Hi!")), [0x48, 0x69, 0x21])
        XCTAssertEqual(try encode(.text("a b~")), [0x61, 0x20, 0x62, 0x7E])
    }

    /// `ascii_to_keycode_lut` maps LF (not CR) to KC_ENT, so line breaks are stored as LF.
    func testLineBreaksAreStoredAsLineFeed() throws {
        XCTAssertEqual(try encode(.text("a\r\nb\rc\n")), [0x61, 0x0A, 0x62, 0x0A, 0x63, 0x0A])
    }

    /// The control characters `ascii_to_keycode_lut` maps to keys: BS, TAB, LF, ESC and DEL.
    func testControlCharactersTheFirmwareTypes() throws {
        XCTAssertEqual(try encode(.text("\u{08}\t\n\u{1B}\u{7F}")), [0x08, 0x09, 0x0A, 0x1B, 0x7F])
    }

    func testPlainTapIsSSTap() throws {
        XCTAssertEqual(try encode(.tap([], Self.xC)), Self.ssTap(Self.xC))
        XCTAssertEqual(try encode(.tap([], Self.xMouseButton1)), Self.ssTap(Self.xMouseButton1))
    }

    /// ⌘C is `SS_LGUI(SS_TAP(X_C))` = SS_DOWN(X_LGUI) SS_TAP(X_C) SS_UP(X_LGUI).
    func testShortcutIsWrappedInItsModifier() throws {
        XCTAssertEqual(try encode(.tap(.command, Self.xC)),
                       Self.ssDown(Self.xLeftGUI) + Self.ssTap(Self.xC) + Self.ssUp(Self.xLeftGUI))
    }

    /// ⇧⌘Z is `SS_LSFT(SS_LGUI(SS_TAP(X_Z)))`: modifiers released in reverse order.
    func testTwoModifiersNestLikeSendStringMacros() throws {
        XCTAssertEqual(try encode(.tap([.shift, .command], Self.xZ)),
                       Self.ssDown(Self.xLeftShift) + Self.ssDown(Self.xLeftGUI) + Self.ssTap(Self.xZ)
                       + Self.ssUp(Self.xLeftGUI) + Self.ssUp(Self.xLeftShift))
    }

    /// Right-hand masks use the right-hand modifier keys: `SS_RALT(SS_TAP(X_A))`.
    func testRightHandModifiers() throws {
        XCTAssertEqual(try encode(.tap([.rightSide, .option], Self.xA)),
                       Self.ssDown(Self.xRightAlt) + Self.ssTap(Self.xA) + Self.ssUp(Self.xRightAlt))
    }

    func testPressAndRelease() throws {
        XCTAssertEqual(try encode(.press(Self.xLeftShift), .text("a"), .release(Self.xLeftShift)),
                       Self.ssDown(Self.xLeftShift) + [0x61] + Self.ssUp(Self.xLeftShift))
    }

    func testDelays() throws {
        XCTAssertEqual(try encode(.delay(100)), Self.ssDelay("100"))
        XCTAssertEqual(try encode(.delay(0)), Self.ssDelay("0"))
        XCTAssertEqual(try encode(.delay(99_999)), Self.ssDelay("99999"))
    }

    func testMixedSteps() throws {
        let bytes = try encode(.text("Hi"), .tap([], Self.xEnter), .delay(50), .tap(.command, Self.xC))
        XCTAssertEqual(bytes, [0x48, 0x69] + Self.ssTap(Self.xEnter) + Self.ssDelay("50")
                       + Self.ssDown(Self.xLeftGUI) + Self.ssTap(Self.xC) + Self.ssUp(Self.xLeftGUI))
    }

    /// `dynamic_keymap_macro_send` finds macro n after the n-th 0x00, so each macro ends with one.
    func testMacrosAreStoredBackToBackWithNullTerminators() throws {
        let macros = [Macro(steps: [.text("a")]), Macro(steps: [.tap([], Self.xC)]), Macro(steps: [.text("z")])]
        XCTAssertEqual(try MacroCodec.encode(macros), [0x61, 0x00] + Self.ssTap(Self.xC) + [0x00, 0x7A, 0x00])
    }

    /// Unused buffer bytes are 0x00, so trailing empty macros need no bytes at all.
    func testTrailingEmptyMacrosAreOmitted() throws {
        XCTAssertEqual(try MacroCodec.encode([Macro(steps: [.text("a")]), Macro(), Macro()]), [0x61, 0x00])
        XCTAssertEqual(try MacroCodec.encode([Macro(), Macro()]), [])
        XCTAssertEqual(try MacroCodec.encode([]), [])
    }

    func testEmptyMacrosBeforeAUsedOneKeepTheirTerminator() throws {
        XCTAssertEqual(try MacroCodec.encode([Macro(), Macro(), Macro(steps: [.text("c")])]), [0x00, 0x00, 0x63, 0x00])
    }

    /// The space macros take is what `encode(_ macros:)` stores: every macro up to the last one
    /// that isn't empty, each with its 0x00.
    func testStoredSizeCountsEachMacroWithItsEndByte() throws {
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: []), 0)
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: [0, 0, 0]), 0)
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: [3]), 4)
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: [3, 0, 0]), 4)
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: [0, 1]), 3)
        XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: [0, 0, 1]), 4)

        let lists: [[Macro]] = [
            [],
            [Macro(steps: [.text("abc")])],
            [Macro(steps: [.text("a")]), Macro(steps: [.tap([], Self.xC)]), Macro(steps: [.text("z")])],
            [Macro(), Macro(), Macro(steps: [.text("c")]), Macro()],
        ]
        for macros in lists {
            XCTAssertEqual(MacroCodec.storedSize(ofMacrosSized: try macros.map { try MacroCodec.encode($0).count }),
                           try MacroCodec.encode(macros).count, "\(macros)")
        }
    }

    /// A 0x00 inside a macro would end it early (and shift every later macro), so encode must
    /// never produce one: every key under every modifier mask, plus text and delays.
    func testEncodeNeverEmitsNullInsideAMacro() throws {
        for key in Self.registerCodeKeys {
            for maskBits in UInt8(0)...UInt8(0x1F) {
                let bytes = try encode(.tap(ModifierMask(rawValue: maskBits), key))
                XCTAssertFalse(bytes.contains(0), "tap 0x\(String(key, radix: 16)) mask 0x\(String(maskBits, radix: 16))")
            }
            XCTAssertFalse(try encode(.press(key), .release(key)).contains(0), "press and release 0x\(String(key, radix: 16))")
        }
        let printable = String((0x20...0x7E).map { Character(UnicodeScalar(UInt8($0))) })
        XCTAssertFalse(try encode(.text(printable)).contains(0))
        for ms in [0, 1, 9, 10, 100, 1_000, 99_999] {
            XCTAssertFalse(try encode(.delay(ms)).contains(0), "\(ms) ms")
        }
        XCTAssertThrowsError(try encode(.text("a\u{0}b")))
    }

    // MARK: Errors

    func testUnsupportedCharacters() {
        for text in ["é", "ü", "👍", "\u{07}", "\u{0}", "\u{0B}"] {
            XCTAssertThrowsError(try encode(.text("ok" + text))) { error in
                XCTAssertEqual(error as? MacroCodecError, .unsupportedCharacter(Character(text)))
                XCTAssertNotNil((error as? LocalizedError)?.errorDescription)
            }
        }
    }

    /// `register_code` takes an 8-bit keycode and acts only on basic, system, consumer, mouse and
    /// modifier keycodes. (MacroStep stores keys as UInt8, so 16-bit keycodes such as LGUI(KC_C)
    /// cannot even be expressed; this covers the 8-bit values the firmware ignores.)
    func testKeysTheFirmwareCannotPressAreRejected() {
        for key: UInt8 in [0x00, 0x01, 0x02, 0x03, 0xC3, 0xCC, 0xE8, 0xFF] {
            for step in [MacroStep.tap([], key), .tap(.command, key), .press(key), .release(key)] {
                XCTAssertThrowsError(try encode(step)) { error in
                    XCTAssertEqual(error as? MacroCodecError, .unsupportedKey(key))
                }
            }
        }
    }

    func testDelayOutOfRange() {
        for ms in [-1, -1_000, MacroCodec.maximumDelay + 1] {
            XCTAssertThrowsError(try encode(.delay(ms))) { error in
                XCTAssertEqual(error as? MacroCodecError, .delayOutOfRange(ms))
            }
        }
    }

    /// The characters and keys the codec accepts are exactly those the firmware handles: the
    /// non-XXXXXXX entries of `ascii_to_keycode_lut` (send_string.c), and the keycodes
    /// `register_code` acts on.
    func testAcceptedBytesMatchTheFirmware() {
        let typeable = Set<UInt8>([0x08, 0x09, 0x0A, 0x1B]).union(0x20...0x7F)
        let pressable = Set(Self.registerCodeKeys)
        for byte in UInt8.min...UInt8.max {
            let label = String(format: "0x%02X", byte)
            XCTAssertEqual(MacroCodec.isTypeable(byte), typeable.contains(byte), label)
            XCTAssertEqual(MacroCodec.isMacroKey(byte), pressable.contains(byte), label)
            XCTAssertEqual((try? encode(.tap([], byte))) != nil, pressable.contains(byte), label)
            // CR is accepted too: it is stored as LF (see testLineBreaksAreStoredAsLineFeed).
            let text = String(UnicodeScalar(byte))
            XCTAssertEqual((try? encode(.text(text))) != nil, typeable.contains(byte) || byte == 0x0D, label)
        }
    }

    // MARK: Decoding

    func testDecodeSplitsTheBufferAtNullBytes() {
        let buffer: [UInt8] = [0x61, 0x00] + Self.ssTap(Self.xC) + [0x00, 0x00, 0x7A, 0x00, 0x00, 0x00]
        XCTAssertEqual(MacroCodec.decode(buffer, count: 5), [
            Macro(steps: [.text("a")]),
            Macro(steps: [.tap([], Self.xC)]),
            Macro(),
            Macro(steps: [.text("z")]),
            Macro(),
        ])
    }

    /// Macros past the end of the buffer are empty, as `dynamic_keymap_macro_send` finds nothing.
    func testDecodeMissingMacrosAreEmpty() {
        XCTAssertEqual(MacroCodec.decode([0x61], count: 3), [Macro(steps: [.text("a")]), Macro(), Macro()])
        XCTAssertEqual(MacroCodec.decode([], count: 2), [Macro(), Macro()])
        XCTAssertEqual(MacroCodec.decode([0x61, 0x00], count: 0), [])
    }

    /// `split` finds each macro's bytes as `decode` finds its steps: after the n-th 0x00, and
    /// only the first `count` macros.
    func testSplitFindsMacrosTheWayDecodeDoes() {
        let buffer: [UInt8] = [0x61, 0x00, 0x00, 0x63, 0x64]
        XCTAssertEqual(MacroCodec.split(buffer, count: 4).map { Array($0) }, [[0x61], [], [0x63, 0x64], []])
        XCTAssertEqual(MacroCodec.split(buffer, count: 1).map { Array($0) }, [[0x61]])
        XCTAssertEqual(MacroCodec.split([], count: 2).map { Array($0) }, [[], []])
    }

    func testDecodeCommands() {
        let bytes = [0x48, 0x69] + Self.ssDown(Self.xLeftShift) + Self.ssTap(Self.xMouseButton1)
            + Self.ssDelay("250") + Self.ssUp(Self.xLeftShift) + [0x21]
        XCTAssertEqual(MacroCodec.decodeSteps(bytes), [
            .text("Hi"), .press(Self.xLeftShift), .tap([], Self.xMouseButton1), .delay(250),
            .release(Self.xLeftShift), .text("!"),
        ])
    }

    func testDecodeFoldsModifierWrappersIntoShortcuts() {
        let commandC = Self.ssDown(Self.xLeftGUI) + Self.ssTap(Self.xC) + Self.ssUp(Self.xLeftGUI)
        XCTAssertEqual(MacroCodec.decodeSteps(commandC), [.tap(.command, Self.xC)])
        let shiftCommandZ = Self.ssDown(Self.xLeftShift) + Self.ssDown(Self.xLeftGUI) + Self.ssTap(Self.xZ)
            + Self.ssUp(Self.xLeftGUI) + Self.ssUp(Self.xLeftShift)
        XCTAssertEqual(MacroCodec.decodeSteps(shiftCommandZ), [.tap([.shift, .command], Self.xZ)])
        let rightAltA = Self.ssDown(Self.xRightAlt) + Self.ssTap(Self.xA) + Self.ssUp(Self.xRightAlt)
        XCTAssertEqual(MacroCodec.decodeSteps(rightAltA), [.tap([.rightSide, .option], Self.xA)])
    }

    /// A QMK mask can't mix left and right modifiers (bit 4 applies to all of them), so left ⌃
    /// with right ⌘ can't become one shortcut step; whatever steps it becomes, they must write
    /// the same bytes back.
    func testDecodeKeepsMixedSideModifiersLossless() throws {
        let bytes = Self.ssDown(Self.xLeftCtrl) + Self.ssDown(Self.xRightGUI) + Self.ssTap(Self.xC)
            + Self.ssUp(Self.xRightGUI) + Self.ssUp(Self.xLeftCtrl)
        let steps = MacroCodec.decodeSteps(bytes)
        XCTAssertEqual(steps.first, .press(Self.xLeftCtrl))
        XCTAssertEqual(steps.last, .release(Self.xLeftCtrl))
        XCTAssertEqual(try MacroCodec.encode(Macro(steps: steps)), bytes)
    }

    /// send_string.c reads the byte after 0x01 and ignores sub-codes it doesn't know.
    func testDecodeSkipsUnknownCommandsLikeTheFirmware() {
        XCTAssertEqual(MacroCodec.decodeSteps([0x61, 0x01, 0x05, 0x62]), [.text("ab")])
    }

    /// send_string.c reads digits, then consumes whatever byte ends them ('|' normally).
    func testDecodeDelayTerminators() {
        XCTAssertEqual(MacroCodec.decodeSteps(Self.ssDelay("50")), [.delay(50)])
        XCTAssertEqual(MacroCodec.decodeSteps([0x01, 0x04, 0x35, 0x30, 0x78, 0x79]), [.delay(50), .text("y")])
        XCTAssertEqual(MacroCodec.decodeSteps([0x01, 0x04, 0x7C, 0x61]), [.delay(0), .text("a")])
    }

    // MARK: Round trips

    func testEncodeThenDecodeRoundTrips() throws {
        let macros = [
            Macro(steps: [.text("Hello, world!\n"), .delay(100), .tap(.command, 0x19)]),
            Macro(),
            Macro(steps: [.tap([.shift, .command], Self.xZ), .press(Self.xLeftShift), .tap([], Self.xMouseButton1),
                          .delay(10), .release(Self.xLeftShift)]),
            Macro(steps: [.tap([.rightSide, .control, .option], 0x4C), .delay(0), .text("\t~")]),
        ]
        let bytes = try MacroCodec.encode(macros)
        XCTAssertEqual(MacroCodec.decode(bytes + [UInt8](repeating: 0, count: 20), count: 6), macros + [Macro(), Macro()])
    }

    /// VIA's macro editor writes a chord such as {KC_LGUI,KC_C} as down, down, up, up. That isn't
    /// the folded ⌘C form, but it must survive reading and writing byte for byte.
    func testVIAChordsRoundTripByteForByte() throws {
        let viaChord = Self.ssDown(Self.xLeftGUI) + Self.ssDown(Self.xC) + Self.ssUp(Self.xC) + Self.ssUp(Self.xLeftGUI)
        let steps = MacroCodec.decodeSteps(viaChord)
        XCTAssertEqual(try MacroCodec.encode(Macro(steps: steps)), viaChord)
    }

    /// The decoder shows bytes the firmware can't type as "\xNN" text "so nothing is lost", but
    /// encoding that text writes the four characters \, x, N, N instead of the original byte. A
    /// macro written by another tool (VIA stores any character code it is given) would change
    /// the next time Plooperator saves the macros.
    func testUntypeableBytesSurviveDecodeAndEncode() throws {
        let original: [UInt8] = [0x41, 0x07, 0x42]
        let steps = MacroCodec.decodeSteps(original)
        let reencoded = try MacroCodec.encode(Macro(steps: steps))
        XCTAssertEqual(reencoded, original)
        XCTAssertEqual(steps, [.text("A"), .rawCharacter(0x07), .text("B")])
        XCTAssertThrowsError(try MacroCodec.encode(Macro(steps: [.rawCharacter(0x00)])))
        XCTAssertThrowsError(try MacroCodec.encode(Macro(steps: [.rawCharacter(MacroCodec.prefix)])))
    }

    /// A literal backslash sequence in text stays text.
    func testBackslashTextIsNotAnEscape() throws {
        XCTAssertEqual(try MacroCodec.encode(Macro(steps: [.text("\\x41")])), Array("\\x41".utf8))
    }

    /// Decoding and encoding accept the same longest wait, so long waits from other apps survive.
    func testLongWaitsRoundTrip() throws {
        let bytes = try MacroCodec.encode(Macro(steps: [.delay(MacroCodec.maximumDelay)]))
        XCTAssertEqual(MacroCodec.decodeSteps(bytes), [.delay(MacroCodec.maximumDelay)])
        XCTAssertThrowsError(try MacroCodec.encode(Macro(steps: [.delay(MacroCodec.maximumDelay + 1)])))
    }

    // MARK: Presentation

    func testSummary() {
        XCTAssertNil(MacroCodec.summary(Macro()))
        XCTAssertEqual(MacroCodec.summary(Macro(steps: [.text("Hi"), .tap(.command, Self.xC), .delay(100)])),
                       "“Hi” ⌘C wait 100 ms")
        let long = MacroCodec.summary(Macro(steps: [.text(String(repeating: "x", count: 80))]), limit: 20)
        XCTAssertEqual(long?.count, 20)
        XCTAssertEqual(long?.last, "…")
    }
}
