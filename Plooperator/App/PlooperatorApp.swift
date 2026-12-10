import AppKit
import SwiftUI

@main
struct PlooperatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// Owned by the app delegate, which asks about unsaved macros before Plooperator quits.
    private var model: AppModel { appDelegate.model }

    var body: some Scene {
        Window("Plooperator", id: AppDelegate.mainWindowID) {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .lendsWindowOpener(to: appDelegate)
                .task {
                    // Unit tests run inside the app; keep them away from real devices.
                    guard !Self.isRunningTests else { return }
                    model.start()
                    #if DEBUG
                    DebugSnapshot.start()
                    DebugQuitTest.start(model: model)
                    #endif
                }
        }
        .defaultSize(width: 1200, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import VIA Definition…") { model.isImportingDefinition = true }
                    .keyboardShortcut("o")
            }
            CommandMenu("Trackball") {
                Button("Reload from Trackball") {
                    Task { await model.session?.reload() }
                }
                .keyboardShortcut("r")
                .disabled(model.session?.phase != .ready)

                Button("Blink Lights") {
                    Task { await model.session?.identify() }
                }
                .disabled(!canWrite)

                Divider()

                Button("Mirror Base Layer to Left-Handed Layer…") {
                    NotificationCenter.default.post(name: .plooperatorMirrorBaseLayer, object: nil)
                }
                .disabled(!canWrite || model.session?.profile.layerMirror == nil)

                Divider()

                // No ⌘S: button changes are written to the trackball straight away, and the
                // Macros page has Save to Trackball. ⌘O is Import VIA Definition, ⌘R Reload.
                Button("Back Up…") { BackupRequest.post(.backUp) }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(!canWrite)
                Button("Restore from Backup…") { BackupRequest.post(.restore) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(!canWrite)
            }
        }
    }
}

extension PlooperatorApp {
    /// A trackball is connected, loaded and not in the middle of another operation.
    private var canWrite: Bool {
        guard let session = model.session else { return false }
        return session.phase == .ready && !session.isBusy
    }

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let mainWindowID = "main"

    let model = AppModel()
    /// Opens the main window, or brings it to the front (`lendsWindowOpener(to:)`).
    var openMainWindow: (() -> Void)?
    /// Whether the questions about unsaved macros are being asked (`QuitConfirmation.swift`).
    var isReviewingQuit = false

    /// Closing the window quits, after asking about unsaved macros (`applicationShouldTerminate`).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
