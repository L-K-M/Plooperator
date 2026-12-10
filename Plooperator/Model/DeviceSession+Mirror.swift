import Foundation

/// Copying the base layer onto the left-handed layer, mirrored (`LayerMirror`), as one undoable
/// change.
extension DeviceSession {
    /// What mirroring the base layer changes, judged by the keymap as last read: the left-handed
    /// layer's keycodes now and after. `isEmpty` if it already is the mirror image.
    ///
    /// - Throws: `MirrorError.unsupported` if the device has no mirrored layer, and
    ///   `MirrorError.keymapUnknown` while the keymap may be out of date after a failed write, so
    ///   what the base layer holds isn't known.
    func mirroringBaseLayer() throws -> LayerChange {
        guard let mirror = profile.layerMirror else { throw MirrorError.unsupported }
        let count = profile.keyCount
        let source = mirror.source * count
        let target = mirror.target * count
        guard mirror.source < layerCount, mirror.target < layerCount,
              keymap.count >= max(source, target) + count else { throw MirrorError.unsupported }
        guard !keymapMayBeStale else { throw MirrorError.keymapUnknown }
        return LayerChange(layer: mirror.target, before: Array(keymap[target..<(target + count)]),
                           after: mirror.mirrored(Array(keymap[source..<(source + count)]), columns: profile.columns))
    }

    /// Writes `approved`, the change someone agreed to (`mirroringBaseLayer()` when they were
    /// asked), writing only the buttons that change, and registers one undo for the whole layer
    /// (see `startsAtOnce` for when). Undo writes back the left-handed layer from right before;
    /// Redo writes the mirror image again.
    ///
    /// The write checks `approved` again when its turn comes, and writes nothing if mirroring
    /// would now change something else (an Undo chosen while the question was open, say) or the
    /// base layer isn't known (`MirrorError`). A write that fails partway keeps its undo, which
    /// puts back what was there.
    ///
    /// - Returns: Whether the left-handed layer now holds the approved mirror image. Errors go to
    ///   `lastError`.
    func mirrorBaseLayer(_ approved: LayerChange, undoManager: UndoManager?) async -> Bool {
        func addUndo() {
            registerUndo(with: undoManager, actionName: "Mirror Base Layer",
                         restoring: approved.before, reapplying: approved.after) { session, values in
                _ = await session.writeLayer(approved.layer) { values }
            }
        }
        if startsAtOnce, (try? mirroringBaseLayer()) == approved {
            guard !approved.isEmpty else { return true }
            addUndo()
            return await writeLayer(approved.layer) { approved.after }
        }
        // Queued behind other operations, or no longer what was asked: check again when the
        // turn comes, which reports what stands in the way.
        let steps = undoSteps
        var planned = false
        let succeeded = await writeLayer(approved.layer) {
            guard try self.mirroringBaseLayer() == approved else { throw MirrorError.changedSinceAsked }
            guard !approved.isEmpty else { return nil }
            planned = true
            return approved.after
        }
        if planned, undoSteps == steps { addUndo() }
        return succeeded
    }
}

enum MirrorError: LocalizedError, Equatable {
    /// The device has no layer that mirrors the base layer, or hasn't reported it.
    case unsupported
    /// A write failed and reading the buttons back failed too, so the base layer isn't known.
    case keymapUnknown
    /// Mirroring would now change other buttons than the ones someone agreed to.
    case changedSinceAsked

    var errorDescription: String? {
        switch self {
        case .unsupported:
            "This trackball has no left-handed layer to mirror the base layer onto."
        case .changedSinceAsked:
            "The buttons changed while the question was open, so nothing was mirrored. Choose Mirror Base Layer again to see what it changes now."
        case .keymapUnknown:
            "After a change failed, Plooperator couldn't be sure what the base layer holds, so it left the left-handed layer as it was. Choose Trackball › Reload from Trackball, then try again."
        }
    }
}
