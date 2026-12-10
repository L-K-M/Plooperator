import Foundation
import Observation

/// What a session needs from its connection: VIA exchanges, plus opening and closing it.
/// `RawHIDConnection` is the real one; tests use a fake firmware.
protocol DeviceConnection: VIATransport {
    /// Opens the connection. `onDisconnect` runs when the device goes away.
    func open(onDisconnect: @escaping @Sendable () -> Void) throws
    func close()
}

extension RawHIDConnection: DeviceConnection {}

/// A live connection to one device: its VIA state, the keymap and macro buffer as last read
/// from the device, and the operations that change them.
///
/// Every write goes to the device first and updates local state only once the device has
/// acknowledged it, so what the UI shows is what the trackball has stored.
@MainActor
@Observable
final class DeviceSession: Identifiable {
    enum Phase: Equatable {
        case connecting
        case ready
        case failed(String)
        case disconnected
    }

    /// What the operation that has the turn does with the trackball (`perform`), for the status.
    private enum Activity {
        /// `reload()`: reads everything again and writes nothing.
        case reading
        /// `identify()`, Blink Lights: asks the trackball to toggle its lights. It changes no
        /// buttons or macros, so it isn't a save.
        case blinkingLights
        /// Writes buttons or macros: a change, a restore, a reset, mirroring, or the write of an
        /// Undo or Redo.
        case saving
    }

    nonisolated let id: UInt64
    let info: HIDDeviceInfo
    let profile: DeviceProfile

    private(set) var phase: Phase = .connecting
    /// Whether `start()` read everything from the trackball. Until then the keymap and macros
    /// show little of what it holds, and a session whose first read was cut short can still end
    /// up `.disconnected`: `handleDisconnect()` may run after `start()` set `.failed`.
    private(set) var hasReadTrackball = false
    private(set) var protocolVersion: UInt16 = 0
    private(set) var keycodesVersion: UInt32?
    private(set) var layerCount = 0
    /// Keycodes in matrix order: layer-major, then row, then column.
    private(set) var keymap: [UInt16] = []
    private(set) var macroCount = 0
    private(set) var macroBufferSize = 0
    private(set) var macroBuffer: [UInt8] = []
    private(set) var lastError: String?
    /// Set when a change didn't get the trackball's confirmation because it wasn't connected: the
    /// change was being written when the trackball went away, was waiting for its turn, or was
    /// started afterwards (an Undo, say). The trackball may hold all of it, part of it or none.
    /// Never cleared: a disconnected or failed session doesn't connect again (`AppModel.connect`
    /// makes a new one, which reads everything).
    private(set) var writeWasCutOff = false
    /// Bumped after each successful write so views can show a "Saved" confirmation.
    private(set) var saveCounter = 0
    /// Operations started and not yet finished, including those waiting for their turn, and the
    /// writes of Undo and Redo from the moment they are chosen (`startInLine`).
    private var activeOperations = 0
    var isBusy: Bool { activeOperations > 0 }

    /// What the operation that has the turn does; nil while no place in line has the turn, which
    /// is exactly while nothing is busy. Set when a place gets the turn (`takePlace`, `leave`),
    /// not when its operation starts, so an Undo's or Redo's write counts from the moment it is
    /// chosen, and the status doesn't pass through "Connected" between two queued operations.
    private var activity: Activity?

    /// The sidebar's status line. While operations wait for their turn, it names the one that
    /// has it.
    var statusText: String {
        switch phase {
        case .connecting: return "Connecting…"
        case .failed: return "Error"
        case .disconnected: return "Disconnected"
        case .ready: break
        }
        switch activity {
        case .reading?: return "Reading…"
        case .blinkingLights?: return "Asking it to blink…"
        case .saving?: return "Saving…"
        case nil: return "Connected"
        }
    }

    /// Whether an operation started now gets its turn at once: the trackball is connected and
    /// nothing else is running or queued. What the operation reads now is then what its turn
    /// finds, so it registers its undo before it writes, and an Undo chosen while it is still
    /// writing is queued behind it. The app starts changes only then, since its controls wait
    /// while the trackball is busy.
    ///
    /// An operation queued behind others reads the device state in its turn and registers its
    /// undo afterwards, unless an Undo or Redo was taken meanwhile (`undoSteps`): registering
    /// then would clear the redo stack, and the undo's own write, queued behind the operation,
    /// would change what it recorded.
    var startsAtOnce: Bool { !isBusy && (phase == .ready || phase == .connecting) }

    /// The Undo and Redo steps taken so far on this session's changes; see `startsAtOnce`.
    @ObservationIgnored private(set) var undoSteps = 0

