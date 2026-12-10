import XCTest
@testable import Plooperator

private func trackball(_ id: UInt64, serial: String? = nil, productID: Int = 0x81DB) -> HIDDeviceInfo {
    HIDDeviceInfo(id: id, vendorID: 0x5043, productID: productID, versionNumber: 0x0100,
                  product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
                  serialNumber: serial, locationID: nil, transport: "USB")
}

/// A replugged trackball comes back under a new registry ID.
final class DeviceIdentitiesTests: XCTestCase {
    func testAReconnectKeepsTheIdentity() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1)])
        let identity = identities.identity(of: trackball(1))
        identities.update(present: [trackball(1), trackball(2, productID: 0x1234)])
        XCTAssertEqual(identities.identity(of: trackball(1)), identity)
    }

    func testAReplugKeepsTheIdentity() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1)])
        let identity = identities.identity(of: trackball(1))
        identities.update(present: [])
        identities.update(present: [trackball(2)])
        XCTAssertEqual(identities.identity(of: trackball(2)), identity)
    }

    func testUnpluggedTwinsComeBackWithNewIdentities() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1), trackball(2)])
        let before = [identities.identity(of: trackball(1)), identities.identity(of: trackball(2))]
        identities.update(present: [])
        // Either of them; without serial numbers there's no telling which.
        identities.update(present: [trackball(3)])
        XCTAssertFalse(before.contains(identities.identity(of: trackball(3))))
    }

    func testAReplugIsRecognisedWhileItsTwinStays() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1), trackball(2)])
        let identity = identities.identity(of: trackball(2))
        identities.update(present: [trackball(1)])
        identities.update(present: [trackball(1), trackball(3)])
        XCTAssertEqual(identities.identity(of: trackball(3)), identity)
    }

    func testTwinsArrivingTogetherDontTakeAnIdentity() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1)])
        let identity = identities.identity(of: trackball(1))
        identities.update(present: [])
        identities.update(present: [trackball(2), trackball(3)])
        XCTAssertNotEqual(identities.identity(of: trackball(2)), identity)
        XCTAssertNotEqual(identities.identity(of: trackball(3)), identity)
    }

    func testSerialNumbersTellTwinsApart() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1, serial: "A"), trackball(2, serial: "B")])
        let a = identities.identity(of: trackball(1, serial: "A"))
        let b = identities.identity(of: trackball(2, serial: "B"))
        identities.update(present: [])
        identities.update(present: [trackball(4, serial: "B")])
        identities.update(present: [trackball(4, serial: "B"), trackball(3, serial: "A")])
        XCTAssertEqual(identities.identity(of: trackball(4, serial: "B")), b)
        XCTAssertEqual(identities.identity(of: trackball(3, serial: "A")), a)
    }

    func testAnotherModelDoesntTakeTheIdentity() {
        var identities = DeviceIdentities()
        identities.update(present: [trackball(1)])
        let identity = identities.identity(of: trackball(1))
        identities.update(present: [])
        identities.update(present: [trackball(2, productID: 0x1234)])
        XCTAssertNotEqual(identities.identity(of: trackball(2, productID: 0x1234)), identity)
    }

    func testADeviceUpdateHasntSeenGetsAnIdentity() {
        var identities = DeviceIdentities()
        let identity = identities.identity(of: trackball(1))
        identities.update(present: [trackball(1)])
        XCTAssertEqual(identities.identity(of: trackball(1)), identity)
        XCTAssertNotEqual(identities.identity(of: trackball(2)), identity)
    }
}

/// Unsaved macro edits used to vanish whenever the session changed: a reconnect, a replug, or
/// switching to another trackball and back.
@MainActor
final class MacroDraftStoreTests: XCTestCase {
    private let stored = [Macro(steps: []), Macro(steps: [])]

    /// Loads the trackball's macros into the draft, then changes them.
    private func edit(_ draft: MacroDraft) {
        draft.sync(with: stored)
        draft.macros[0].append(MacroDraftStep(.text("hello")))
    }

    func testEachTrackballKeepsItsDraft() {
        let store = MacroDraftStore()
        let first = store.draft(for: 0, present: [0, 1])
        edit(first)
        let second = store.draft(for: 1, present: [0, 1])
        XCTAssertFalse(second === first)
        XCTAssertTrue(store.draft(for: 0, present: [0, 1]) === first)
    }

    func testEditsOfAnUnpluggedTrackballStay() {
        let store = MacroDraftStore()
        let draft = store.draft(for: 0, present: [0, 1])
        edit(draft)
        _ = store.draft(for: 1, present: [1])
        XCTAssertTrue(store.draft(for: 0, present: [0, 1]) === draft)
    }

