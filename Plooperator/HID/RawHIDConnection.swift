import Foundation
import IOKit.hid

enum HIDConnectionError: LocalizedError, Equatable {
    case deviceUnavailable
    case openFailed(IOReturn)
    case sendFailed(IOReturn)
    case timedOut
    case disconnected
    case closed

    var errorDescription: String? {
        switch self {
        case .deviceUnavailable: "The device is no longer available."
        case .openFailed(let code) where code == kIOReturnExclusiveAccess:
            // hidapi-based tools, including the VIA desktop app, seize the interface.
            "Another app is using the trackball's configuration interface. Quit VIA or any other keyboard configurator, then try again."
        case .openFailed(let code) where code == kIOReturnNotPermitted:
            "macOS didn't allow Plooperator to open the trackball (IOKit error \(String(format: "0x%08X", code)))."
        case .openFailed(let code): "Could not open the device (IOKit error \(String(format: "0x%08X", code)))."
        case .sendFailed(let code): "Could not send to the device (IOKit error \(String(format: "0x%08X", code)))."
        case .timedOut: "The device did not answer in time."
        case .disconnected: "The device was disconnected."
        case .closed: "The connection to the device was closed."
        }
    }
}

/// A request/response channel to a QMK raw-HID interface, as used by VIA.
///
/// QMK answers each 32-byte output report with exactly one 32-byte input report. The channel
/// therefore keeps one exchange in flight and queues the rest in FIFO order, so callers may use
/// it concurrently. A reply is only accepted if the exchange's `matches` predicate agrees, which
/// discards late replies to exchanges that already timed out.
///
/// Every IOKit call and every mutable property is confined to `queue`.
final class RawHIDConnection: @unchecked Sendable {
    static let reportSize = 32

    private final class Exchange: @unchecked Sendable {
        let report: [UInt8]
        let timeout: DispatchTimeInterval
        let matches: @Sendable ([UInt8]) -> Bool
        let continuation: CheckedContinuation<[UInt8], Error>
        var timer: DispatchWorkItem?

        init(report: [UInt8], timeout: DispatchTimeInterval,
             matches: @escaping @Sendable ([UInt8]) -> Bool,
             continuation: CheckedContinuation<[UInt8], Error>) {
            self.report = report
            self.timeout = timeout
            self.matches = matches
            self.continuation = continuation
        }
    }

    private enum State { case idle, open, closed(HIDConnectionError) }

    private let queue: DispatchQueue
    private let device: IOHIDDevice
    private let inputBuffer: UnsafeMutablePointer<UInt8>
    private let inputCapacity = 64
    private var bufferHandedToIOKit = false
    private var state: State = .idle
    private var waiting: [Exchange] = []
    private var current: Exchange?
    private var disconnectHandler: (@Sendable () -> Void)?

