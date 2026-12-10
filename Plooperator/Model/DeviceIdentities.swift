/// Follows physical devices across replugs, for what Plooperator keeps per trackball while it runs
/// (unsaved macro edits).
///
/// A device that is unplugged and plugged in again comes back under a new registry ID. It keeps
/// its identity only when Plooperator can tell it is the same device: exactly one unplugged device
/// may be it (`HIDDeviceInfo.mayBeReplug`), and it is the only newly plugged-in device that may
/// be that one. Two trackballs of the same model without serial numbers can't be told apart, so
/// once both have been unplugged, each comes back with a new identity, and nothing kept for one
/// of them goes to the other.
///
/// Reconnecting a session (`AppModel.reconnect`) is less strict on purpose: a new session reads
/// everything from the device it opens, so picking the other of two identical trackballs shows
/// that one's real configuration, while a draft would carry edits to the wrong one.
struct DeviceIdentities {
    private struct Entry {
        let info: HIDDeviceInfo
        let identity: Int
    }

    /// Every device seen, by registry ID. Unplugged devices stay until they come back, so their
    /// replug can be recognised, or seen to be ambiguous.
    private var entries: [UInt64: Entry] = [:]
    private var nextIdentity = 0

    /// Records the devices plugged in now and recognises replugs among the new ones. Assumes, as
    /// IOKit reports it, that an unplugged device is gone before it comes back.
    mutating func update(present: [HIDDeviceInfo]) {
        let presentIDs = Set(present.map(\.id))
        let arrivals = present.filter { entries[$0.id] == nil }
        let gone = entries.values.filter { !presentIDs.contains($0.info.id) }
        for arrival in arrivals {
            let sources = gone.filter { arrival.mayBeReplug(of: $0.info) }
            if sources.count == 1, let source = sources.first,
               arrivals.filter({ $0.mayBeReplug(of: source.info) }).count == 1 {
                entries[source.info.id] = nil
                entries[arrival.id] = Entry(info: arrival, identity: source.identity)
            } else {
                entries[arrival.id] = Entry(info: arrival, identity: makeIdentity())
            }
        }
    }

    /// The device's identity, recording the device if `update` hasn't seen it.
    mutating func identity(of info: HIDDeviceInfo) -> Int {
        if let entry = entries[info.id] { return entry.identity }
        let identity = makeIdentity()
        entries[info.id] = Entry(info: info, identity: identity)
        return identity
    }

    /// The device last seen with `identity`, plugged in or not, so that what is kept for an
    /// unplugged trackball can name it.
    func device(withIdentity identity: Int) -> HIDDeviceInfo? {
        entries.values.first { $0.identity == identity }?.info
    }

    private mutating func makeIdentity() -> Int {
        defer { nextIdentity += 1 }
        return nextIdentity
    }
}
