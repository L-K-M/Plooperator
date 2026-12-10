import Foundation
import IOKit
import Observation

/// App-wide state: which raw-HID devices are present, which one is being configured, and the
/// profiles that describe them.
@MainActor
@Observable
final class AppModel {
    /// Makes a connection to a device without opening it (`DeviceSession.start()` opens it).
    /// Returns nil if IOKit has no service for the device, and throws if it can't make the
    /// device; either way, the device has gone.
    typealias ConnectionMaker = @MainActor (_ deviceID: UInt64) throws -> (any DeviceConnection)?

    let monitor: HIDDeviceMonitor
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
    /// Nil in the app, which makes raw-HID connections (`connection(to:)`).
    @ObservationIgnored private let makeConnection: ConnectionMaker?

    /// Tests pass a monitor that lists fake devices, and make fake connections to them.
    init(monitor: HIDDeviceMonitor = HIDDeviceMonitor(), makeConnection: ConnectionMaker? = nil) {
        self.monitor = monitor
        self.makeConnection = makeConnection
    }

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

    /// Connects to a device, closing the session it replaces.
    ///
    /// A failed attempt leaves the window truthful. When no connection can be made, IOKit has no
    /// device for the entry any more: the device has gone, though it can be listed for a moment
    /// after. The window then stays as it is, and an alert says what failed: a working session
    /// stays open and selected, and a trackball that went away still shows as disconnected. A
    /// trackball that is plugged in but can't be opened (another app holds it, say) gets a
    /// session that shows the failure, with Try Again. So does one that goes away between the
    /// connection being made and opened.
    ///
    /// - Returns: Whether the window now shows the device: false if it isn't listed or
    ///   supported, or no connection to it can be made.
    @discardableResult
    func connect(to deviceID: UInt64) -> Bool {
        guard let info = monitor.devices.first(where: { $0.id == deviceID }),
              let profile = profile(for: info) else { return false }
        if let session, session.id == deviceID, session.phase != .disconnected { return true }
        let connection: any DeviceConnection
        do {
            guard let made = try self.connection(to: deviceID) else {
                throw HIDConnectionError.deviceUnavailable
            }
            connection = made
        } catch {
            alert = AppAlert(title: "Couldn't Open “\(profile.name)”", message: error.localizedDescription)
            return false
        }
        // Closed only now, and before the new session's `start()` opens its connection, so that
        // one client at a time talks to a trackball.
        session?.close()
        selectedDeviceID = deviceID
        let session = DeviceSession(info: info, profile: profile, connection: connection)
        session.onDisconnect = { [weak self] in self?.devicesChanged() }
        self.session = session
        Task { await session.start() }
        return true
    }

    /// A connection to the device, not opened yet: nil if IOKit has no service for it.
    ///
    /// - Throws: If IOKit can't make the device (`RawHIDConnection(service:)`), as happens when
    ///   it has gone.
    private func connection(to deviceID: UInt64) throws -> (any DeviceConnection)? {
        if let makeConnection { return try makeConnection(deviceID) }
        guard let service = monitor.copyService(for: deviceID) else { return nil }
        defer { IOObjectRelease(service) }
        return try RawHIDConnection(service: service)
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
            // `connect(to:)` fails here only if the device has gone, though it is still listed.
            let shown = present.map { session?.id == $0.id || connect(to: $0.id) } ?? false
            alert = AppAlert(title: "Definition Imported",
                             message: shown
                                ? "Plooperator now uses this layout for “\(profile.name)”."
                                : "Plooperator will use the layout for “\(profile.name)” when that device is connected.")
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
