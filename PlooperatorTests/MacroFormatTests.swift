import XCTest
@testable import Plooperator

/// Wording shared by the macro editor's views and Settings & Info (`MacroFormat`). Expected
/// numbers use `formatted()`, as the app does, so the tests pass in any locale.
final class MacroFormatTests: XCTestCase {
    private let space = 3906.formatted()

    /// Settings & Info's Macro space row: the bytes the macros take, as the Macros page counts
    /// them, out of the space they can use.
    func testMacroSpaceSaysHowManyBytesAreUsed() {
        XCTAssertEqual(MacroFormat.space(used: 0, capacity: 3906), "0 of \(space) bytes used")
        XCTAssertEqual(MacroFormat.space(used: 4, capacity: 3906), "4 of \(space) bytes used")
        XCTAssertEqual(MacroFormat.space(used: 0, capacity: 1), "0 of 1 byte used")
    }

    /// The macro space is the whole buffer: the last macro can end on its last byte, the
    /// write-in-progress marker, and the macros then fill all of it.
    func testMacrosThatEndOnTheLastByteFillTheSpace() {
        let buffer = 3907.formatted()
        XCTAssertEqual(MacroFormat.space(used: 3907, capacity: 3907), "\(buffer) of \(buffer) bytes used")
    }

    func testUnknownUseSaysHowToReadTheMacrosAgain() {
        XCTAssertEqual(MacroFormat.space(used: nil, capacity: 3906),
                       "\(space) bytes. Plooperator couldn't read how many are used. Choose Trackball › Reload from Trackball.")
    }
}
