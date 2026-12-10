import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// An encoded backup on its way into a file chosen with the save panel.
struct BackupFile: Transferable {
    let data: Data
    /// The name the save panel suggests, e.g. "Ploopy A+ Trackball 2026-12-08.json".
    let suggestedName: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in file.data }
    }

    /// Files larger than this aren't backups; a backup of the A+ is about 10 KB.
    static let maximumSize = 4 * 1024 * 1024

    /// "<device name> <local date>.json", without characters that can't appear in file names.
    static func defaultName(deviceName: String, date: Date) -> String {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let name = String(deviceName.map { $0 == "/" || $0 == ":" ? "-" : $0 })
        return "\(name) \(day).json"
    }

    /// Reads a file the person picked, refusing anything too large to be a backup.
    static func contents(of url: URL) throws -> Data {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maximumSize {
            throw BackupError.notABackup
        }
        return try Data(contentsOf: url)
    }
}
