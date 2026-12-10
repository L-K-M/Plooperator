import Carbon.HIToolbox
import Foundation
import Observation

/// The Mac's current keyboard layout, for labeling keys and naming shortcuts the way the layout
/// does. Reading a layout takes thousands of `UCKeyTranslate` calls, so it is read once, on first
/// use, and again whenever macOS switches input sources, not from view bodies. Views and
/// describers read `layout`, so they update when it changes.
@MainActor
@Observable
final class KeyboardLayoutMonitor {
    static let shared = KeyboardLayoutMonitor()

    /// What macOS types with now, or nil if macOS has no key layout data for it; keys are then
    /// labeled as on a U.S. keyboard. What its keys type while ⌘ is held is in `CommandKeyMaps`.
    private(set) var layout: KeyboardLayoutMap? = nil

    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    private init() {
        refresh()
        // While the app is inactive, AppKit holds distributed notifications back and delivers the
        // last one when the app is active again.
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Reads the current layout from macOS again. What its keys type while ⌘ is held is read
    /// first, so that anything that updates with `layout` finds it.
    func refresh() {
        let map = KeyboardLayoutMap.current()
        if let map, let source = Self.source(identifier: map.identifier) {
            CommandKeyMaps.read(source: source)
        }
        layout = map
    }

    private static func source(identifier: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: identifier] as CFDictionary
        let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]
        return sources?.first
    }
}
