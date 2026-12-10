import Foundation
import IOKit
import XCTest
@testable import Plooperator

/// What happens when a session ends, and when connecting to a trackball fails.
///
/// An ended session can't write, so none of its changes may stay on an undo manager, where Undo
/// and Redo would reach a closed connection. A failed attempt to connect leaves the window
/// truthful. When no connection can be made, the trackball has gone, so the window stays as it
/// is: a working session stays, and a trackball that went away still shows as disconnected. A
/// trackball that is plugged in but can't be opened shows the failure with Try Again.
/// Sessions run on `FakeVIAFirmware`, and `AppModel` makes fake connections to fake devices, so
/// nothing reaches IOKit.
@MainActor
final class SessionLifetimeTests: XCTestCase {
    private let qmk = APlusSourceFixtures.qmk

    /// A stock A+, the same trackball plugged in again (a new registry ID, the same serial
    /// number), and another A+.
    private static let trackball = aplus(id: 0x1_0000_0A2B, serialNumber: "PA1")
    private static let replugged = aplus(id: 0x1_0000_0B3C, serialNumber: "PA1")
    private static let otherTrackball = aplus(id: 0x1_0000_0C4D, serialNumber: "PA2")

    /// What `RawHIDConnection(service:)` throws when IOKit can't make the device, as happens
    /// when it has gone while `HIDDeviceMonitor` still lists it.
    private static let goneError = HIDConnectionError.deviceUnavailable
    /// What opening a connection throws while another app holds the trackball's interface.
    private static let heldError = HIDConnectionError.openFailed(kIOReturnExclusiveAccess)
    /// How `AppModel` finds that a trackball has gone: IOKit has no service for its entry, or
    /// can't make a device from the service.
    private static let goneOutcomes: [FakeConnections.Outcome] = [.gone, .failure(goneError)]

    // MARK: Undo once a session has ended

    func testUnpluggingTakesTheSessionsChangesOffTheUndoManager() async throws {
        let (session, firmware, connection) = try await startSession()
        let undoManager = makeUndoManager()
        let textEdits = registerTextEdit(on: undoManager)
        try await changeTwoButtonsAndUndoOne(in: session, undoManager: undoManager)
        let start = await firmware.requests.count

        connection.unplug()
        await waitUntil("the session notices") { session.phase == .disconnected }

        assertOnlyTheTextEditIsLeft(on: undoManager, textEdits: textEdits, session: session)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(connection.refusedRequests, [], "no Undo or Redo tried to write")
    }

    func testClosingTakesTheSessionsChangesOffTheUndoManager() async throws {
        let (session, firmware, connection) = try await startSession()
        let undoManager = makeUndoManager()
        let textEdits = registerTextEdit(on: undoManager)
        try await changeTwoButtonsAndUndoOne(in: session, undoManager: undoManager)
        let start = await firmware.requests.count

        session.close()

        XCTAssertEqual(connection.state, .closed(.closed))
        assertOnlyTheTextEditIsLeft(on: undoManager, textEdits: textEdits, session: session)
        let sent = await requests(to: firmware, since: start)
        XCTAssertEqual(sent, [])
        XCTAssertEqual(connection.refusedRequests, [], "no Undo or Redo tried to write")
    }

