import SwiftUI

/// What the device is and what its firmware reports, with a button that makes it blink.
struct DeviceSummarySection: View {
    let session: DeviceSession
    let isEnabled: Bool

    var body: some View {
        Section("Device") {
            HStack(spacing: 12) {
                Image(systemName: "smallcircle.filled.circle")
                    .font(.system(size: 28))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.profile.name)
                        .font(.title3.weight(.semibold))
                    if !session.info.manufacturer.isEmpty {
                        Text(session.info.manufacturer)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 2)
            LabeledContent {
                Button("Blink Lights") {
                    Task { await session.identify() }
                }
                .disabled(!isEnabled)
            } label: {
                Text("Find this trackball")
                Text("Blinks its lights three times, so you can see which device this is.")
            }
            DeviceInfoRow("VIA protocol", "\(session.protocolVersion)",
                          info: "The version of VIA, the protocol Plooperator uses to read and change the trackball's buttons and macros. Plooperator needs version \(DeviceSession.minimumProtocolVersion) or later.")
            DeviceInfoRow("QMK keycodes", session.keycodesVersion.map(Backup.keycodesVersionString) ?? "Not reported",
                          info: "The trackball runs QMK firmware, which stores each button's action as a number called a keycode. This is the version of that numbering. Plooperator warns you before restoring a backup made with another version.")
            DeviceInfoRow("Layers", "\(session.layerCount)")
            // As on the Macros page: with no macros, Plooperator doesn't read the macro buffer.
            if session.macroCount > 0, session.macroBufferSize > 1 {
                DeviceInfoRow("Macros", "\(session.macroCount)",
                              info: "How many macros the trackball has room for, empty ones included. They all share the macro space below, and the Macros page shows how many bytes each step takes.")
                DeviceInfoRow("Macro space", MacroFormat.space(used: session.macroSpaceUsed,
                                                               capacity: session.macroBufferSize - 1))
            } else {
                DeviceInfoRow("Macros", "Not supported")
            }
            DeviceInfoRow("USB vendor ID", Self.hex(session.info.vendorID))
            DeviceInfoRow("USB product ID", Self.hex(session.info.productID))
            DeviceInfoRow("USB device version", session.info.versionString)
        }
    }

    private static func hex(_ value: Int) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return "0x" + String(repeating: "0", count: max(0, 4 - digits.count)) + digits
    }
}

/// A label and a value that can be selected and copied.
private struct DeviceInfoRow: View {
    let title: String
    let value: String
    /// What the label means, for an ⓘ after it.
    let info: String?

    init(_ title: String, _ value: String, info: String? = nil) {
        self.title = title
        self.value = value
        self.info = info
    }

    var body: some View {
        LabeledContent {
            Text(value)
                .textSelection(.enabled)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                if let info {
                    InfoTip(info)
                }
            }
        }
    }
}
