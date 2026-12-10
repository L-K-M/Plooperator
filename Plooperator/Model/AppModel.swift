import Foundation
import IOKit
import Observation

/// App-wide state: which raw-HID devices are present, which one is being configured, and the
/// profiles that describe them.
@MainActor
@Observable
final class AppModel {
    let monitor = HIDDeviceMonitor()
    private(set) var session: DeviceSession?
    /// Profiles loaded from VIA definition files the user imported.
    private(set) var importedProfiles: [DeviceProfile] = []
    var selectedDeviceID: UInt64?
    /// Drives the "Import VIA Definition" file dialog.
    var isImportingDefinition = false
    /// A message for the user, shown as an alert.
    var alert: AppAlert?

    @ObservationIgnored private var started = false
    @ObservationIgnored private var identities = DeviceIdentities()

    var builtInProfiles: [DeviceProfile] { DeviceProfile.builtIn }

    func start() {
        guard !started else { return }
        started = true
        importedProfiles = ProfileStore.loadImported()
        monitor.onChange = { [weak self] in self?.devicesChanged() }
        monitor.start()
    }

    /// Built-in profiles come first: a VIA definition imported for the same device (by an
    /// earlier version, which allowed it) would lose their corrections.
    func profile(for info: HIDDeviceInfo) -> DeviceProfile? {
        builtInProfiles.first { $0.matches(vendorID: info.vendorID, productID: info.productID) }
            ?? importedProfiles.first { $0.matches(vendorID: info.vendorID, productID: info.productID) }
    }

    /// A key for the physical device that stays the same across reconnects, and across a replug
    /// when Plooperator can tell it's the same device (`DeviceIdentities`).
    func deviceIdentity(of info: HIDDeviceInfo) -> Int {
        identities.identity(of: info)
    }

    /// What to ask before quitting about macro drafts whose changes haven't been saved.
    func quitReview(drafts store: MacroDraftStore = .shared) -> QuitReview {
        let present = Set(supportedDevices.map { deviceIdentity(of: $0) })
        let connected = session.map { (session: $0, identity: deviceIdentity(of: $0.info)) }
        return QuitReview(drafts: store.drafts, connected: connected, present: present) { identity in
            guard let info = identities.device(withIdentity: identity) else { return "Trackball" }
            return profile(for: info)?.name ?? info.product
        }
    }

    /// Devices we know how to configure, then the rest.
    var supportedDevices: [HIDDeviceInfo] { monitor.devices.filter { profile(for: $0) != nil } }
    var unsupportedDevices: [HIDDeviceInfo] { monitor.devices.filter { profile(for: $0) == nil } }

    func connect(to deviceID: UInt64) {
        guard let info = monitor.devices.first(where: { $0.id == deviceID }),
              let profile = profile(for: info) else { return }
        if let session, session.id == deviceID, session.phase != .disconnected { return }
        session?.close()
        selectedDeviceID = deviceID
        guard let service = monitor.copyService(for: deviceID) else { return }
        defer { IOObjectRelease(service) }
        let connection: RawHIDConnection
        do {
            connection = try RawHIDConnection(service: service)
        } catch {
            alert = AppAlert(title: "Couldn't Open “\(profile.name)”", message: error.localizedDescription)
            return
        }
        let session = DeviceSession(info: info, profile: profile, connection: connection)
        session.onDisconnect = { [weak self] in self?.devicesChanged() }
        self.session = session
        Task { await session.start() }
    }

    func reconnect() {
        let previous = session?.info
        session?.close()
        session = nil
        if let previous, let device = presentDevice(matching: previous) {
            connect(to: device.id)
        } else if let id = selectedDeviceID, monitor.devices.contains(where: { $0.id == id }) {
            connect(to: id)
        } else {
            devicesChanged()
        }
    }

    /// The device itself if it is still present, or else the same physical device after a replug.
    private func presentDevice(matching info: HIDDeviceInfo) -> HIDDeviceInfo? {
        monitor.devices.first { $0.id == info.id } ?? monitor.devices.first { isReplug(of: info, $0) }
    }

    private func isReplug(of info: HIDDeviceInfo, _ candidate: HIDDeviceInfo) -> Bool {
        candidate.mayBeReplug(of: info)
    }

    func importDefinition(from url: URL) throws -> DeviceProfile {
        let profile = try ProfileStore.importDefinition(from: url)
        importedProfiles.removeAll { $0.id == profile.id }
        importedProfiles.append(profile)
        devicesChanged()
        return profile
    }

    func finishImportingDefinition(_ result: Result<URL, Error>) {
        do {
            let profile = try importDefinition(from: result.get())
            let present = monitor.devices.first { profile.matches(vendorID: $0.vendorID, productID: $0.productID) }
            if let present, session?.id != present.id {
                connect(to: present.id)
            }
            alert = AppAlert(title: "Definition Imported",
                             message: present == nil
                                ? "Plooperator will use the layout for “\(profile.name)” when that device is connected."
                                : "Plooperator now uses this layout for “\(profile.name)”.")
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            alert = AppAlert(title: "Couldn't Import the Definition", message: error.localizedDescription)
        }
    }

    /// Picks a device to show when nothing is selected, and reconnects a replugged device.
    private func devicesChanged() {
        let present = monitor.devices
        identities.update(present: present)
        if let session {
            switch session.phase {
            case .disconnected, .failed:
                // Only a new registry entry counts: the old one can still be listed for a moment
                // after the connection has noticed the removal.
                if let again = present.first(where: { isReplug(of: session.info, $0) }) {
                    connect(to: again.id)
                }
            case .connecting, .ready:
                break
            }
            return
        }
        // Connect on our own only to devices the user has vouched for: Ploopy devices Plooperator
        // knows, then devices whose VIA definition the user imported. Other QMK boards may speak
        // a different raw-HID protocol, so they are only contacted when the user asks.
        let candidate = present.first { $0.vendorID == DeviceProfile.ploopyVendorID && profile(for: $0) != nil }
            ?? present.first { device in
                importedProfiles.contains { $0.matches(vendorID: device.vendorID, productID: device.productID) }
            }
        if let candidate {
            connect(to: candidate.id)
        }
    }
}

struct AppAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
