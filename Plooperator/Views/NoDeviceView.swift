import SwiftUI

/// Shown while no supported device is connected.
struct NoDeviceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            ContentUnavailableView {
                Label("Connect Your Ploopy Trackball", systemImage: "cable.connector")
            } description: {
                Text("Plug the trackball in with its USB cable. Plooperator finds it automatically. It works with Ploopy devices whose firmware supports VIA, which the A+ does out of the box.")
            } actions: {
                Button("Import VIA Definition…") { model.isImportingDefinition = true }
                    .help("A VIA definition is a JSON file that describes a device's buttons and layout. Choose one for a device Plooperator doesn't know yet; Plooperator keeps a copy for next time.")
            }
            .frame(maxHeight: 320)

            if !model.unsupportedDevices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Other configurable devices")
                            .font(.headline)
                        InfoTip("The numbers after the maker are each device's USB vendor and product ID. A VIA definition works only for the device whose IDs it lists.")
                    }
                    Text("These devices speak the raw-HID protocol VIA uses, but Plooperator has no layout for them. Import their VIA definition to configure them here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(model.unsupportedDevices) { device in
                        HStack {
                            Image(systemName: "keyboard")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading) {
                                Text(device.product.isEmpty ? "Unknown device" : device.product)
                                Text(String(format: "%@ · %04X:%04X", device.manufacturer.isEmpty ? "Unknown maker" : device.manufacturer,
                                            device.vendorID, device.productID))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 460, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
