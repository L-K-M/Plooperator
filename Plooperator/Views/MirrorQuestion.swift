import Foundation

extension Notification.Name {
    /// Posted by the Trackball menu to ask about mirroring the base layer onto the left-handed
    /// layer.
    static let plooperatorMirrorBaseLayer = Notification.Name("ch.lkmc.Plooperator.mirrorBaseLayer")
}

/// The question asked before the base layer is mirrored onto the left-handed layer: what the
/// mirror image is, and every button that changes.
struct MirrorQuestion: Identifiable {
    let id = UUID()
    /// The session it was asked about. The answer applies to that one only.
    let sessionID: UInt64
    /// The change the message lists.
    let change: LayerChange
    let title: String
    let message: String

    @MainActor
    init(change: LayerChange, session: DeviceSession) {
        let profile = session.profile
        let describer = session.describer
        let mirror = profile.layerMirror
        let source = mirror?.source ?? 0
        let base = describer.layerReference(source)
        sessionID = session.id
        self.change = change
        title = "Mirror \(base) onto \(describer.layerReference(change.layer))?"

        let start = source * profile.keyCount
        let sourceKeys = session.keymap.count >= start + profile.keyCount
            ? Array(session.keymap[start..<(start + profile.keyCount)]) : []
        var sentences = ["Each button takes over what its mirror image does on \(base), so your left hand finds everything where your right hand does."]
        if let mirror, !sourceKeys.isEmpty, mirror.reorders(sourceKeys, columns: profile.columns) {
            sentences.append("Back and Forward keep their left-to-right order, as on the factory left-handed layout.")
        }
        if sourceKeys.contains(KeyAction.transparent.rawValue) {
            sentences.append("On \(base), buttons set to “Same as layer below” do nothing, so their mirror images are set to “Nothing”.")
        }
        sentences.append("Edit › Undo puts the old buttons back.")

        let changed = change.changedKeys
        func line(_ name: String, key: Int) -> String {
            "\(name): \(describer.describe(change.before[key]).title) → \(describer.describe(change.after[key]).title)"
        }
        // In the profile's order, which goes around the device; keys without a button last.
        var lines: [String] = []
        var listed = Set<Int>()
        for button in profile.buttons {
            let key = button.position.row * profile.columns + button.position.column
            guard changed.contains(key), listed.insert(key).inserted else { continue }
            lines.append(line(button.name, key: key))
        }
        for key in changed where !listed.contains(key) {
            lines.append(line("Key \(key / profile.columns),\(key % profile.columns)", key: key))
        }
        let heading = lines.count == 1 ? "This button changes:" : "These \(lines.count) buttons change:"
        message = sentences.joined(separator: " ") + "\n\n" + heading + "\n" + lines.joined(separator: "\n")
    }
}