    /// Creates a connection for the given IOKit service. Does not take ownership of `service`.
    init(service: io_service_t) throws {
        guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
            throw HIDConnectionError.deviceUnavailable
        }
        self.device = device
        self.queue = DispatchQueue(label: "ch.lkmc.Plooperator.rawhid", qos: .userInitiated)
        self.inputBuffer = .allocate(capacity: inputCapacity)
        self.inputBuffer.initialize(repeating: 0, count: inputCapacity)
    }

    deinit {
        // Once registered with IOKit, the buffer is freed by the cancel handler instead.
        if !bufferHandedToIOKit { inputBuffer.deallocate() }
    }

    /// Opens the device and starts receiving reports. `onDisconnect` runs (on a private queue)
    /// if the device is unplugged while open.
    func open(onDisconnect: @escaping @Sendable () -> Void) throws {
        try queue.sync {
            guard case .idle = state else { return }
            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            guard result == kIOReturnSuccess else {
                state = .closed(.openFailed(result))
                throw HIDConnectionError.openFailed(result)
            }
            disconnectHandler = onDisconnect

            // Retained until the cancel handler runs, which IOKit guarantees happens after the
            // last callback, so the callbacks below can never see a dangling context.
            let context = Unmanaged.passRetained(self).toOpaque()
            let buffer: UnsafeMutablePointer<UInt8> = inputBuffer
            bufferHandedToIOKit = true

            IOHIDDeviceSetDispatchQueue(device, queue)
            IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, inputCapacity, { context, _, _, _, _, report, length in
                guard let context else { return }
                let connection = Unmanaged<RawHIDConnection>.fromOpaque(context).takeUnretainedValue()
                connection.received(Array(UnsafeBufferPointer(start: report, count: length)))
            }, context)
            IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
                guard let context else { return }
                Unmanaged<RawHIDConnection>.fromOpaque(context).takeUnretainedValue().removed()
            }, context)
            // Raw pointers aren't Sendable; carry them into the cancel block as integers.
            let contextBits = UInt(bitPattern: context)
            let bufferBits = UInt(bitPattern: buffer)
            IOHIDDeviceSetCancelHandler(device) {
                UnsafeMutablePointer<UInt8>(bitPattern: bufferBits)?.deallocate()
                if let context = UnsafeMutableRawPointer(bitPattern: contextBits) {
                    Unmanaged<RawHIDConnection>.fromOpaque(context).release()
                }
            }
            IOHIDDeviceActivate(device)
            state = .open
        }
    }

    /// Closes the connection. Pending and queued exchanges fail with `.closed`.
    func close() {
        queue.async { [self] in
            guard case .open = state else { return }
            shutDown(reason: .closed)
        }
    }

    /// Sends `request` (padded with zeros to 32 bytes) and returns the first input report for
    /// which `matches` returns true.
    func exchange(_ request: [UInt8], timeout: Duration = .seconds(1),
                  matches: @escaping @Sendable ([UInt8]) -> Bool) async throws -> [UInt8] {
        precondition(request.count <= Self.reportSize, "raw HID requests are at most 32 bytes")
        var report = request
        report.append(contentsOf: repeatElement(0, count: Self.reportSize - request.count))
        let components = timeout.components
        let milliseconds = Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
        let frozenReport = report
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                switch state {
                case .idle:
                    continuation.resume(throwing: HIDConnectionError.closed)
                case .closed(let reason):
                    continuation.resume(throwing: reason)
                case .open:
                    waiting.append(Exchange(report: frozenReport, timeout: .milliseconds(max(milliseconds, 1)),
                                            matches: matches, continuation: continuation))
                    startNextIfIdle()
                }
            }
        }
    }

    /// Sends a report without waiting for an answer (used right before the device reboots).
    func sendWithoutReply(_ request: [UInt8]) async throws {
        var report = request
        report.append(contentsOf: repeatElement(0, count: Self.reportSize - request.count))
        let frozenReport = report
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard case .open = state else {
                    continuation.resume(throwing: HIDConnectionError.closed)
                    return
                }
                let result = frozenReport.withUnsafeBufferPointer {
                    IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
                }
                if result == kIOReturnSuccess {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: HIDConnectionError.sendFailed(result))
                }
            }
        }
    }

    // MARK: - Queue-confined internals

    private func startNextIfIdle() {
        guard current == nil, case .open = state, !waiting.isEmpty else { return }
        let exchange = waiting.removeFirst()
        current = exchange

        let timer = DispatchWorkItem { [weak self, weak exchange] in
            guard let self, let exchange, self.current === exchange else { return }
            self.current = nil
            exchange.continuation.resume(throwing: HIDConnectionError.timedOut)
            self.startNextIfIdle()
        }
        exchange.timer = timer
        queue.asyncAfter(deadline: .now() + exchange.timeout, execute: timer)

        let result = exchange.report.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, $0.baseAddress!, $0.count)
        }
        if result != kIOReturnSuccess {
            timer.cancel()
            current = nil
            exchange.continuation.resume(throwing: HIDConnectionError.sendFailed(result))
            startNextIfIdle()
        }
    }

    private func received(_ report: [UInt8]) {
        guard let exchange = current, exchange.matches(report) else { return }
        exchange.timer?.cancel()
        current = nil
        exchange.continuation.resume(returning: report)
        startNextIfIdle()
    }

    private func removed() {
        guard case .open = state else { return }
        let handler = disconnectHandler
        shutDown(reason: .disconnected)
        handler?()
    }

    private func shutDown(reason: HIDConnectionError) {
        state = .closed(reason)
        disconnectHandler = nil
        if let exchange = current {
            exchange.timer?.cancel()
            current = nil
            exchange.continuation.resume(throwing: reason)
        }
        let pending = waiting
        waiting.removeAll()
        for exchange in pending { exchange.continuation.resume(throwing: reason) }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDDeviceCancel(device)
    }
}