    @ObservationIgnored private let connection: any DeviceConnection
    @ObservationIgnored private let client: VIAClient
    @ObservationIgnored var onDisconnect: (() -> Void)?
    /// Places waiting for their turn, in the order they were taken.
    @ObservationIgnored private var line: [Place] = []
    @ObservationIgnored private var cachedLayerWarnings: (keymap: [UInt16], warnings: [LayerAnalysis.Warning])?
    @ObservationIgnored private var cachedReachableKeycodes: (keymap: [UInt16], start: Set<Int>, keycodes: [ReachableKeycode])?
    /// Set when a write failed and reading the device back failed too, so `keymap` or
    /// `macroBuffer` may not match the device. Writes then skip nothing, and a reload clears them.
    /// Observed, unlike the caches: views show them (`changesMayBeMissing`, `macroSpaceUsed`).
    private(set) var keymapMayBeStale = false
    private(set) var macrosMayBeStale = false

    /// Lowest VIA protocol whose keycodes this app understands (QMK keycodes 0.0.x). Protocol 11
    /// numbers macros from 0x7702 and keyboard keycodes from 0x7F00 (VIA's `key-to-byte/v11.ts`),
    /// so Plooperator would write the wrong macro and custom keycodes there.
    nonisolated static let minimumProtocolVersion: UInt16 = 0x000C

    init(info: HIDDeviceInfo, profile: DeviceProfile, connection: any DeviceConnection) {
        self.id = info.id
        self.info = info
        self.profile = profile
        self.connection = connection
        self.client = VIAClient(connection: connection)
    }

    // MARK: Loading

    func start() async {
        phase = .connecting
        do {
            try connection.open { [weak self] in
                Task { @MainActor in self?.handleDisconnect() }
            }
            try await load()
            hasReadTrackball = true
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
            connection.close()
            endUndo()
        }
    }

    func close() {
        connection.close()
        if phase != .disconnected { phase = .disconnected }
        endUndo()
    }

    private func handleDisconnect() {
        phase = .disconnected
        endUndo()
        onDisconnect?()
    }

    /// Whether the session has ended: it was closed, its trackball went away, or the first read
    /// failed. An ended session writes nothing and doesn't connect again; `AppModel.connect`
    /// makes a new one, which reads everything.
    var hasEnded: Bool {
        switch phase {
        case .connecting, .ready: false
        case .failed, .disconnected: true
        }
    }

    private func load() async throws {
        protocolVersion = try await client.protocolVersion()
        guard protocolVersion >= Self.minimumProtocolVersion else {
            throw SessionError.unsupportedProtocol(protocolVersion)
        }
        keycodesVersion = try? await client.keyboardValue32(.keycodesVersion)
        layerCount = try await client.layerCount()
        guard layerCount > 0, layerCount <= 32 else { throw SessionError.implausible("layer count \(layerCount)") }
        keymap = try await client.readKeymap(keyCount: layerCount * profile.keyCount)
        do {
            macroCount = try await client.macroCount()
            macroBufferSize = try await client.macroBufferSize()
            macroBuffer = macroCount > 0 ? try await client.readMacroBuffer(size: macroBufferSize) : []
        } catch VIAError.unhandled {
            macroCount = 0
            macroBufferSize = 0
            macroBuffer = []
        }
        keymapMayBeStale = false
        macrosMayBeStale = false
    }

    /// Re-reads everything from the device.
    func reload() async {
        await perform(.reading) {
            try await self.load()
        }
    }

    // MARK: Keymap

    func index(layer: Int, position: MatrixPosition) -> Int {
        (layer * profile.rows + position.row) * profile.columns + position.column
    }

    func keycode(layer: Int, position: MatrixPosition) -> UInt16? {
        let i = index(layer: layer, position: position)
        return keymap.indices.contains(i) ? keymap[i] : nil
    }

    /// The action that pressing the button triggers while `layer` is on above the base layer: a
    /// transparent key shows the base layer's action, and `fromLayer` says where it came from.
    func effectiveKeycode(layer: Int, position: MatrixPosition) -> (keycode: UInt16, fromLayer: Int)? {
        // A transparent key falls through to the next lower layer that is *on*. Layers in
        // between are usually off (the Control layer, say), so assume only the base layer is
        // under this one, which is what happens when a button switches this layer on from there.
        guard let own = keycode(layer: layer, position: position) else { return nil }
        if own != 0x0001 || layer == 0 { return (own, layer) }
        guard let base = keycode(layer: 0, position: position) else { return nil }
        return (base == 0x0001 ? 0x0000 : base, 0)
    }

