#if DEBUG
import AppKit

/// Debug builds only: `-PlooperatorSelfTest YES` runs a reversible write test against the connected
/// device as soon as it is ready, prints one line per check to standard output, and quits with
/// exit status 0 only if every check passed.
///
/// It touches only state nobody uses, and puts it back: one button on the top layer, and the
/// last macro if that macro is empty, no button plays it, and the stored macros re-encode to
/// exactly the bytes on the device (so rewriting the buffer can't alter the other macros). The
/// backup check restores an unchanged backup (which must write nothing), then one that differs
/// only in that top-layer button, and undoes it.
@MainActor
enum DebugSelfTest {
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "PlooperatorSelfTest") }

    private static var hasRun = false
    private static var failures = 0

    static func run(session: DeviceSession) async {
        guard !hasRun else { return }
        hasRun = true
        let undoManager = NSApp.windows.first { $0.isVisible && $0.contentView != nil }?.undoManager ?? UndoManager()
        report("device \(session.profile.name), VIA protocol \(session.protocolVersion), \(session.layerCount) layers, \(session.macroCount) macros")

        await testKeyWrite(session, undoManager)
        await testMacroWrite(session, undoManager)
        await testBackupRestore(session, undoManager)
        await session.identify()
        check(session.lastError == nil, "Blink Lights sent its requests")

        report("finished with \(failures) failure(s)")
        try? await Task.sleep(for: .milliseconds(200))
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: Checks

    private static func testKeyWrite(_ session: DeviceSession, _ undoManager: UndoManager) async {
        let layer = session.layerCount - 1
        guard layer > 0, let position = session.profile.buttons.first?.position,
              let original = session.keycode(layer: layer, position: position) else {
            return fail("no top layer to test on")
        }
        let probe: UInt16 = original == 0x0004 ? 0x0005 : 0x0004 // KC_A, or KC_B if A is already there
        let current = { session.keycode(layer: layer, position: position) }
        report("key test: layer \(layer), button \(position), original \(hex(original)), probe \(hex(probe))")

        await session.assign(probe, layer: layer, position: position, undoManager: undoManager, actionName: "Self Test")
        check(current() == probe, "a write updates the local keymap")
        await session.reload()
        check(current() == probe, "the device stored the new keycode")
        check(undoManager.canUndo, "the write can be undone")

        undoManager.undo()
        await settle(session) { current() == original }
        check(current() == original, "undo writes the original keycode back")
        check(undoManager.canRedo, "undo leaves a redo")

        undoManager.redo()
        await settle(session) { current() == probe }
        check(current() == probe, "redo writes the new keycode again")
        check(undoManager.canUndo, "redo leaves an undo")

        undoManager.undo()
        await settle(session) { current() == original }
        await session.reload()
        check(current() == original, "the device is back to the original keycode")
        if current() != original {
            // Never leave the probe behind.
            await session.assign(original, layer: layer, position: position, undoManager: nil)
        }
    }

    private static func testMacroWrite(_ session: DeviceSession, _ undoManager: UndoManager) async {
        let macros = session.macros
        guard let last = macros.indices.last else { return report("macro test skipped: no macros") }
        let original = Array(session.macroBuffer.prefix(DeviceSession.usedLength(of: session.macroBuffer)))
        // The encoder ends the last macro with its 0x00 terminator; the used length stops before it.
        guard let reencoded = try? MacroCodec.encode(macros),
              Array(reencoded.prefix(DeviceSession.usedLength(of: reencoded))) == original else {
            return report("macro test skipped: the stored macros don't re-encode to the same bytes")
        }
        guard macros[last].isEmpty else { return report("macro test skipped: macro \(last) isn't empty") }
        guard !session.keymap.contains(where: { KeyAction(rawValue: $0) == .macro(last) }) else {
            return report("macro test skipped: a button plays macro \(last)")
        }
        let stored = { Array(session.macroBuffer.prefix(DeviceSession.usedLength(of: session.macroBuffer))) }
        report("macro test: macro \(last), \(original.count) bytes in use")

        var changed = macros
        changed[last] = Macro(steps: [.text("plooperator")])
        check(await session.writeMacros(changed, undoManager: undoManager, actionName: "Self Test"), "a macro write succeeds")
        await session.reload()
        check(session.macros[last] == changed[last], "the device stored the new macro")

        undoManager.undo()
        await settle(session) { stored() == original }
        check(undoManager.canRedo, "macro undo leaves a redo")
        await session.reload()
        check(stored() == original, "the device is back to the original macro bytes")
        if stored() != original {
            _ = await session.writeMacroBuffer(original)
        }
    }

    private static func testBackupRestore(_ session: DeviceSession, _ undoManager: UndoManager) async {
        let layer = session.layerCount - 1
        guard layer > 0, let position = session.profile.buttons.first?.position else {
            return fail("no top layer for the backup test")
        }
        let original: Backup
        do {
            original = try Backup.decode(try session.makeBackup().encoded())
        } catch {
            return fail("a backup survives saving and reading back (\(error.localizedDescription))")
        }
        check(original.keymap == session.keymap, "a backup file holds the device's buttons")
        check(original.macroBytes == Backup.usedMacroBytes(session.macroBuffer, bufferSize: session.macroBufferSize),
              "a backup file holds the device's macro bytes")
        check(session.differences(from: original).isEmpty, "an unchanged backup shows no differences")

        let saves = session.saveCounter
        let restoredUnchanged = (try? await session.restore(original, undoManager: undoManager)) ?? false
        check(restoredUnchanged && session.saveCounter == saves, "restoring an unchanged backup writes nothing")

        let index = session.index(layer: layer, position: position)
        let before = session.keymap[index]
        let probe: UInt16 = before == 0x0004 ? 0x0005 : 0x0004
        var changed = original
        changed.layers[layer].keycodes[index - layer * session.profile.keyCount] = probe
        changed.layers[layer].qmk = nil
        report("backup test: layer \(layer), button \(position), original \(hex(before)), probe \(hex(probe))")
        check(session.differences(from: changed).buttons == 1, "a backup with one changed button shows one difference")

        let restored = (try? await session.restore(changed, undoManager: undoManager)) ?? false
        await session.reload()
        check(restored && session.keymap[index] == probe, "restoring writes the changed button")
        check(session.keymap == changed.keymap, "after restoring, the device matches the backup")

        undoManager.undo()
        await settle(session) { session.keymap[index] == before }
        await session.reload()
        check(session.keymap == original.keymap, "undoing the restore puts every button back")
        check(undoManager.canRedo, "undoing a restore leaves a redo")

        undoManager.redo()
        await settle(session) { session.keymap[index] == probe }
        check(session.keymap[index] == probe, "redoing the restore writes the button again")
        undoManager.undo()
        await settle(session) { session.keymap[index] == before }
        await session.reload()
        check(session.keymap == original.keymap, "the device is back to its original buttons")
        if session.keymap[index] != before {
            // Never leave the probe behind.
            await session.assign(before, layer: layer, position: position, undoManager: nil)
        }
    }

    // MARK: Helpers

    /// Waits up to 3 s for the write that an undo or redo started in the background.
    private static func settle(_ session: DeviceSession, until condition: () -> Bool) async {
        for _ in 0..<60 {
            if !session.isBusy && condition() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func check(_ condition: Bool, _ what: String) {
        if condition { report("PASS \(what)") } else { fail(what) }
    }

    private static func fail(_ what: String) {
        failures += 1
        report("FAIL \(what)")
    }

    private static func report(_ line: String) {
        print("selftest: \(line)")
        fflush(stdout)
    }

    private static func hex(_ value: UInt16) -> String { String(format: "0x%04X", value) }
}
#endif
