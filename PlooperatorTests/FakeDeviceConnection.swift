import Foundation
import Synchronization
@testable import Plooperator

/// A `DeviceConnection` for `DeviceSession` tests. Exchanges go to a `FakeVIAFirmware`; around
/// them it behaves like `RawHIDConnection`: exchanges fail with `.closed` before `open` and after
/// `close`, and with `.disconnected` once the test unplugs the device. Closing or unplugging
/// also fails the exchanges that are out, at once, and a request the firmware is holding then
/// never reaches it. Unplugging runs the handler the session passed to `open`, as IOKit's
/// removal callback does.
final class FakeDeviceConnection: DeviceConnection {
    enum State: Equatable {
        case idle
        case open
        case closed(HIDConnectionError)
    }

    let firmware: FakeVIAFirmware
    /// What `open` throws, if it should fail.
    private let openError: HIDConnectionError?
    private let shared = Mutex(Shared())

    private struct Shared {
        var state = State.idle
        var onDisconnect: (@Sendable () -> Void)?
        var openCalls = 0
        var closeCalls = 0
        var refusedRequests: [[UInt8]] = []
        /// Exchanges the firmware hasn't answered yet, by number.
        var pending: [Int: Pending] = [:]
        var exchangeCount = 0

        mutating func takePending() -> [Pending] {
            let taken = Array(pending.values)
            pending = [:]
            return taken
        }
    }

    /// An exchange that is out: where its answer goes, and the task that passes it to the firmware.
    private struct Pending {
        let reply: CheckedContinuation<[UInt8], Error>
        let forwarding: Task<Void, Never>
    }

    init(firmware: FakeVIAFirmware, openError: HIDConnectionError? = nil) {
        self.firmware = firmware
        self.openError = openError
    }

    var state: State { shared.withLock { $0.state } }
    var openCalls: Int { shared.withLock { $0.openCalls } }
    var closeCalls: Int { shared.withLock { $0.closeCalls } }
    /// Requests that were sent while the connection wasn't open, so the firmware never saw them.
    var refusedRequests: [[UInt8]] { shared.withLock { $0.refusedRequests } }

    func open(onDisconnect: @escaping @Sendable () -> Void) throws {
        try shared.withLock { shared in
            shared.openCalls += 1
            guard shared.state == .idle else { return }
            if let openError {
                shared.state = .closed(openError)
                throw openError
            }
            shared.state = .open
            shared.onDisconnect = onDisconnect
        }
    }

    func close() {
        let pending = shared.withLock { shared -> [Pending] in
            shared.closeCalls += 1
            guard shared.state == .open else { return [] }
            shared.state = .closed(.closed)
            shared.onDisconnect = nil
            return shared.takePending()
        }
        fail(pending, with: .closed)
    }

    /// Unplugs the device: the session's disconnect handler runs, the exchanges that are out
    /// fail, and so does every exchange from now on.
    ///
    /// `RawHIDConnection` fails the exchanges and calls the handler back to back on its queue,
    /// so in the app either can reach the session first. Here the handler goes first: the
    /// session learns of the unplugging before an operation that was out gets its error.
    func unplug() {
        let (handler, pending) = shared.withLock { shared -> ((@Sendable () -> Void)?, [Pending]) in
            guard shared.state == .open else { return (nil, []) }
            let handler = shared.onDisconnect
            shared.state = .closed(.disconnected)
            shared.onDisconnect = nil
            return (handler, shared.takePending())
        }
        handler?()
        fail(pending, with: .disconnected)
    }

    func exchange(_ request: [UInt8], timeout: Duration,
                  matches: @escaping @Sendable ([UInt8]) -> Bool) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { reply in
            let refusal = shared.withLock { shared -> HIDConnectionError? in
                switch shared.state {
                case .idle:
                    shared.refusedRequests.append(request)
                    return .closed
                case .closed(let reason):
                    shared.refusedRequests.append(request)
                    return reason
                case .open:
                    let number = shared.exchangeCount
                    shared.exchangeCount += 1
                    // Created under the lock, so its answer can't arrive before it is pending.
                    let forwarding = Task { [firmware] in
                        do {
                            let answer = try await firmware.exchange(request, timeout: timeout, matches: matches)
                            self.finishExchange(number, with: .success(answer))
                        } catch {
                            self.finishExchange(number, with: .failure(error))
                        }
                    }
                    shared.pending[number] = Pending(reply: reply, forwarding: forwarding)
                    return nil
                }
            }
            if let refusal { reply.resume(throwing: refusal) }
        }
    }

    /// Passes the firmware's answer on, unless closing or unplugging already failed the exchange.
    private func finishExchange(_ number: Int, with answer: Result<[UInt8], Error>) {
        let reply = shared.withLock { $0.pending.removeValue(forKey: number)?.reply }
        reply?.resume(with: answer)
    }

    private func fail(_ exchanges: [Pending], with error: HIDConnectionError) {
        for exchange in exchanges {
            exchange.forwarding.cancel()
            exchange.reply.resume(throwing: error)
        }
    }
}