    func testUneditedDraftsOfUnpluggedTrackballsGo() {
        let store = MacroDraftStore()
        let draft = store.draft(for: 0, present: [0, 1])
        draft.sync(with: stored)
        _ = store.draft(for: 1, present: [0, 1])
        // Trackball 0 is unplugged while the page shows trackball 1, whose draft already exists.
        _ = store.draft(for: 1, present: [1])
        XCTAssertFalse(store.draft(for: 0, present: [0, 1]) === draft)
    }

    /// The draft the page asks for stays while its trackball is away, even without edits.
    func testTheRequestedDraftStaysWhileItsTrackballIsAway() {
        let store = MacroDraftStore()
        let draft = store.draft(for: 0, present: [0])
        draft.sync(with: stored)
        XCTAssertTrue(store.draft(for: 0, present: []) === draft)
    }

    /// Text with only characters the layout has no keys for stores nothing, but it is an edit
    /// all the same, so the draft stays when its trackball is unplugged.
    func testADraftWhoseOnlyEditStoresNothingStays() {
        let store = MacroDraftStore()
        let draft = store.draft(for: 0, present: [0, 1])
        draft.sync(with: stored)
        let untypeable = MacroKeyText(text: "€", layoutID: "test", layoutName: "Test", strokes: [], untypeable: ["€"])
        draft.macros[0].append(MacroDraftStep(.keyText(untypeable)))
        XCTAssertFalse(draft.hasChanges(comparedTo: stored), "the step stores nothing")
        XCTAssertTrue(draft.hasErrors)
        _ = store.draft(for: 1, present: [0, 1])
        _ = store.draft(for: 1, present: [1])
        XCTAssertTrue(store.draft(for: 0, present: [0, 1]) === draft)
    }

    /// Edits for one of two trackballs of the same model without serial numbers stay away from
    /// the other once both have been unplugged.
    func testEditsDontGoToATwin() {
        var identities = DeviceIdentities()
        let store = MacroDraftStore()
        identities.update(present: [trackball(1), trackball(2)])
        let a = identities.identity(of: trackball(1))
        let b = identities.identity(of: trackball(2))
        let edited = store.draft(for: a, present: [a, b])
        edit(edited)

        identities.update(present: [])
        identities.update(present: [trackball(3)])
        let returned = identities.identity(of: trackball(3))
        XCTAssertFalse(store.draft(for: returned, present: [returned]) === edited)
    }

    /// What the window may say is saved on an unplugged trackball (`DisconnectNotice`): only
    /// edits the trackball doesn't hold count, not macros that changed on the trackball while
    /// the draft had no edits of its own.
    func testUnsavedEditsAreEditsTheTrackballDoesntHold() {
        XCTAssertFalse(MacroDraft().hasUnsavedEdits(comparedTo: stored), "never loaded")

        let draft = MacroDraft()
        draft.sync(with: stored)
        XCTAssertFalse(draft.hasUnsavedEdits(comparedTo: stored))
        XCTAssertFalse(draft.hasUnsavedEdits(comparedTo: [Macro(steps: [.text("bye")]), Macro()]),
                       "the macros changed while the Macros page wasn't showing, and the draft has no edits of its own")

        draft.macros[0].append(MacroDraftStep(.text("hello")))
        XCTAssertTrue(draft.hasUnsavedEdits(comparedTo: stored))
        XCTAssertFalse(draft.hasUnsavedEdits(comparedTo: [Macro(steps: [.text("hello")]), Macro()]),
                       "the trackball already holds them")

        let untypeableDraft = MacroDraft()
        untypeableDraft.sync(with: stored)
        let untypeable = MacroKeyText(text: "€", layoutID: "test", layoutName: "Test", strokes: [], untypeable: ["€"])
        untypeableDraft.macros[0].append(MacroDraftStep(.keyText(untypeable)))
        XCTAssertTrue(untypeableDraft.hasUnsavedEdits(comparedTo: stored), "it stores nothing, and it can't be saved")
    }

    /// A key another app stored that macros can't press loads as a step with an error. It is
    /// what the trackball holds, not an edit.
    func testStepsWithErrorsFromTheTrackballArentUnsavedEdits() {
        let fromAnotherApp = [Macro(steps: [.tap([], 0x03)]), Macro()]
        let draft = MacroDraft()
        draft.sync(with: fromAnotherApp)
        XCTAssertTrue(draft.hasErrors, "macros can't press key 0x03")
        XCTAssertFalse(draft.hasUnsavedEdits(comparedTo: fromAnotherApp))
        draft.macros[1].append(MacroDraftStep(.text("hello")))
        XCTAssertTrue(draft.hasUnsavedEdits(comparedTo: fromAnotherApp))
    }
}
