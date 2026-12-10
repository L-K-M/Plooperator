#if DEBUG
import AppKit

/// Debug builds only: renders the app's own window to a PNG, so the UI can be checked from the
/// command line without screen recording. Driven by launch arguments, which macOS turns into
/// user defaults:
///
///     Plooperator -PlooperatorSnapshot /tmp/out.png
///             [-PlooperatorSnapshotPage layer:2|macros|test|device]
///             [-PlooperatorSnapshotButton 0,3] [-PlooperatorSnapshotDelay 3]
///             [-PlooperatorSnapshotQuit YES] [-PlooperatorSnapshotAppearance dark|light]
///             [-PlooperatorSnapshotMirror YES]
@MainActor
enum DebugSnapshot {
    private static var defaults: UserDefaults { .standard }

    static var page: SidebarItem? {
        guard let value = defaults.string(forKey: "PlooperatorSnapshotPage") else { return nil }
        switch value {
        case "macros": return .macros
        case "test": return .test
        case "device": return .device
        default:
            if value.hasPrefix("layer:"), let layer = Int(value.dropFirst(6)) { return .layer(layer) }
            return nil
        }
    }

    static var button: MatrixPosition? {
        guard let value = defaults.string(forKey: "PlooperatorSnapshotButton") else { return nil }
        let parts = value.split(separator: ",").compactMap { Int($0) }
        return parts.count == 2 ? MatrixPosition(row: parts[0], column: parts[1]) : nil
    }

    /// Opens the question about mirroring the base layer, which writes nothing unless answered.
    static var asksToMirror: Bool { defaults.bool(forKey: "PlooperatorSnapshotMirror") }

    static func start() {
        if let appearance = defaults.string(forKey: "PlooperatorSnapshotAppearance") {
            NSApp.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
        }
        // -PlooperatorWindowID YES prints the window number (for `screencapture -l`, which captures
        // just this window, materials included), then quits after -PlooperatorSnapshotDelay + 4 s.
        if defaults.bool(forKey: "PlooperatorWindowID") {
            let delay = Double(defaults.string(forKey: "PlooperatorSnapshotDelay") ?? "") ?? 3
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                    print("window: \(window.windowNumber)")
                    fflush(stdout)
                }
                try? await Task.sleep(for: .seconds(4))
                NSApp.terminate(nil)
            }
            return
        }
        guard let path = defaults.string(forKey: "PlooperatorSnapshot") else { return }
        let delay = defaults.object(forKey: "PlooperatorSnapshotDelay") as? Double
            ?? Double(defaults.string(forKey: "PlooperatorSnapshotDelay") ?? "") ?? 3
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            capture(to: URL(fileURLWithPath: path))
            if defaults.bool(forKey: "PlooperatorSnapshotQuit") {
                NSApp.terminate(nil)
            }
        }
    }

    static func capture(to url: URL) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            FileHandle.standardError.write(Data("snapshot: no window\n".utf8))
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            FileHandle.standardError.write(Data("snapshot: wrote \(url.path)\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("snapshot: \(error)\n".utf8))
        }
    }
}
#endif