    /// A change queued behind another registers its undo once its write has had its turn. When
    /// the trackball is unplugged during that write, the session has ended by then, so the change
    /// leaves nothing to undo or redo: either would reach a closed connection.
    func testAChangeCutOffByUnpluggingLeavesNoUndo() async throws {
        let (session, firmware, connection) = try await startSession()
        let undoManager = makeUndoManager()
        let first = try qmk.evaluate("KC_A")
        let second = try qmk.evaluate("KC_B")

        await firmware.holdRequests()
        // One group, open until the second change has finished: registering outside a group
        // would raise.
        undoManager.beginUndoGrouping()
        let firstChange = await launch {
            await session.assign(first, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        }
        await waitForHeldRequest(firmware)
        let secondChange = await launch {
            await session.assign(second, layer: 7, position: MatrixPosition(row: 0, column: 1), undoManager: undoManager)
        }
        await firmware.releaseHeldRequests()
        await waitForHeldRequest(firmware) // The second change's write.
        connection.unplug()
        try await firstChange.value
        try await secondChange.value
        undoManager.endUndoGrouping()
        await waitUntil("the session notices") { session.phase == .disconnected }
        XCTAssertTrue(session.changesMayBeMissing, "the second change wasn't confirmed")

        undoManager.undo()

        XCTAssertFalse(session.isBusy, "no Undo of the session's took a place in line")
        XCTAssertFalse(undoManager.canUndo)
        XCTAssertFalse(undoManager.canRedo)
        let stored = await firmware.keycode(layer: 7, row: 0, column: 1)
        XCTAssertEqual(stored, try stockKeycode(layer: 7, column: 1), "the cut-off write never reached the firmware")
    }

    /// `AppModel.connect(to:)` closes the session it replaces, which takes its changes off.
    func testSwitchingTrackballsTakesTheOldSessionsChangesOffTheUndoManager() async throws {
        let (model, connections) = makeModel(devices: [Self.trackball, Self.otherTrackball])
        connections.outcomes = [Self.trackball.id: .firmware(try .aplus()),
                                Self.otherTrackball.id: .firmware(try .aplus())]
        let old = try await connect(model, to: Self.trackball)
        let undoManager = makeUndoManager()
        try await changeTwoButtonsAndUndoOne(in: old, undoManager: undoManager)

        _ = try await connect(model, to: Self.otherTrackball)

        XCTAssertEqual(old.phase, .disconnected)
        XCTAssertFalse(undoManager.canUndo)
        XCTAssertFalse(undoManager.canRedo)
    }

    // MARK: Connecting

    /// One client at a time: the session being replaced is closed before the new connection is
    /// opened, which the new session's `start()` does.
    func testConnectingClosesTheOldSessionBeforeOpeningTheNewConnection() async throws {
        let (model, connections) = makeModel(devices: [Self.trackball, Self.otherTrackball])
        connections.outcomes = [Self.trackball.id: .firmware(try .aplus()),
                                Self.otherTrackball.id: .firmware(try .aplus())]
        _ = try await connect(model, to: Self.trackball)
        let oldConnection = try XCTUnwrap(connections.made[Self.trackball.id]?.last)

        model.connect(to: Self.otherTrackball.id)

        XCTAssertEqual(oldConnection.state, .closed(.closed))
        let newConnection = try XCTUnwrap(connections.made[Self.otherTrackball.id]?.last)
        XCTAssertEqual(newConnection.openCalls, 0, "not opened before the old session is closed")
        await waitUntil("the new session is ready") { model.session?.phase == .ready }
        XCTAssertEqual(newConnection.openCalls, 1)
        XCTAssertEqual(model.selectedDeviceID, Self.otherTrackball.id)
    }

    /// Picking another trackball that has gone, though it is still listed for a moment, leaves
    /// the working session open, selected and usable; only the alert reports the failure.
    func testATrackballThatHasGoneLeavesTheWorkingSessionAsItIs() async throws {
        for gone in Self.goneOutcomes {
            let (model, connections) = makeModel(devices: [Self.trackball, Self.otherTrackball])
            let firmware = try FakeVIAFirmware.aplus()
            connections.outcomes = [Self.trackball.id: .firmware(firmware), Self.otherTrackball.id: gone]
            let session = try await connect(model, to: Self.trackball)

            XCTAssertFalse(model.connect(to: Self.otherTrackball.id), "\(gone)")

            XCTAssertEqual(connections.attempts[Self.otherTrackball.id], 1, "\(gone)")
            try await assertStillWorking(session, in: model, connections: connections, firmware: firmware)
            XCTAssertEqual(model.alert?.title, "Couldn't Open “Ploopy A+ Trackball”", "\(gone)")
            XCTAssertEqual(model.alert?.message, Self.goneError.localizedDescription, "\(gone)")
        }
    }

    /// A replug that has gone again by the time Plooperator connects to it: the trackball really
    /// is gone, so the window still shows it as disconnected, with what of your changes is saved
    /// on it.
    func testAReplugThatHasGoneStillShowsTheTrackballAsDisconnected() async throws {
        for gone in Self.goneOutcomes {
            let (model, connections) = makeModel(devices: [Self.trackball, Self.replugged])
            connections.outcomes = [Self.trackball.id: .firmware(try .aplus()), Self.replugged.id: gone]
            let old = try await connect(model, to: Self.trackball)
            let oldConnection = try XCTUnwrap(connections.made[Self.trackball.id]?.last)

            // The session notices, and `AppModel` tries the replug.
            oldConnection.unplug()
            await waitUntil("the session notices") { old.phase == .disconnected }

            XCTAssertEqual(connections.attempts[Self.replugged.id], 1, "Plooperator tried the replug: \(gone)")
            XCTAssertTrue(model.session === old, "\(gone)")
            XCTAssertEqual(model.selectedDeviceID, Self.trackball.id, "\(gone)")
            XCTAssertEqual(model.alert?.message, Self.goneError.localizedDescription, "\(gone)")
        }
    }

    /// Without a session (when Plooperator starts, say), a trackball that has gone leaves the
    /// "no trackball" screen, with the alert.
    func testATrackballThatHasGoneLeavesTheNoTrackballScreen() async throws {
        for gone in Self.goneOutcomes {
            let (model, connections) = makeModel(devices: [Self.trackball])
            connections.outcomes = [Self.trackball.id: gone]

            XCTAssertFalse(model.connect(to: Self.trackball.id), "\(gone)")

            XCTAssertEqual(connections.attempts[Self.trackball.id], 1, "\(gone)")
            XCTAssertNil(model.session, "\(gone)")
            XCTAssertNil(model.selectedDeviceID, "\(gone)")
            XCTAssertEqual(model.alert?.message, Self.goneError.localizedDescription, "\(gone)")
        }
    }

    /// The trackball comes back while its old registry entry is still listed, but another app
    /// holds its interface. It is plugged in, so the window shows the failure with Try Again
    /// rather than the trackball as disconnected.
    func testAReplugThatCantBeOpenedShowsTheFailureWithTryAgain() async throws {
        let (model, connections) = makeModel(devices: [Self.trackball, Self.replugged])
        connections.outcomes = [Self.trackball.id: .firmware(try .aplus()),
                                Self.replugged.id: .firmware(try .aplus(), openError: Self.heldError)]
        let old = try await connect(model, to: Self.trackball)
        let oldConnection = try XCTUnwrap(connections.made[Self.trackball.id]?.last)

        // The session notices, and `AppModel` connects to the replug.
        oldConnection.unplug()

        await waitUntil("the window shows the failure") {
            model.session?.id == Self.replugged.id
                && model.session?.phase == .failed(Self.heldError.localizedDescription)
        }
        XCTAssertEqual(old.phase, .disconnected)
        XCTAssertEqual(model.selectedDeviceID, Self.replugged.id)
        XCTAssertNil(model.alert, "the window shows the failure itself")

        connections.outcomes[Self.replugged.id] = .firmware(try .aplus())
        model.reconnect() // Try Again
        await waitUntil("Try Again reads the trackball") {
            model.session?.id == Self.replugged.id && model.session?.phase == .ready
        }
    }

    /// Without a session, a trackball that is plugged in but held by another app shows the
    /// failure with Try Again, not the "no trackball" screen.
    func testATrackballThatCantBeOpenedShowsTheFailureWithTryAgain() async throws {
        let (model, connections) = makeModel(devices: [Self.trackball])
        connections.outcomes = [Self.trackball.id: .firmware(try .aplus(), openError: Self.heldError)]

        XCTAssertTrue(model.connect(to: Self.trackball.id), "the window shows the trackball")

        await waitUntil("the window shows the failure") {
            model.session?.phase == .failed(Self.heldError.localizedDescription)
        }
        XCTAssertEqual(model.session?.id, Self.trackball.id)
        XCTAssertEqual(model.selectedDeviceID, Self.trackball.id)
        XCTAssertNil(model.alert, "the window shows the failure itself")

        connections.outcomes[Self.trackball.id] = .firmware(try .aplus())
        model.reconnect() // Try Again
        await waitUntil("Try Again reads the trackball") {
            model.session?.id == Self.trackball.id && model.session?.phase == .ready
        }
    }

    /// Try Again after the trackball has gone, though it is still listed: no connection can be
    /// made, so the window shows the "no trackball" screen with the alert, not the failure again.
    func testTryAgainOnATrackballThatHasGoneShowsTheNoTrackballScreen() async throws {
        let (model, connections) = makeModel(devices: [Self.trackball])
        connections.outcomes = [Self.trackball.id: .firmware(try .aplus(), openError: Self.heldError)]
        model.connect(to: Self.trackball.id)
        await waitUntil("the window shows the failure") {
            model.session?.phase == .failed(Self.heldError.localizedDescription)
        }

        connections.outcomes[Self.trackball.id] = .failure(Self.goneError)
        model.reconnect() // Try Again

        XCTAssertEqual(connections.attempts[Self.trackball.id], 2)
        XCTAssertNil(model.session)
        XCTAssertEqual(model.alert?.message, Self.goneError.localizedDescription)
    }

    // MARK: Helpers

    private static func aplus(id: UInt64, serialNumber: String) -> HIDDeviceInfo {
        HIDDeviceInfo(id: id, vendorID: APlusSourceFixtures.vendorID, productID: APlusSourceFixtures.productID,
                      versionNumber: 0x0001, product: "Ploopy A+ Trackball", manufacturer: "Ploopy Corporation",
                      serialNumber: serialNumber, locationID: nil, transport: "USB")
    }

    /// A session on a stock A+ fake, started.
    private func startSession(
        file: StaticString = #filePath, line: UInt = #line
    ) async throws -> (DeviceSession, FakeVIAFirmware, FakeDeviceConnection) {
        let firmware = try FakeVIAFirmware.aplus()
        let connection = FakeDeviceConnection(firmware: firmware)
        let session = DeviceSession(info: Self.trackball, profile: .aplus, connection: connection)
        await session.start()
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        return (session, firmware, connection)
    }

    /// An app model that lists `devices` and makes fake connections to them.
    private func makeModel(devices: [HIDDeviceInfo]) -> (AppModel, FakeConnections) {
        let connections = FakeConnections()
        let model = AppModel(monitor: HIDDeviceMonitor(devices: devices),
                             makeConnection: { try connections.connection(to: $0) })
        return (model, connections)
    }

    /// Connects `model` to `device` and waits until the session has read the trackball.
    private func connect(_ model: AppModel, to device: HIDDeviceInfo, file: StaticString = #filePath,
                         line: UInt = #line) async throws -> DeviceSession {
        model.connect(to: device.id)
        await waitUntil("the session is ready", file: file, line: line) {
            model.session?.id == device.id && model.session?.phase == .ready
        }
        return try XCTUnwrap(model.session, file: file, line: line)
    }

    /// Checks that `session` is still the model's, selected, open and able to write.
    private func assertStillWorking(_ session: DeviceSession, in model: AppModel, connections: FakeConnections,
                                    firmware: FakeVIAFirmware, file: StaticString = #filePath,
                                    line: UInt = #line) async throws {
        XCTAssertTrue(model.session === session, "the session stays", file: file, line: line)
        XCTAssertEqual(model.selectedDeviceID, session.id, file: file, line: line)
        XCTAssertEqual(session.phase, .ready, file: file, line: line)
        XCTAssertEqual(connections.made[session.id]?.last?.state, .open, file: file, line: line)

        let changed = try qmk.evaluate("KC_A")
        await session.assign(changed, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: nil)
        XCTAssertNil(session.lastError, file: file, line: line)
        let stored = await firmware.keycode(layer: 7, row: 0, column: 0)
        XCTAssertEqual(stored, changed, "the session still writes", file: file, line: line)
    }

    /// An undo manager whose groups the test opens and closes.
    private func makeUndoManager() -> UndoManager {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        return undoManager
    }

    private func grouped<T>(_ undoManager: UndoManager, _ body: @MainActor () async throws -> T) async rethrows -> T {
        undoManager.beginUndoGrouping()
        defer { undoManager.endUndoGrouping() }
        return try await body()
    }

    /// Registers an undo action with another target, in a group of its own, as a text field
    /// does for typing.
    private func registerTextEdit(on undoManager: UndoManager) -> TextEdits {
        let textEdits = TextEdits()
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: textEdits) { textEdits in
            MainActor.assumeIsolated { textEdits.undoCount += 1 }
        }
        undoManager.setActionName("Typing")
        undoManager.endUndoGrouping()
        return textEdits
    }