    /// Layers the current keymap can't reach or can't leave. The search behind it can take a
    /// noticeable moment for keymaps with many layer keys, so it runs once per keymap rather than
    /// on every redraw.
    var layerWarnings: [LayerAnalysis.Warning] {
        if let cached = cachedLayerWarnings, cached.keymap == keymap { return cached.warnings }
        let warnings = LayerAnalysis(keymap: keymap, layerCount: layerCount, keyCount: profile.keyCount,
                                     startStates: profile.startStates, customLayerKeys: profile.layerKeys).warnings
        cachedLayerWarnings = (keymap, warnings)
        return warnings
    }

    /// What each button sends in `mode`, before and after layer changes
    /// (`LayerKeymap.reachableKeycodes`). Only the matrix positions the profile has a button at
    /// are pressed, so a layer key at a position without one turns no layer on. The profile's
    /// mode keys (`layerKeys`, the A+ Toggle Left-Handed Mode) aren't followed: they switch to
    /// another mode, and the Test Buttons page names buttons for the mode chosen there. Kept
    /// until the keymap or the mode changes, because the search can take a noticeable moment.
    func reachableKeycodes(in mode: StartState) -> [ReachableKeycode] {
        if let cached = cachedReachableKeycodes, cached.keymap == keymap, cached.start == mode.layers {
            return cached.keycodes
        }
        let buttons = profile.buttons.map { index(layer: 0, position: $0.position) }
        let keys = LayerKeymap(keymap: keymap, keyCount: profile.keyCount, layerCount: layerCount,
                               customLayerKeys: [:], pressing: buttons)
        let keycodes = keys.reachableKeycodes(from: LayerState(startingWith: mode.layers))
        cachedReachableKeycodes = (keymap, mode.layers, keycodes)
        return keycodes
    }

    /// Writes one keycode and registers the inverse with `undoManager` (see `startsAtOnce` for
    /// when). A keycode the button already has is written only while the local keymap may be out
    /// of date. A write that fails keeps its undo: the device may have stored the keycode, with
    /// only the reply lost.
    func assign(_ keycode: UInt16, layer: Int, position: MatrixPosition, undoManager: UndoManager?,
                actionName: String = "Change Button") async {
        func addUndo(restoring previous: UInt16) {
            registerUndo(with: undoManager, actionName: actionName, restoring: previous, reapplying: keycode) { session, value in
                await session.replaceKeycode(with: value, layer: layer, position: position)
            }
        }
        if startsAtOnce {
            let current = keymapMayBeStale ? nil : self.keycode(layer: layer, position: position)
            guard current != keycode else { return }
            if let current { addUndo(restoring: current) }
            await replaceKeycode(with: keycode, layer: layer, position: position)
            return
        }
        let steps = undoSteps
        guard let previous = await replaceKeycode(with: keycode, layer: layer, position: position).previous,
              previous != keycode, undoSteps == steps else { return }
        addUndo(restoring: previous)
    }

    /// Writes one keycode and updates the local keymap once the device has acknowledged it.
    ///
    /// `previous` is the keycode the key had when the write's turn came (another write may have
    /// been queued before it); nil if the write never got its turn or the local keymap may be
    /// out of date. It is returned when the write fails too: the device may have stored the
    /// keycode, with only the reply lost.
    @discardableResult
    private func replaceKeycode(with keycode: UInt16, layer: Int,
                                position: MatrixPosition) async -> (succeeded: Bool, previous: UInt16?) {
        let index = index(layer: layer, position: position)
        guard keymap.indices.contains(index) else { return (false, nil) }
        var previous: UInt16?
        let succeeded = await perform(readingBack: [.keymap]) {
            guard self.keymap.indices.contains(index) else { throw SessionError.implausible("button position") }
            previous = self.keymapMayBeStale ? nil : self.keymap[index]
            guard previous != keycode else { return }
            try await self.client.setKeycode(keycode, layer: layer, row: position.row, column: position.column)
            self.keymap[index] = keycode
        }
        return (succeeded, previous)
    }

    /// Writes a whole keymap (e.g. from a backup), only touching keys that differ.
    func applyKeymap(_ values: [UInt16]) async -> Bool {
        guard values.count == keymap.count else {
            lastError = SessionError.mismatchedBackup.localizedDescription
            return false
        }
        return await perform(readingBack: [.keymap]) {
            try await self.storeKeymap(values)
        }
    }

