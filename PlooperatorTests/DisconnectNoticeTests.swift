import XCTest
@testable import Plooperator

/// What the window says while a trackball is disconnected. It used to say "Everything you
/// changed is saved on it." in every state, including after a save the unplugging cut off.
final class DisconnectNoticeTests: XCTestCase {
    private func message(read: Bool = true, busy: Bool, missing: Bool, interrupted: Bool, edits: Bool,
                         macros: Bool = true) -> String {
        DisconnectNotice(hasReadTrackball: read, isBusy: busy, changesMayBeMissing: missing,
                         macrosInterrupted: interrupted, hasUnsavedMacroEdits: edits, hasMacros: macros).message
    }

    func testEachStateSaysOnlyWhatPlooperatorKnows() {
        // An operation still finishing may be a cut-off write whose error hasn't arrived yet.
        XCTAssertEqual(message(busy: true, missing: true, interrupted: true, edits: true),
                       "Plug the trackball back in to continue.")
        XCTAssertEqual(message(busy: true, missing: false, interrupted: false, edits: false),
                       "Plug the trackball back in to continue.")

        XCTAssertEqual(message(busy: false, missing: false, interrupted: false, edits: false),
                       "Plug the trackball back in to continue. Your buttons and macros are saved on it, just as Plooperator shows them.")
        XCTAssertEqual(message(busy: false, missing: false, interrupted: false, edits: true),
                       "Plug the trackball back in to continue. Your macro changes aren't saved on it, but Plooperator still has them. Your buttons are saved on it, just as Plooperator shows them.")
        XCTAssertEqual(message(busy: false, missing: false, interrupted: true, edits: false),
                       "Plug the trackball back in to continue. Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again. Your buttons are saved on it, just as Plooperator shows them.")
        XCTAssertEqual(message(busy: false, missing: false, interrupted: true, edits: true),
                       "Plug the trackball back in to continue. Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again. Plooperator still has your macro changes. Your buttons are saved on it, just as Plooperator shows them.")

        // An unconfirmed change suppresses the interrupted-save sentence: a cut-off macro write
        // may have set or cleared the write-in-progress marker since the last read.
        XCTAssertEqual(message(busy: false, missing: true, interrupted: false, edits: false),
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it.")
        XCTAssertEqual(message(busy: false, missing: true, interrupted: true, edits: false),
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it.")
        XCTAssertEqual(message(busy: false, missing: true, interrupted: false, edits: true),
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it. Plooperator still has your macro changes.")
        XCTAssertEqual(message(busy: false, missing: true, interrupted: true, edits: true),
                       "Plug the trackball back in to continue. The trackball didn't confirm all your changes, so some may not be saved on it. Plooperator still has your macro changes.")
    }

    /// Before its first read has finished, Plooperator shows little of what the trackball holds.
    func testNothingIsClaimedForATrackballNeverReadCompletely() {
        XCTAssertEqual(message(read: false, busy: true, missing: true, interrupted: true, edits: true),
                       "Plug the trackball back in to continue.")
        // Not busy, so only the unfinished first read keeps the notice from saying more.
        XCTAssertEqual(message(read: false, busy: false, missing: true, interrupted: true, edits: true),
                       "Plug the trackball back in to continue.")
        XCTAssertEqual(message(read: false, busy: false, missing: false, interrupted: false, edits: false, macros: false),
                       "Plug the trackball back in to continue.")
    }

    /// Firmware without macros has none to be saved.
    func testFirmwareWithoutMacrosGetsNoClaimAboutMacros() {
        XCTAssertEqual(message(busy: false, missing: false, interrupted: false, edits: false, macros: false),
                       "Plug the trackball back in to continue. Your buttons are saved on it, just as Plooperator shows them.")
    }
}