    /// Changes two buttons, each in a group of its own, and undoes the second change, so that
    /// the session has an action on each stack.
    private func changeTwoButtonsAndUndoOne(in session: DeviceSession, undoManager: UndoManager,
                                            file: StaticString = #filePath, line: UInt = #line) async throws {
        let first = try qmk.evaluate("KC_A")
        let second = try qmk.evaluate("KC_B")
        await grouped(undoManager) {
            await session.assign(first, layer: 7, position: MatrixPosition(row: 0, column: 0), undoManager: undoManager)
        }
        await grouped(undoManager) {
            await session.assign(second, layer: 7, position: MatrixPosition(row: 0, column: 1), undoManager: undoManager)
        }
        let saves = session.saveCounter
        undoManager.undo()
        await waitUntil("the undo is written", file: file, line: line) {
            session.saveCounter > saves && !session.isBusy
        }
        XCTAssertEqual(undoManager.undoActionName, "Change Button", file: file, line: line)
        XCTAssertEqual(undoManager.redoActionName, "Change Button", file: file, line: line)
    }

    /// Checks that only the text edit is left: the session's Redo is gone, and Undo undoes the
    /// text edit without reaching the session. Nothing is left after that.
    private func assertOnlyTheTextEditIsLeft(on undoManager: UndoManager, textEdits: TextEdits,
                                             session: DeviceSession, file: StaticString = #filePath,
                                             line: UInt = #line) {
        XCTAssertFalse(undoManager.canRedo, "the session's Redo is gone", file: file, line: line)
        XCTAssertEqual(undoManager.undoActionName, "Typing", "the session's Undo is gone", file: file, line: line)

        undoManager.undo()

        XCTAssertEqual(textEdits.undoCount, 1, "the text edit is undone", file: file, line: line)
        XCTAssertFalse(session.isBusy, "no Undo of the session's took a place in line", file: file, line: line)
        XCTAssertFalse(undoManager.canUndo, file: file, line: line)
        XCTAssertFalse(undoManager.canRedo, file: file, line: line)
    }