    /// Writes the keys of `values` that differ from the local keymap, or every key while that may
    /// be out of date. Runs only inside a turn (`perform`).
    private func storeKeymap(_ values: [UInt16]) async throws {
        guard values.count == keymap.count else { throw SessionError.mismatchedBackup }
        let writeAll = keymapMayBeStale
        for (i, value) in values.enumerated() where writeAll || keymap[i] != value {
            let layer = i / profile.keyCount
            let rest = i % profile.keyCount
            try await client.setKeycode(value, layer: layer, row: rest / profile.columns, column: rest % profile.columns)
            keymap[i] = value
        }
        keymapMayBeStale = false
    }

    /// Writes one layer's keys in a single turn: those that differ from the local keymap, or all
    /// of them while that may be out of date.
    ///
    /// `plan` runs when the turn comes, so it sees what the operations queued before this one
    /// left, and returns the layer's keycodes in matrix order; nil writes nothing. An error it
    /// throws fails the write, which then reads the keymap back like any failed write.
    func writeLayer(_ layer: Int, _ plan: @MainActor () throws -> [UInt16]?) async -> Bool {
        await perform(readingBack: [.keymap]) {
            guard let values = try plan() else { return }
            try await self.storeLayer(values, layer: layer)
        }
    }

    /// Runs only inside a turn (`perform`).
    private func storeLayer(_ values: [UInt16], layer: Int) async throws {
        let start = layer * profile.keyCount
        guard layer >= 0, values.count == profile.keyCount, start + values.count <= keymap.count else {
            throw SessionError.implausible("layer \(layer)")
        }
        let writeAll = keymapMayBeStale
        for (key, value) in values.enumerated() where writeAll || keymap[start + key] != value {
            try await client.setKeycode(value, layer: layer, row: key / profile.columns, column: key % profile.columns)
            keymap[start + key] = value
        }
    }

    /// Restores the firmware's built-in keymap (macros are kept).
    ///
    /// `previous` is the keymap from right before the reset, as its turn found it (a write queued
    /// before it may have changed a button); nil if the reset never got its turn or the local
    /// keymap may be out of date. Unlike a key write's, it is returned when the reset fails too:
    /// the device may have reset anyway, with only the reply lost.
    @discardableResult
    func resetKeymap() async -> (succeeded: Bool, previous: [UInt16]?) {
        var previous: [UInt16]?
        let succeeded = await perform(readingBack: [.keymap]) {
            previous = self.keymapMayBeStale ? nil : self.keymap
            try await self.client.resetKeymap()
            self.keymap = try await self.client.readKeymap(keyCount: self.layerCount * self.profile.keyCount)
            self.keymapMayBeStale = false
        }
        return (succeeded, previous)
    }

    // MARK: Macros

    /// The macros as stored on the device (`macroCount` of them), found in `bytesBeforeMarker`.
    var macros: [Macro] { MacroCodec.decode(bytesBeforeMarker, count: macroCount) }

    /// The macro buffer without its last byte, the write-in-progress marker: where macros are
    /// found. Cleared, the marker can only end the last macro, as the end of these bytes does
    /// too; set, it is no character of one.
    private var bytesBeforeMarker: [UInt8] { Array(macroBuffer.prefix(max(0, macroBufferSize - 1))) }

    /// The bytes the macros can take on the trackball, as the Macros page and Settings & Info
    /// show them next to `macroSpaceUsed`, and as saving checks them: the whole buffer. The
    /// last macro's end byte can be its last byte, the write-in-progress marker, as VIA's client
    /// allows: QMK plays the macros while that byte is 0x00 (`dynamic_keymap_macro_send`).
    var macroSpace: Int { macroBufferSize }

    /// Describes keycodes for this device, including macro summaries.
    var describer: KeyDescriber {
        var summaries: [Int: String] = [:]
        for (index, macro) in macros.enumerated() {
            if let summary = MacroCodec.summary(macro) { summaries[index] = summary }
        }
        return KeyDescriber(profile: profile, macroSummaries: summaries, layout: KeyboardLayoutMonitor.shared.layout)
    }

