import SwiftUI

/// Settings & Info: what the device is, how to change the settings it keeps to itself, notes,
/// backup and restore, resets, and how to update its firmware.
struct DeviceInfoView: View {
    let session: DeviceSession

    @State private var flow = BackupFlow()
    @Environment(\.undoManager) private var undoManager

    init(session: DeviceSession) {
        self.session = session
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                DeviceSummarySection(session: session, isEnabled: canWrite)
                if ControlLayerSection.isShown(for: session.profile) {
                    ControlLayerSection(
                        guide: ControlLayerGuide(profile: session.profile, keymap: session.keymap,
                                                 layerCount: session.layerCount),
                        describer: session.describer)
                }
                if !session.profile.notes.isEmpty {
                    NotesSection(notes: session.profile.notes)
                }
                BackupSection(isEnabled: canWrite,
                              onBackUp: { flow.backUp(session) },
                              onRestore: { flow.isImporting = true })
                ResetSection(isEnabled: canWrite,
                             supportsMacros: session.macroCount > 0 && session.macroBufferSize > 1,
                             hasMacros: session.mayHoldMacros,
                             onRestoreFactoryButtons: { flow.confirmation = .factoryButtons },
                             onClearMacros: { flow.confirmation = .clearMacros })
                if session.profile.id == DeviceProfile.aplus.id {
                    FirmwareUpdateSection()
                }
            }
            .formStyle(.grouped)
            // The save and open panels hang off different views: SwiftUI can drop one of two
            // file dialogs attached to the same view.
            .fileExporter(isPresented: $flow.isExporting, item: flow.exportFile, contentTypes: [.json],
                          defaultFilename: flow.exportFile?.suggestedName) { result in
                flow.exportFinished(result)
            } onCancellation: {
                flow.exportCancelled()
            }
            .confirmationDialog(flow.confirmation?.title ?? "", isPresented: isConfirming,
                                titleVisibility: .visible, presenting: flow.confirmation) { confirmation in
                Button(confirmation.actionTitle, role: .destructive) {
                    Task { await flow.perform(confirmation, session: session, undoManager: undoManager) }
                }
                if confirmation.offersBackup {
                    Button("Back Up First…") { flow.backUp(session, then: confirmation) }
                }
                Button("Cancel", role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
            } message: { confirmation in
                Text(confirmation.message(for: session))
            }
        }
        .fileImporter(isPresented: $flow.isImporting, allowedContentTypes: [.json]) { result in
            flow.importFinished(result, session: session)
        }
        .alert(flow.notice?.title ?? "", isPresented: isShowingNotice, presenting: flow.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
        .onAppear { handle(BackupRequest.take()) }
        .onReceive(NotificationCenter.default.publisher(for: .plooperatorBackupRequest)) { _ in
            handle(BackupRequest.take())
        }
        .onChange(of: session.id) { flow.forgetPendingChanges() }
    }

    /// Writing (and reading a consistent backup) needs a connected trackball that isn't busy.
    private var canWrite: Bool { session.phase == .ready && !session.isBusy }

    private var isConfirming: Binding<Bool> {
        Binding(get: { flow.confirmation != nil }, set: { if !$0 { flow.confirmation = nil } })
    }

    private var isShowingNotice: Binding<Bool> {
        Binding(get: { flow.notice != nil }, set: { if !$0 { flow.notice = nil } })
    }

    private func handle(_ request: BackupRequest?) {
        guard let request, canWrite else { return }
        switch request {
        case .backUp: flow.backUp(session)
        case .restore: flow.isImporting = true
        }
    }
}
