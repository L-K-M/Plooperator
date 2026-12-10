import Foundation

extension DeviceProfile {
    /// Profiles shipped with the app.
    static let builtIn: [DeviceProfile] = [.aplus]

    /// The built-in profile for a device `profile` also describes, if there is one. Built-in
    /// profiles win: the A+ one corrects the wheel presses that Ploopy's VIA definition swaps and
    /// names the trackball's own functions.
    static func builtIn(coveringDevicesOf profile: DeviceProfile) -> DeviceProfile? {
        builtIn.first { $0.vendorID == profile.vendorID && !$0.productIDs.isDisjoint(with: profile.productIDs) }
    }
}

enum ProfileImportError: LocalizedError, Equatable {
    case builtIn(String)

    var errorDescription: String? {
        switch self {
        case .builtIn(let name):
            "Plooperator has a built-in profile for the \(name) and keeps using it, so you don't need a VIA definition for it."
        }
    }
}

/// Persists VIA definition files the user imported, in
/// `~/Library/Application Support/Plooperator/Definitions`.
enum ProfileStore {
    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Plooperator/Definitions", directoryHint: .isDirectory)
    }

    static func loadImported() -> [DeviceProfile] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { try? VIADefinitionParser.profile(fromJSON: Data(contentsOf: $0)) }
    }

    /// Validates a VIA definition and keeps a copy so it is available on the next launch.
    static func importDefinition(from url: URL) throws -> DeviceProfile {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let profile = try VIADefinitionParser.profile(fromJSON: data)
        if let builtIn = DeviceProfile.builtIn(coveringDevicesOf: profile) {
            throw ProfileImportError.builtIn(builtIn.name)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = String(format: "%04x-%04x.json", profile.vendorID, profile.productIDs.first ?? 0)
        try data.write(to: directory.appending(path: name), options: .atomic)
        return profile
    }
}
