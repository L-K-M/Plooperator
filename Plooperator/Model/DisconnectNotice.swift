import Foundation

/// What the window says while a trackball is disconnected: whether what you changed is saved on
/// it, as far as Plooperator knows. Every sentence holds in each state it is shown in
/// (`DisconnectNoticeTests`).
struct DisconnectNotice {
    /// Plooperator read everything from the trackball before it went away
    /// (`DeviceSession.hasReadTrackball`).
    var hasReadTrackball: Bool
    /// An operation hasn't finished yet (`DeviceSession.isBusy`). The session usually hears of a
    /// disconnect before a cut-off write's error, so until then it can't tell what is missing.
    var isBusy: Bool
    /// The trackball may lack a change (`DeviceSession.changesMayBeMissing`).
    var changesMayBeMissing: Bool
    /// The last read found a macro save that didn't finish
    /// (`DeviceSession.macroWriteWasInterrupted`).
    var macrosInterrupted: Bool
    /// The trackball's macro draft has edits it doesn't hold (`MacroDraft.hasUnsavedEdits`).
    var hasUnsavedMacroEdits: Bool
    /// The firmware stores macros, so the Macros page shows them (`MacrosView`).
    var hasMacros: Bool

    var message: String {
        let plugIn = "Plug the trackball back in to continue."
        guard hasReadTrackball, !isBusy else { return plugIn }
        if changesMayBeMissing {
            // A cut-off macro write may have set or cleared the write-in-progress marker, so what
            // the last read found about the macros isn't repeated.
            let unconfirmed = "The trackball didn't confirm all your changes, so some may not be saved on it."
            return hasUnsavedMacroEdits
                ? "\(plugIn) \(unconfirmed) Plooperator still has your macro changes."
                : "\(plugIn) \(unconfirmed)"
        }
        var sentences = [plugIn]
        if macrosInterrupted {
            sentences.append("Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again.")
        }
        if hasUnsavedMacroEdits {
            sentences.append(macrosInterrupted
                ? "Plooperator still has your macro changes."
                : "Your macro changes aren't saved on it, but Plooperator still has them.")
        }
        let macrosAsShown = hasMacros && !macrosInterrupted && !hasUnsavedMacroEdits
        sentences.append(macrosAsShown
            ? "Your buttons and macros are saved on it, just as Plooperator shows them."
            : "Your buttons are saved on it, just as Plooperator shows them.")
        return sentences.joined(separator: " ")
    }
}

extension DisconnectNotice {
    /// The notice for `session`'s trackball, whose macro draft is `draft` (nil if the Macros page
    /// never made one).
    @MainActor
    init(session: DeviceSession, draft: MacroDraft?) {
        self.init(hasReadTrackball: session.hasReadTrackball,
                  isBusy: session.isBusy,
                  changesMayBeMissing: session.changesMayBeMissing,
                  macrosInterrupted: session.macroWriteWasInterrupted,
                  hasUnsavedMacroEdits: draft?.hasUnsavedEdits(comparedTo: session.macros) ?? false,
                  hasMacros: session.macroCount > 0 && session.macroBufferSize > 1)
    }
}
