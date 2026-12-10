import Foundation
import Observation

extension Notification.Name {
    /// Posted by `BackupRequest.post(_:)`. Whoever switches pages should show Settings & Info.
    static let plooperatorBackupRequest = Notification.Name("ch.lkmc.Plooperator.backupRequest")
}

/// A backup or restore started outside the Settings & Info page, for example by a menu command.
enum BackupRequest: Sendable {
    case backUp
    case restore

    @MainActor private static var pending: BackupRequest?

    /// Asks the Settings & Info page to start `request`: right away if the page is showing,
    /// otherwise as soon as it appears.
    @MainActor static func post(_ request: BackupRequest) {
        pending = request
        NotificationCenter.default.post(name: .plooperatorBackupRequest, object: nil)
    }

    /// The request waiting to be handled, if any. Taking it clears it.
    @MainActor static func take() -> BackupRequest? {
        defer { pending = nil }
        return pending
    }
}

/// The Settings & Info page's backup, restore and reset flows: which panel or dialog is showing,
/// and what it is about.
@MainActor
@Observable
final class BackupFlow {
    /// A change that is confirmed before anything is written.
    enum Confirmation {
        case restore(PendingRestore)
        case factoryButtons
        case clearMacros
    }

    /// A backup that has been read and checked against the device.
    struct PendingRestore {
        let backup: Backup
        let fileName: String
        let differences: Backup.Differences
    }

    /// An error or a notice, shown as an alert.
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    var exportFile: BackupFile?
    var isExporting = false
    var isImporting = false
    var confirmation: Confirmation?
    var notice: Notice?
    /// A reset to ask about again once the backup offered before it has been saved.
    @ObservationIgnored private var confirmationAfterBackup: Confirmation?

    /// Backs up the session's buttons and macros and opens the save panel. Once the file is
    /// saved, `next` is asked again.
    func backUp(_ session: DeviceSession, then next: Confirmation? = nil) {
        if let reason = Self.unavailability(of: session) {
            notice = Notice(title: "Couldn't Back Up the Trackball", message: reason)
            return
        }
        do {
            let backup = try session.makeBackup()
            exportFile = BackupFile(data: try backup.encoded(),
                                    suggestedName: BackupFile.defaultName(deviceName: session.profile.name, date: backup.created))
            confirmationAfterBackup = next
            isExporting = true
        } catch {
            notice = Notice(title: "Couldn't Back Up the Trackball", message: error.localizedDescription)
        }
    }

    func exportFinished(_ result: Result<URL, any Error>) {
        exportFile = nil
        let next = confirmationAfterBackup
        confirmationAfterBackup = nil
        switch result {
        case .success:
            confirmation = next
        case .failure(let error):
            notice = Notice(title: "Couldn't Save the Backup", message: error.localizedDescription)
        }
    }

    func exportCancelled() {
        exportFile = nil
        confirmationAfterBackup = nil
    }

    /// Reads and checks the chosen file, then asks before restoring it.
    func importFinished(_ result: Result<URL, any Error>, session: DeviceSession) {
        do {
            let url = try result.get()
            let backup = try Backup.decode(BackupFile.contents(of: url), for: session.backupTarget)
            let differences = session.differences(from: backup)
            if differences.isEmpty {
                notice = Notice(title: "Nothing to Restore",
                                message: "The buttons and macros on your \(session.profile.name) already match this backup.")
            } else {
                confirmation = .restore(PendingRestore(backup: backup, fileName: url.lastPathComponent,
                                                       differences: differences))
            }
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            notice = Notice(title: "Couldn't Open the Backup", message: error.localizedDescription)
        }
    }

    /// Does what `confirmation` asked about. Device errors appear in the session's error banner.
    ///
    /// The trackball is checked again here: a dialog can stay open while something else, such as
    /// Undo in the Edit menu, starts writing to it.
    func perform(_ confirmation: Confirmation, session: DeviceSession, undoManager: UndoManager?) async {
        if let reason = Self.unavailability(of: session) {
            notice = Notice(title: confirmation.failureTitle, message: reason)
            return
        }
        switch confirmation {
        case .restore(let pending):
            do {
                _ = try await session.restore(pending.backup, undoManager: undoManager)
            } catch {
                notice = Notice(title: confirmation.failureTitle, message: error.localizedDescription)
            }
        case .factoryButtons:
            _ = await session.restoreFactoryButtons(undoManager: undoManager)
        case .clearMacros:
            _ = await session.clearAllMacros(undoManager: undoManager)
        }
    }