    /// Encodes and stores all macros, registering the inverse with `undoManager` (see
    /// `startsAtOnce` for when). There is no undo while the macros as read aren't a state to go
    /// back to (`macrosAreUncertain`). A write that fails keeps its undo, as a key write does.
    func writeMacros(_ newMacros: [Macro], undoManager: UndoManager? = nil, actionName: String = "Edit Macros") async -> Bool {
        let encoded: [UInt8]
        do {
            encoded = try MacroCodec.encode(newMacros)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        if let refusal = macroBufferRefusal(of: encoded) {
            lastError = refusal.localizedDescription
            return false
        }
        func addUndo(restoring previous: [UInt8]) {
            guard previous != Array(encoded.prefix(Self.usedLength(of: encoded))) else { return }
            registerUndo(with: undoManager, actionName: actionName, restoring: previous, reapplying: encoded) { session, bytes in
                _ = await session.writeMacroBuffer(bytes)
            }
        }
        if startsAtOnce {
            if !macrosAreUncertain { addUndo(restoring: usedMacroBytes) }
            return await writeMacroBuffer(encoded)
        }
        let steps = undoSteps
        let result = await replaceMacroBuffer(with: encoded)
        if let previous = result.previous, undoSteps == steps { addUndo(restoring: previous) }
        return result.succeeded
    }

    /// Writes raw macro bytes; see `replaceMacroBuffer(with:)`.
    func writeMacroBuffer(_ bytes: [UInt8]) async -> Bool {
        await replaceMacroBuffer(with: bytes).succeeded
    }

    /// Writes raw macro bytes in a turn of their own; see `storeMacros(_:)`.
    ///
    /// `previous` holds the used bytes from right before, as the write's turn found them; nil if
    /// the write never got its turn or those bytes aren't a state to go back to
    /// (`macrosAreUncertain`). It is returned when the write fails too, as a key write's is.
    private func replaceMacroBuffer(with bytes: [UInt8]) async -> (succeeded: Bool, previous: [UInt8]?) {
        if let refusal = macroBufferRefusal(of: bytes) {
            lastError = refusal.localizedDescription
            return (false, nil)
        }
        var previous: [UInt8]?
        let succeeded = await perform(readingBack: [.macros]) {
            previous = self.macrosAreUncertain ? nil : self.usedMacroBytes
            try await self.storeMacros(bytes)
        }
        return (succeeded, previous)
    }

    /// Why `bytes` can't go into the macro buffer, if they can't: they take more than the macro
    /// space, counted as the Macros page counts macros (`MacroCodec.storedSize(of:)`), with the
    /// last macro's end byte, since playback stops only at a zero byte. That end byte can be the
    /// buffer's last byte, because clearing the write-in-progress marker writes it
    /// (`storeMacros(_:)`).
    private func macroBufferRefusal(of bytes: [UInt8]) -> SessionError? {
        guard macroBufferSize > 1 else { return .macrosNotSupported }
        let size = MacroCodec.storedSize(of: bytes)
        guard size <= macroSpace else { return .macrosTooLong(size, macroSpace) }
        return nil
    }

    /// Writes raw macro bytes the way VIA does (`dynamic_keymap.h`): the last byte of the buffer
    /// is set to 0xFF first, which stops macros from running mid-write, and back to 0x00 last.
    /// Bytes that older, longer macros used are zeroed so they can't resurface. Runs only inside
    /// a turn (`perform`).
    ///
    /// Only the marker writes touch the last byte. When the last macro's end byte falls on it,
    /// clearing the marker writes that byte, so a write cut off before then leaves the marker
    /// set rather than macros without an end.
    private func storeMacros(_ bytes: [UInt8]) async throws {
        if let refusal = macroBufferRefusal(of: bytes) { throw refusal }
        let marker = macroBufferSize - 1
        // From the marker on, `bytes` holds only zeros (checked above): the end byte that
        // clearing the marker writes, and none the buffer has room for.
        let content = Array(bytes.prefix(marker))
        let used = min(Self.usedLength(of: macroBuffer), marker)
        let previous = macrosAreUncertain ? nil : Array(macroBuffer.prefix(used))
        let cleared = macrosMayBeStale ? marker : used
        let data = content + Array(repeating: 0, count: max(0, cleared - content.count))
        do {
            try await client.writeMacroBuffer([0xFF], at: marker)
            try await client.writeMacroBuffer(data)
            try await client.writeMacroBuffer([0x00], at: marker)
        } catch {
            await putBackMacros(previous, over: data.count, marker: marker)
            throw error
        }
        macroBuffer = try await client.readMacroBuffer(size: macroBufferSize)
        macrosMayBeStale = false
    }

    /// After a macro write failed partway, writes the macros from before back and lets the
    /// firmware play macros again. If those bytes aren't known or can't be written, the
    /// write-in-progress marker stays set: the firmware then plays no macro at all rather than a
    /// half-written one, until the macros are saved again.
    ///
    /// The marker is set again first. The failed write may already have cleared it (the request
    /// arrived but its reply was lost), and a put-back that stops partway must not leave a mix
    /// of old and new bytes for the firmware to play.
    private func putBackMacros(_ original: [UInt8]?, over length: Int, marker: Int) async {
        guard let original else { return }
        let bytes = original + Array(repeating: 0, count: max(0, length - original.count))
        do {
            try await client.writeMacroBuffer([0xFF], at: marker)
            try await client.writeMacroBuffer(bytes)
            try await client.writeMacroBuffer([0x00], at: marker)
        } catch {
            // The read-back that follows shows what the device holds now.
        }
    }

    /// Whether the last byte of the macro buffer is set: a macro write didn't finish (here or in
    /// another app), and the firmware plays no macro until the macros are saved again
    /// (`dynamic_keymap_macro_send` in QMK's `dynamic_keymap.c`).
    var macroWriteWasInterrupted: Bool {
        macroBufferSize > 0 && macroBuffer.count == macroBufferSize && macroBuffer.last != 0
    }

    /// Whether the macros as last read aren't a state to go back to: a failed write may have
    /// left the local copy out of date (`macrosMayBeStale`), or an interrupted save may have
    /// left them half-written (`macroWriteWasInterrupted`). Undo then has nothing to put back,
    /// and macro writes don't skip bytes that look unchanged.
    var macrosAreUncertain: Bool { macrosMayBeStale || macroWriteWasInterrupted }

    /// Whether the trackball may lack a change Plooperator was asked to make, so nothing may claim
    /// that everything is saved on it (`DisconnectNotice`): one was cut off by a disconnect
    /// (`writeWasCutOff`), or a write failed and reading the trackball back failed too.
    var changesMayBeMissing: Bool { writeWasCutOff || keymapMayBeStale || macrosMayBeStale }

    /// Length of the buffer up to and including its last non-zero byte.
    static func usedLength(of buffer: [UInt8]) -> Int {
        (buffer.lastIndex { $0 != 0 } ?? -1) + 1
    }

    /// The used part of the macro buffer, without the write-in-progress marker: what a backup
    /// holds, and what `writeMacroBuffer(_:)` takes. It leaves out the last macro's end byte;
    /// for the space the macros take, see `macroSpaceUsed`.
    var usedMacroBytes: [UInt8] {
        Backup.usedMacroBytes(macroBuffer, bufferSize: macroBufferSize)
    }

    /// The bytes the macros take in the macro space, counted as the Macros page counts its draft
    /// (`MacroCodec.storedSize(ofMacrosSized:)`): every macro up to the last one that isn't
    /// empty, each with the 0x00 that ends it. It counts the last macro's end byte, which
    /// `usedMacroBytes` (what a backup keeps) leaves out, and ignores bytes after the firmware's
    /// last macro, which `usedMacroBytes` keeps.
    ///
    /// Nil while the macros as last read may not match the trackball (`macrosMayBeStale`). It is
    /// at most `macroSpace`, the whole buffer: the last macro can end on its last byte.
    var macroSpaceUsed: Int? {
        guard !macrosMayBeStale else { return nil }
        return MacroCodec.storedSize(ofMacrosSized: MacroCodec.split(bytesBeforeMarker, count: macroCount).map(\.count))
    }

    /// Whether the trackball may hold macros, for Settings & Info's Reset section. While the
    /// macros as last read may not match the trackball (`macrosMayBeStale`), a failed save may
    /// have stored some of its bytes even though the copy shows none.
    var mayHoldMacros: Bool { macrosMayBeStale || !usedMacroBytes.isEmpty }

    /// Deletes all macros.
    ///
    /// `previous` holds the used macro bytes from right before, as the reset's turn found them;
    /// nil if the reset never got its turn or those bytes aren't a state to go back to
    /// (`macrosAreUncertain`). It is returned when the reset fails too: the device may have
    /// cleared the macros anyway, with only the reply lost.
    @discardableResult
    func resetMacros() async -> (succeeded: Bool, previous: [UInt8]?) {
        var previous: [UInt8]?
        let succeeded = await perform(readingBack: [.macros]) {
            previous = self.macrosAreUncertain ? nil : self.usedMacroBytes
            try await self.client.resetMacros()
            self.macroBuffer = try await self.client.readMacroBuffer(size: self.macroBufferSize)
            self.macrosMayBeStale = false
        }
        return (succeeded, previous)
    }

    // MARK: Buttons and macros together

    /// Buttons and macros to write in one turn; parts that are nil are left alone.
    struct Configuration: Equatable, Sendable {
        var keymap: [UInt16]?
        var macros: [UInt8]?
    }

    /// Writes buttons and macros in a single turn, so no other operation runs between the two.
    ///
    /// `plan` runs when the turn comes, so it sees what the operations queued before this one
    /// left, and returns what to write; nil writes nothing. Keys that already match are skipped
    /// unless the local keymap may be out of date; the macros are always written.
    func writeConfiguration(_ plan: @MainActor () -> Configuration?) async -> Bool {
        await perform(readingBack: [.keymap, .macros]) {
            guard let configuration = plan() else { return }
            if let values = configuration.keymap { try await self.storeKeymap(values) }
            if let bytes = configuration.macros { try await self.storeMacros(bytes) }
        }
    }

    // MARK: Identify

    /// Blinks the trackball's lights three times (VIA's "device indication"), so people can see
    /// which device they are configuring. Each request toggles the lights (QMK stores the new
    /// state only for a backlight, not for RGB or LED lighting), and an even number of them
    /// leaves the lights as they were.
    func identify() async {
        await perform(.blinkingLights) {
            for step in 0..<6 {
                try await self.client.setKeyboardValue(.deviceIndication, arguments: [UInt8(step)])
                try await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    // MARK: Undo

    /// The undo managers this session's changes were registered with, so that ending the session
    /// takes the changes off them again (`endUndo()`).
    @ObservationIgnored private let undoManagers = NSHashTable<UndoManager>.weakObjects()

    /// Registers the undo for a change that has just been written to the device: undoing writes
    /// `previous` back with `write`, and redoing writes `current` again.
    ///
    /// UndoManager files a registration on the redo stack only if it happens synchronously inside
    /// the undo handler. So the handler registers its own inverse first and only then starts the
    /// asynchronous write; registering after the write's `await` would add a new undo action and
    /// clear the redo stack instead. The write takes its place in line in the handler too
    /// (`startInLine`).
    ///
    /// Nothing is registered once the session has ended (`hasEnded`), as when a change queued
    /// behind others was cut off by unplugging: its Undo could only write to a closed connection.
    func registerUndo<Value: Sendable>(with undoManager: UndoManager?, actionName: String,
                                       restoring previous: Value, reapplying current: Value,
                                       write: @escaping @Sendable @MainActor (DeviceSession, Value) async -> Void) {
        guard let undoManager, !hasEnded else { return }
        undoManagers.add(undoManager)
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated {
                session.undoSteps += 1
                session.registerUndo(with: undoManager, actionName: actionName,
                                     restoring: current, reapplying: previous, write: write)
                session.startInLine { await write(session, previous) }
            }
        }
        undoManager.setActionName(actionName)
    }

    /// Takes this session's changes off the undo and redo stacks of every undo manager they were
    /// registered with, once the session has ended: their writes could only fail, and an undo
    /// manager doesn't retain its targets, so an Undo that reached a freed session would crash.
    /// Actions with other targets, such as a text field's, stay.
    private func endUndo() {
        for undoManager in undoManagers.allObjects {
            undoManager.removeAllActions(withTarget: self)
        }
        undoManagers.removeAllObjects()
    }

    // MARK: Plumbing

    func clearError() { lastError = nil }

    /// The part of the device's state a failed write may have changed.
    private enum StoredPart {
        case keymap
        case macros
    }

    /// Runs device I/O, tracking busy state and surfacing errors. Returns whether it succeeded.
    ///
    /// Operations run one at a time, in the order they were started; the write of an Undo or
    /// Redo counts as started when it is chosen (`startInLine`). A macro write takes several
    /// exchanges, and interleaving it with another operation (Undo pressed twice in a row, a
    /// reload while saving) could mix their bytes on the device or leave stale local state.
    ///
    /// If `work` fails, the parts named by `readingBack` are read again in the same turn: the
    /// device may have stored some of the write (or all of it, with only the reply lost).
    ///
    /// `activity` says what `work` does, for `statusText`; only `.saving` counts as a save
    /// (`saveCounter`). A save that fails because the trackball isn't connected, or that the
    /// trackball went away during, sets `writeWasCutOff`.
    @discardableResult
    private func perform(_ activity: Activity = .saving, readingBack parts: [StoredPart] = [],
                         _ work: @MainActor () async throws -> Void) async -> Bool {
        guard phase == .ready || phase == .connecting else {
            lastError = "The trackball is not connected."
            if activity == .saving { writeWasCutOff = true }
            return false
        }
        let place = claimPlace(activity)
        await waitForTurn(at: place)
        defer { leave(place) }
        guard phase == .ready || phase == .connecting else {
            lastError = "The trackball is not connected."
            if activity == .saving { writeWasCutOff = true }
            return false
        }
        do {
            try await work()
            lastError = nil
            if activity == .saving { saveCounter += 1 }
            return true
        } catch {
            var message = error.localizedDescription
            var readEverything = true
            if phase != .disconnected {
                for part in parts {
                    if !(await readBack(part)) { readEverything = false }
                }
            }
            if !readEverything {
                message += " Plooperator couldn't read the trackball back afterwards, so what it shows may be out of date. Choose Trackball › Reload from Trackball."
            }
            lastError = message
            if activity == .saving, phase == .disconnected { writeWasCutOff = true }
            return false
        }
    }

    /// Reads `part` from the device again after a failed write. Returns whether that worked; if
    /// not, the next writes to that part skip nothing.
    private func readBack(_ part: StoredPart) async -> Bool {
        do {
            switch part {
            case .keymap:
                keymap = try await client.readKeymap(keyCount: layerCount * profile.keyCount)
                keymapMayBeStale = false
            case .macros:
                macroBuffer = try await client.readMacroBuffer(size: macroBufferSize)
                macrosMayBeStale = false
            }
            return true
        } catch {
            switch part {
            case .keymap: keymapMayBeStale = true
            case .macros: macrosMayBeStale = true
            }
            return false
        }
    }

    // MARK: Taking turns

    /// A place in line for a turn (`perform`).
    @MainActor
    private final class Place {
        /// What the operation in this place does: the session's `activity` while it has the turn.
        let activity: Activity
        var hasTurn = false
        /// Whether an operation runs in this place. One taken ahead for the write of an Undo or
        /// Redo isn't, until that write starts (`startInLine`).
        var isClaimed = false
        var continuation: CheckedContinuation<Void, Never>?

        init(activity: Activity) {
            self.activity = activity
        }
    }

    /// The place an Undo or Redo took for its write, while the write starts (`startInLine`).
    @TaskLocal private static var placeTakenAhead: Place?

    /// Runs `write` in a task, with its place in line taken now rather than when the task runs.
    /// The write of an Undo or Redo then comes after every operation started before it was
    /// chosen and before any started after, even one started before the task gets to run, and
    /// the trackball counts as busy from the moment it is chosen. `write` runs at most one
    /// operation (`perform`), which takes the place; if it runs none, the place is given up.
    /// Every Undo and Redo writes (`registerUndo`), so the place is for saving.
    private func startInLine(_ write: @escaping @MainActor () async -> Void) {
        let place = takePlace(.saving)
        _ = Task {
            await Self.$placeTakenAhead.withValue(place) { await write() }
            if !place.isClaimed { leave(place) }
        }
    }

    /// The place an operation starting now runs in: the one taken ahead for it, or the next one.
    private func claimPlace(_ activity: Activity) -> Place {
        let place = Self.placeTakenAhead.flatMap { $0.isClaimed ? nil : $0 } ?? takePlace(activity)
        assert(place.activity == activity, "only the writes of Undo and Redo take a place ahead")
        place.isClaimed = true
        return place
    }

    /// Takes the next place in line. Its turn comes once every place taken before it has been
    /// left, and the trackball counts as busy from now on.
    private func takePlace(_ activity: Activity) -> Place {
        activeOperations += 1
        let place = Place(activity: activity)
        if self.activity != nil {
            line.append(place)
        } else {
            self.activity = activity
            place.hasTurn = true
        }
        return place
    }

    private func waitForTurn(at place: Place) async {
        if place.hasTurn { return }
        await withCheckedContinuation { place.continuation = $0 }
    }

    /// Hands the turn on to the next place in line if `place` has it, or gives up a place whose
    /// turn hasn't come.
    private func leave(_ place: Place) {
        activeOperations -= 1
        guard place.hasTurn else {
            line.removeAll { $0 === place }
            return
        }
        guard !line.isEmpty else {
            activity = nil
            return
        }
        let next = line.removeFirst()
        activity = next.activity
        next.hasTurn = true
        next.continuation?.resume()
        next.continuation = nil
    }
}

enum SessionError: LocalizedError {
    case unsupportedProtocol(UInt16)
    case implausible(String)
    case mismatchedBackup
    case macrosNotSupported
    /// The bytes the macros need and the macro space, as the Macros page shows them.
    case macrosTooLong(Int, Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedProtocol(let version):
            "This firmware speaks VIA protocol \(version), which is too old for Plooperator (needs \(DeviceSession.minimumProtocolVersion) or newer). Update the trackball's firmware."
        case .implausible(let what):
            "The trackball reported an implausible value (\(what))."
        case .mismatchedBackup:
            "The backup does not match this trackball's number of layers and buttons."
        case .macrosNotSupported:
            "This firmware doesn't support macros."
        case .macrosTooLong(let size, let capacity):
            "The macros need \(size.formatted()) bytes but the trackball only has room for \(capacity.formatted())."
        }
    }
}
