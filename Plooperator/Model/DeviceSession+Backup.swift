import Foundation

/// Backups, and the resets that go with them, each undoable.
extension DeviceSession {
    /// What a backup has to match to be restored to this device.
    var backupTarget: Backup.Target {
        Backup.Target(profileID: profile.id, deviceName: profile.name, layerCount: layerCount,
                      keysPerLayer: profile.keyCount, macroCount: macroCount, macroBufferSize: macroBufferSize)
    }

    /// The buttons and macros as last read from the device.
    ///
    /// - Throws: `BackupError.incomplete` if the keymap hasn't been read completely,
    ///   `BackupError.macrosInterrupted` while the macros may be half-written, and
    ///   `BackupError.outOfDate` while a part may be out of date after a failed write.
    func makeBackup(date: Date = .now) throws -> Backup {
        if macroWriteWasInterrupted { throw BackupError.macrosInterrupted }
        if keymapMayBeStale || macrosMayBeStale { throw BackupError.outOfDate }
        return try Backup.make(profile: profile, vendorID: info.vendorID, productID: info.productID,
                        protocolVersion: protocolVersion, keycodesVersion: keycodesVersion,
                        layerCount: layerCount, keymap: keymap, macroCount: macroCount,
                        macroBufferSize: macroBufferSize, macroBuffer: macroBuffer, date: date)
    }

    /// What restoring `backup` would change on this device. Parts whose local copy may be out of
    /// date or half-written count as different (`buttonsAreUncertain`, `macros`): restoring
    /// writes them whatever they hold (see `restore`), which also lets the firmware play the
    /// macros again after an interrupted save.
    func differences(from backup: Backup) -> Backup.Differences {
        var differences = backup.differences(keymap: keymap, macroBuffer: macroBuffer, macroBufferSize: macroBufferSize)
        differences.buttonsAreUncertain = keymapMayBeStale
        if macrosAreUncertain, backup.macroBytes != nil {
            differences.macros = true
        }
        return differences
    }

    /// Writes a backup's buttons (only the keys that differ) and its macros in one turn, so
    /// nothing else runs between them, and registers an undo that puts back the buttons and
    /// macros the device had before (see `startsAtOnce` for when).
    ///
    /// A part whose local copy may be out of date (after a failed write) or half-written (after
    /// an interrupted macro save) is written whatever it holds, and there is no undo then,
    /// because there is nothing known to go back to. A restore that fails partway keeps its
    /// undo, which puts back what was there.
    ///
    /// - Throws: `BackupError` if the backup doesn't fit this device or the keymap hasn't been
    ///   read completely. Nothing is written then.
    /// - Returns: Whether everything was written. Device errors go to `lastError`.
    func restore(_ backup: Backup, undoManager: UndoManager?) async throws -> Bool {
        try backup.validate(for: backupTarget)
        guard keymap.count == backup.keymap.count else { throw BackupError.incomplete }
        func addUndo(_ change: RestoreChange) {
            registerUndo(with: undoManager, actionName: "Restore Backup",
                         restoring: change.before, reapplying: change.after) { session, configuration in
                _ = await session.writeConfiguration { configuration }
            }
        }
        if startsAtOnce {
            guard let change = change(restoring: backup) else { return true }
            if change.isUndoable { addUndo(change) }
            return await writeConfiguration { change.after }
        }
        let steps = undoSteps
        var undo: RestoreChange?
        let succeeded = await writeConfiguration {
            guard let change = self.change(restoring: backup) else { return nil }
            if change.isUndoable { undo = change }
            return change.after
        }
        if let undo, undoSteps == steps { addUndo(undo) }
        return succeeded
    }

    /// What restoring `backup` writes, judged by the buttons and macros as last read; nil if
    /// nothing differs.
    private func change(restoring backup: Backup) -> RestoreChange? {
        var change = RestoreChange()
        if keymapMayBeStale || backup.keymap != keymap {
            change.before.keymap = keymap
            change.after.keymap = backup.keymap
            change.isUndoable = !keymapMayBeStale
        }
        if let bytes = backup.macroBytes, macrosAreUncertain || bytes != usedMacroBytes {
            change.before.macros = usedMacroBytes
            change.after.macros = bytes
            change.isUndoable = change.isUndoable && !macrosAreUncertain
        }
        return change.after == Configuration() ? nil : change
    }

    /// Restores the firmware's built-in keymap on every layer (macros and the trackball's own
    /// settings are kept). Undo writes back the buttons from right before the reset; Redo resets
    /// them again (see `startsAtOnce` for when it is registered). There is no undo while the
    /// local keymap may be out of date. A reset that fails keeps its undo: the device may have
    /// reset anyway, with only the reply lost.
    func restoreFactoryButtons(undoManager: UndoManager?) async -> Bool {
        func addUndo(restoring previous: [UInt16]) {
            registerUndo(with: undoManager, actionName: "Restore Factory Buttons",
                         restoring: ResetUndo.saved(previous), reapplying: .reset) { session, state in
                switch state {
                case .saved(let values): _ = await session.applyKeymap(values)
                case .reset: _ = await session.resetKeymap()
                }
            }
        }
        if startsAtOnce {
            if !keymapMayBeStale { addUndo(restoring: keymap) }
            return await resetKeymap().succeeded
        }
        let steps = undoSteps
        let result = await resetKeymap()
        if let previous = result.previous, undoSteps == steps { addUndo(restoring: previous) }
        return result.succeeded
    }

    /// Deletes all macros. Undo writes back the macros from right before; Redo deletes them
    /// again (see `startsAtOnce` for when it is registered). There is no undo if there were
    /// none, or while the macros as read aren't a state to go back to (`macrosAreUncertain`).
    /// A clear that fails keeps its undo, as a reset does.
    func clearAllMacros(undoManager: UndoManager?) async -> Bool {
        func addUndo(restoring previous: [UInt8]) {
            guard !previous.isEmpty else { return }
            registerUndo(with: undoManager, actionName: "Clear All Macros",
                         restoring: ResetUndo.saved(previous), reapplying: .reset) { session, state in
                switch state {
                case .saved(let bytes): _ = await session.writeMacroBuffer(bytes)
                case .reset: _ = await session.resetMacros()
                }
            }
        }
        if startsAtOnce {
            if !macrosAreUncertain { addUndo(restoring: usedMacroBytes) }
            return await resetMacros().succeeded
        }
        let steps = undoSteps
        let result = await resetMacros()
        if let previous = result.previous, undoSteps == steps { addUndo(restoring: previous) }
        return result.succeeded
    }
}

/// What restoring a backup writes: `after` holds the parts of the backup that differ (or may
/// differ) from the device, `before` what those parts hold now. Not undoable while a part may be
/// out of date or half-written, because then there is nothing known to go back to.
private struct RestoreChange {
    var before = DeviceSession.Configuration()
    var after = DeviceSession.Configuration()
    var isUndoable = true
}

/// What Undo and Redo of a reset write: the contents from before, or the reset again.
private enum ResetUndo<Contents: Sendable>: Sendable {
    case saved(Contents)
    case reset
}