    /// Drops questions about a device that is no longer the one shown.
    func forgetPendingChanges() {
        confirmation = nil
        confirmationAfterBackup = nil
    }

    /// Why `session` can't be written to or backed up right now, or nil if it can.
    private static func unavailability(of session: DeviceSession) -> String? {
        switch session.phase {
        case .ready:
            session.isBusy ? "Plooperator is still busy with the trackball. Try again in a moment." : nil
        case .connecting:
            "Plooperator is still reading the trackball. Try again in a moment."
        case .failed, .disconnected:
            "The trackball isn't connected."
        }
    }
}

// MARK: - Dialog text

extension BackupFlow.Confirmation {
    var title: String {
        switch self {
        case .restore(let pending):
            "Restore the backup from \(pending.backup.created.formatted(date: .long, time: .omitted))?"
        case .factoryButtons:
            "Restore the factory buttons?"
        case .clearMacros:
            "Clear all macros?"
        }
    }

    /// The title of the button that goes ahead.
    var actionTitle: String {
        switch self {
        case .restore: "Restore"
        case .factoryButtons: "Restore Factory Buttons"
        case .clearMacros: "Clear All Macros"
        }
    }

    /// The title of the alert shown if it can't be done.
    var failureTitle: String {
        switch self {
        case .restore: "Couldn't Restore the Backup"
        case .factoryButtons: "Couldn't Restore the Factory Buttons"
        case .clearMacros: "Couldn't Clear the Macros"
        }
    }

    /// Whether the dialog offers to back up first.
    var offersBackup: Bool {
        switch self {
        case .restore: false
        case .factoryButtons, .clearMacros: true
        }
    }

    @MainActor
    func message(for session: DeviceSession) -> String {
        let name = session.profile.name
        switch self {
        case .restore(let pending):
            return Self.restoreMessage(pending, session: session)
        case .factoryButtons:
            return "Every button on every layer of your \(name) goes back to the firmware's defaults. Macros, DPI and the other trackball settings are kept. To keep a copy of your current buttons, back up first."
        case .clearMacros:
            return "All macros on your \(name) are deleted, and buttons that play a macro do nothing until you set it up again. Buttons, DPI and the other trackball settings are kept. To keep a copy of your macros, back up first."
        }
    }

    @MainActor
    private static func restoreMessage(_ pending: BackupFlow.PendingRestore, session: DeviceSession) -> String {
        let backup = pending.backup
        let saved = backup.created.formatted(date: .long, time: .shortened)
        let name = session.profile.name
        var sentences: [String] = []
        if backup.macroBytes == nil {
            sentences.append("The buttons on all \(backup.layerCount) layers of your \(name) are replaced with the ones in “\(pending.fileName)”, saved on \(saved). Macros aren't changed.")
        } else {
            sentences.append("The buttons on all \(backup.layerCount) layers and all macros on your \(name) are replaced with the ones in “\(pending.fileName)”, saved on \(saved).")
        }
        let describer = KeyDescriber(profile: session.profile)
        let layers = pending.differences.layers.map { describer.layerReference($0) }
        switch (pending.differences.buttonsAreUncertain, layers.isEmpty, pending.differences.macros) {
        case (true, _, let macros):
            sentences.append("Plooperator couldn't read the buttons back after a change failed, so it can't tell which ones differ and writes every button\(macros ? " and the macros" : "").")
        case (false, false, false):
            sentences.append("This changes buttons on \(layers.formatted(.list(type: .and))).")
        case (false, false, true):
            sentences.append("This changes buttons on \(layers.formatted(.list(type: .and))), and the macros.")
        case (false, true, _):
            sentences.append("Only the macros change.")
        }
        let keycodesVersion = session.keycodesVersion.map(Backup.keycodesVersionString)
        if backup.firmware.viaProtocol != Int(session.protocolVersion) || backup.firmware.keycodesVersion != keycodesVersion {
            sentences.append("The backup was made with different firmware, so some buttons may work differently.")
        }
        sentences.append("DPI and the other settings the trackball keeps to itself stay as they are.")
        return sentences.joined(separator: " ")
    }
}