    private func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                           _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !condition() {
            guard clock.now < deadline else {
                return XCTFail("Timed out waiting until \(what).", file: file, line: line)
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Waits until the fake holds a request. If none arrives, fails and lets requests through,
    /// so the test can't hang.
    private func waitForHeldRequest(_ firmware: FakeVIAFirmware, file: StaticString = #filePath,
                                    line: UInt = #line) async {
        if await firmware.waitForHeldRequest() { return }
        XCTFail("No request reached the fake.", file: file, line: line)
        await firmware.stopHoldingRequests()
    }

    /// Starts `operation` in a task and returns once the task has run as far as it can without
    /// waiting, so a session operation has taken its turn or queued for it.
    private func launch<T: Sendable>(file: StaticString = #filePath, line: UInt = #line,
                                     _ operation: @escaping @MainActor () async throws -> T) async -> Task<T, Error> {
        let started = Started()
        let task = Task { @MainActor in
            started.isSet = true
            return try await operation()
        }
        await waitUntil("the operation starts", file: file, line: line) { started.isSet }
        return task
    }

    private func requests(to firmware: FakeVIAFirmware, since count: Int) async -> [[UInt8]] {
        let requests = await firmware.requests
        return Array(requests.dropFirst(count))
    }

    private func stockKeycode(layer: Int, column: Int) throws -> UInt16 {
        try APlusSourceFixtures.stockKeymapInMatrixOrder()[layer * APlusSourceFixtures.rows * APlusSourceFixtures.columns + column]
    }
}

/// Makes `AppModel`'s connections: to a device's fake firmware, or failing the way a device does
/// that has gone away (IOKit has no service for it) or whose connection can't be made
/// (`IOHIDDeviceCreate` failed).
@MainActor
private final class FakeConnections {
    enum Outcome {
        /// A connection to this firmware, whose `open` throws `openError` if there is one.
        case firmware(FakeVIAFirmware, openError: HIDConnectionError? = nil)
        /// IOKit has no service for the device's entry: `connection(to:)` returns nil.
        case gone
        /// Making the connection throws.
        case failure(HIDConnectionError)
    }

    var outcomes: [UInt64: Outcome] = [:]
    /// The connections made, by device.
    private(set) var made: [UInt64: [FakeDeviceConnection]] = [:]
    /// How often `AppModel` asked for a connection, by device.
    private(set) var attempts: [UInt64: Int] = [:]

    func connection(to deviceID: UInt64) throws -> (any DeviceConnection)? {
        attempts[deviceID, default: 0] += 1
        switch outcomes[deviceID] {
        case .firmware(let firmware, let openError)?:
            let connection = FakeDeviceConnection(firmware: firmware, openError: openError)
            made[deviceID, default: []].append(connection)
            return connection
        case .failure(let error)?:
            throw error
        case .gone?, nil:
            return nil
        }
    }
}

/// An undo target other than a session, such as a text field.
@MainActor
private final class TextEdits {
    var undoCount = 0
}

/// Set by a task and read by the test, both on the main actor.
@MainActor
private final class Started {
    var isSet = false
}
