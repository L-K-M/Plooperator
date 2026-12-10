import SwiftUI

/// The device's notes, one per row.
struct NotesSection: View {
    let notes: [String]

    var body: some View {
        Section("Notes") {
            ForEach(notes, id: \.self) { note in
                Text(note)
                    .textSelection(.enabled)
            }
        }
    }
}

/// Saving the buttons and macros to a file, and restoring them from one.
struct BackupSection: View {
    let isEnabled: Bool
    let onBackUp: () -> Void
    let onRestore: () -> Void

    var body: some View {
        Section("Backup") {
            Text("A backup is a file with every button on every layer and all macros. Installing new firmware can reset the buttons and macros, so it's worth keeping one. DPI and the other trackball settings can't be read by apps, so backups don't include them.")
            LabeledContent {
                Button("Back Up…", action: onBackUp)
                    .disabled(!isEnabled)
            } label: {
                Text("Back up buttons and macros")
                Text("Saves them in a file you can restore later.")
            }
            LabeledContent {
                Button("Restore…", action: onRestore)
                    .disabled(!isEnabled)
            } label: {
                Text("Restore from a backup")
                Text("Replaces the buttons and macros with the ones in a backup file. Plooperator asks before changing anything.")
            }
        }
    }
}

/// Putting the factory buttons back and deleting the macros.
struct ResetSection: View {
    let isEnabled: Bool
    let supportsMacros: Bool
    let hasMacros: Bool
    let onRestoreFactoryButtons: () -> Void
    let onClearMacros: () -> Void

    var body: some View {
        Section("Reset") {
            LabeledContent {
                Button("Restore Factory Buttons…", action: onRestoreFactoryButtons)
                    .disabled(!isEnabled)
            } label: {
                Text("Factory buttons")
                Text("Every button on every layer goes back to the firmware's defaults. Macros, DPI and the other trackball settings are kept.")
            }
            if supportsMacros {
                LabeledContent {
                    Button("Clear All Macros…", action: onClearMacros)
                        .disabled(!isEnabled || !hasMacros)
                } label: {
                    Text("Macros")
                    Text(hasMacros ? "Deletes every macro stored on the trackball." : "No macros are stored on the trackball.")
                }
            }
        }
    }
}

/// How to install new firmware on the A+, and what it does to the stored settings.
struct FirmwareUpdateSection: View {
    static let documentation = URL(string: "https://ploopyco.github.io/aplus-trackball/")!

    var body: some View {
        Section("Firmware updates") {
            Text("New firmware comes as a .uf2 file. To install it, start the trackball in bootloader mode: it then appears in the Finder as a drive named RPI-RP2. Copy the .uf2 file onto that drive, and the trackball restarts with the new firmware. There are two ways to start bootloader mode:")
            way(symbol: "cable.connector", title: "Hold the lower-left button while you plug the trackball in.") {
                Label {
                    Text("This also erases everything stored on the trackball: buttons, macros and settings.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            way(symbol: "cursorarrow.click", title: "Press a button that has the Firmware Update Mode action.") {
                Text("Give a button that action in the button inspector, under Other. Starting bootloader mode this way doesn't erase anything.")
                    .foregroundStyle(.secondary)
            }
            Text("Firmware with a different build date resets the buttons and macros to the factory state, but keeps DPI and the other settings. Back up first, so you can restore your buttons and macros afterwards.")
            Link(destination: Self.documentation) {
                Label("Ploopy's A+ documentation", systemImage: "arrow.up.right.square")
            }
        }
    }

    private func way<Detail: View>(symbol: String, title: String, @ViewBuilder detail: () -> Detail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                detail()
                    .font(.callout)
            }
        }
        .padding(.vertical, 2)
    }
}
