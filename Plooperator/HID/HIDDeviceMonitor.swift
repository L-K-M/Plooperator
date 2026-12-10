import Foundation
import IOKit.hid
import Observation

/// Identity and descriptive properties of one QMK raw-HID (VIA) interface.
struct HIDDeviceInfo: Identifiable, Hashable, Sendable {
    /// IORegistry entry ID of the HID interface. Stable while the device stays plugged in.
    let id: UInt64
    let vendorID: Int
    let productID: Int
    /// USB `bcdDevice`, e.g. 0x0100 for "1.0.0".
    let versionNumber: Int
    let product: String
    let manufacturer: String
    let serialNumber: String?
    let locationID: Int?
    let transport: String?

    var vendorProductID: UInt32 { UInt32(vendorID & 0xFFFF) << 16 | UInt32(productID & 0xFFFF) }

    var versionString: String {
        let major = (versionNumber >> 8) & 0xFF
        let minor = (versionNumber >> 4) & 0x0F
        let patch = versionNumber & 0x0F
        return "\(major).\(minor).\(patch)"
    }

    /// Whether `other` may be this device plugged in again. A replug gives a device a new
    /// registry ID, so it is recognised by model and serial number (by model alone if it has no
    /// serial number, which can't tell two devices of the same model apart).
    func mayBeReplug(of other: HIDDeviceInfo) -> Bool {
        id != other.id && vendorID == other.vendorID && productID == other.productID
            && serialNumber == other.serialNumber
    }
}

/// Watches for QMK raw-HID interfaces (usage page 0xFF60, usage 0x61) being plugged in and out.
///
/// The manager only enumerates; it never opens devices. I/O goes through `RawHIDConnection`,
/// which creates its own `IOHIDDevice` for the same IOKit service so that its dispatch-queue
/// scheduling cannot collide with this manager's run-loop scheduling.
@MainActor
@Observable
final class HIDDeviceMonitor {
    static let rawHIDUsagePage = 0xFF60
    static let rawHIDUsage = 0x61

    private(set) var devices: [HIDDeviceInfo] = []
    /// Called after `devices` changed.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var manager: IOHIDManager?
    @ObservationIgnored private var handles: [UInt64: IOHIDDevice] = [:]

    /// `devices` lists what IOKit reports once `start()` has run. Tests list fake devices up
    /// front instead; no IOKit service backs those, so `copyService(for:)` finds none.
    init(devices: [HIDDeviceInfo] = []) {
        self.devices = devices
    }

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: Self.rawHIDUsagePage,
            kIOHIDDeviceUsageKey as String: Self.rawHIDUsage,
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

        // The monitor lives for the whole app session (it is owned by the app model), so an
        // unretained context pointer is safe; `stop()` unschedules before any teardown.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let monitor = Unmanaged<HIDDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.deviceAppeared(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let monitor = Unmanaged<HIDDeviceMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.deviceDisappeared(device) }
        }, context)
        // Callbacks arrive on the main run loop, i.e. on the main actor.
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = manager
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = nil
        handles.removeAll()
        devices.removeAll()
    }

    /// The IOKit service backing a monitored device, retained for the caller (who must
    /// `IOObjectRelease` it), or `nil` if the device has gone away.
    func copyService(for id: UInt64) -> io_service_t? {
        guard let device = handles[id] else { return nil }
        let service = IOHIDDeviceGetService(device)
        guard service != IO_OBJECT_NULL else { return nil }
        IOObjectRetain(service)
        return service
    }

    private func deviceAppeared(_ device: IOHIDDevice) {
        guard let info = Self.info(for: device) else { return }
        handles[info.id] = device
        if let index = devices.firstIndex(where: { $0.id == info.id }) {
            devices[index] = info
        } else {
            devices.append(info)
            devices.sort { ($0.product, $0.id) < ($1.product, $1.id) }
        }
        onChange?()
    }

    private func deviceDisappeared(_ device: IOHIDDevice) {
        guard let id = Self.registryID(of: device) else { return }
        handles[id] = nil
        devices.removeAll { $0.id == id }
        onChange?()
    }

    private static func registryID(of device: IOHIDDevice) -> UInt64? {
        let service = IOHIDDeviceGetService(device)
        guard service != IO_OBJECT_NULL else { return nil }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return nil }
        return id
    }

    private static func info(for device: IOHIDDevice) -> HIDDeviceInfo? {
        guard let id = registryID(of: device) else { return nil }
        func int(_ key: String) -> Int? { (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue }
        func string(_ key: String) -> String? {
            let value = IOHIDDeviceGetProperty(device, key as CFString) as? String
            return value?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        guard let vendorID = int(kIOHIDVendorIDKey), let productID = int(kIOHIDProductIDKey) else { return nil }
        return HIDDeviceInfo(
            id: id,
            vendorID: vendorID,
            productID: productID,
            versionNumber: int(kIOHIDVersionNumberKey) ?? 0,
            product: string(kIOHIDProductKey) ?? String(format: "USB device %04X:%04X", vendorID, productID),
            manufacturer: string(kIOHIDManufacturerKey) ?? "",
            serialNumber: string(kIOHIDSerialNumberKey),
            locationID: int(kIOHIDLocationIDKey),
            transport: string(kIOHIDTransportKey)
        )
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
