import Foundation
import Observation

/// A scroll direction, as the device sent it.
enum TestScrollDirection: CaseIterable, Hashable, Sendable {
    case up, down, left, right

    var name: String {
        switch self {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        }
    }

    /// SF Symbol name.
    var symbol: String { "arrow.\(name)" }
}

/// One line of the event log on the Test Buttons page.
struct TestLogEntry: Identifiable, Hashable, Sendable {
    enum Badge: Hashable, Sendable {
        /// A mouse button by number, drawn filled for a press.
        case mouseButton(Int, isDown: Bool)
        /// An SF Symbol.
        case symbol(String)
    }

    let id: Int
    let time: Date
    var badge: Badge
    var title: String
    /// The trackball buttons behind the event, if any.
    var detail: String?
    /// What VoiceOver announces when the entry appears; nil for entries it skips (releases).
    var announcement: String?
}

/// The state behind the Test Buttons page, fed by the test pad's events: which mouse buttons and
/// modifier keys are held, how often each button and scroll direction was used, the last key,
/// whether the pointer moves, and a short log.
@MainActor
@Observable
final class ButtonTester {
    /// Mouse buttons with an indicator on the page: QMK has MS_BTN1 to MS_BTN8.
    static let mouseButtonCount = 8
    /// Entries kept in the log.
    static let logLimit = 20

    /// Mouse buttons held right now (1 = left).
    private(set) var heldButtons: Set<Int> = []
    /// Presses per mouse button since the page opened or was cleared.
    private(set) var pressCounts: [Int: Int] = [:]
    /// Scroll steps per direction: one for each scroll event the device sent.
    private(set) var scrollCounts: [TestScrollDirection: Int] = [:]
    private(set) var lastScrollDirection: TestScrollDirection?
    private(set) var heldModifiers: ModifierMask = []
    private(set) var lastKey: TestPadEvent.Key?
    private(set) var isPointerInside = false
    private(set) var isPointerMoving = false
    /// Points per second, updated a few times a second while the pointer moves.
    private(set) var pointerSpeed: Double = 0
    /// Whether the test pad has keyboard focus.
    private(set) var hasFocus = false
    /// Newest first.
    private(set) var log: [TestLogEntry] = []
    /// The newest entry with an announcement, for VoiceOver. Releases have none, so a press
    /// followed at once by its release is still announced.
    private(set) var announcedEntryID: Int?

    @ObservationIgnored private var nextEntryID = 0
    @ObservationIgnored private var scrollBurst: ScrollBurst?
    /// A modifier key that went down on its own. If it comes up with nothing pressed in between,
    /// it is logged like a key: that is what a trackball button set to ⌘, say, sends.
    @ObservationIgnored private var loneModifier: UInt8?
    @ObservationIgnored private var movement = Movement()
    @ObservationIgnored private var movementTask: Task<Void, Never>?

    /// "A", "A and B", "A, B and C". The page is in English whatever the Mac's language, so
    /// this doesn't use the system's list formatting.
    nonisolated static func list(_ items: [String], conjunction: String = "and") -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " \(conjunction) " + last
    }

    /// "Left", "Right", "Middle", "Back", "Forward", then "Button 6" and up.
    static func mouseButtonName(_ number: Int) -> String {
        switch number {
        case 1: "Left"
        case 2: "Right"
        case 3: "Middle"
        case 4: "Back"
        case 5: "Forward"
        default: "Button \(number)"
        }
    }

    func handle(_ event: TestPadEvent, sources: TestPadSources) {
        switch event.kind {
        case .mouseButton(let number, let isDown, let clickCount, let modifiers):
            // A press lands on the pad; a release can come after the pointer has left it.
            if isDown { setPointerInside(true) }
            mouseButton(number, isDown: isDown, clickCount: clickCount, modifiers: modifiers,
                        at: event.timestamp, sources: sources)
        case .scroll(let scroll):
            setPointerInside(true)
            scrolled(scroll, at: event.timestamp)
        case .pointerMoved(let distance, let isInside):
            setPointerInside(isInside)
            pointerMoved(by: distance)
        case .key(let key):
            keyPressed(key, at: event.timestamp, sources: sources)
        case .unknownKey(let keyCode, let modifiers):
            loneModifier = nil
            let title = "Key code \(keyCode)"
            append(.symbol("keyboard"), modifiers.isEmpty ? title : "\(title) with \(modifiers.symbols)", detail: nil,
                   at: event.timestamp,
                   announcement: modifiers.isEmpty ? title : "\(title) with \(Self.list(modifiers.names))")
        case .modifiers(let modifiers, let changedKey):
            modifiersChanged(modifiers, changedKey: changedKey, at: event.timestamp, sources: sources)
        case .pressedButtons(let mask):
            releaseButtons(notIn: mask)
        case .pointerInside(let inside):
            setPointerInside(inside)
        case .focus(let focused, let modifiers):
            if hasFocus != focused { hasFocus = focused }
            loneModifier = nil
            // Modifier keys only reach the pad while it has focus.
            setHeldModifiers(focused ? modifiers : [])
        }
    }

    /// Brings held buttons and modifier keys in line with the hardware, for changes that
    /// happened while the window wasn't listening. Pass no modifiers while it doesn't get keys.
    func resync(pressedButtons: Int, modifiers: ModifierMask) {
        releaseButtons(notIn: pressedButtons)
        loneModifier = nil
        setHeldModifiers(hasFocus ? modifiers : [])
    }

    /// Forgets the counts, the last key and the log. Buttons and keys still held stay lit.
    func clear(pressedButtons: Int, modifiers: ModifierMask) {
        pressCounts = [:]
        scrollCounts = [:]
        lastScrollDirection = nil
        lastKey = nil
        log = []
        scrollBurst = nil
        resync(pressedButtons: pressedButtons, modifiers: modifiers)
    }

    // MARK: Mouse buttons

    private func mouseButton(_ number: Int, isDown: Bool, clickCount: Int, modifiers: ModifierMask,
                             at timestamp: TimeInterval, sources: TestPadSources) {
        if isDown {
            loneModifier = nil
            heldButtons.insert(number)
            pressCounts[number, default: 0] += 1
        } else if heldButtons.contains(number) {
            heldButtons.remove(number)
        }
        let name = Self.mouseButtonName(number)
        let assigned = Self.list(sources.buttons(forMouseButton: number))
        let clicks = isDown ? Self.clickName(clickCount) : nil
        var title = "\(name) \(isDown ? "pressed" : "released")"
        if !modifiers.isEmpty { title += " with \(modifiers.symbols)" }
        if let clicks { title += " (\(clicks))" }

        var spoken = "\(name) pressed"
        if !modifiers.isEmpty { spoken += " with \(Self.list(modifiers.names))" }
        if number <= 5 { spoken += ", mouse button \(number)" }
        if let clicks { spoken += ", \(clicks)" }
        if !assigned.isEmpty { spoken += ", \(assigned)" }
        append(.mouseButton(number, isDown: isDown), title, detail: assigned.isEmpty ? nil : assigned,
               at: timestamp, announcement: isDown ? spoken : nil)
    }

    private static func clickName(_ count: Int) -> String? {
        switch count {
        case ..<2: nil
        case 2: "double-click"
        case 3: "triple-click"
        default: "\(count) clicks in a row"
        }
    }

    private func releaseButtons(notIn mask: Int) {
        let stillHeld = heldButtons.filter { (1...63).contains($0) && mask & (1 << ($0 - 1)) != 0 }
        if stillHeld != heldButtons { heldButtons = stillHeld }
    }

    // MARK: Scrolling

    /// Scroll events that follow each other within this many seconds share one log entry.
    private static let scrollBurstGap: TimeInterval = 0.8

    private struct ScrollBurst {
        let entryID: Int
        let isSmooth: Bool
        var counts: [TestScrollDirection: Int] = [:]
        var last: TimeInterval
    }

    private func scrolled(_ scroll: TestPadEvent.Scroll, at timestamp: TimeInterval) {
        // Momentum is macOS continuing a swipe, not something the device sent.
        guard !scroll.isMomentum else { return }
        var directions: [TestScrollDirection] = []
        if scroll.vertical != 0 { directions.append(scroll.vertical > 0 ? .up : .down) }
        if scroll.horizontal != 0 { directions.append(scroll.horizontal > 0 ? .right : .left) }
        guard let first = directions.first else { return }
        loneModifier = nil
        for direction in directions { scrollCounts[direction, default: 0] += 1 }
        if lastScrollDirection != first { lastScrollDirection = first }

        if var burst = scrollBurst, log.first?.id == burst.entryID, burst.isSmooth == scroll.isSmooth,
           !scroll.beginsGesture, timestamp - burst.last < Self.scrollBurstGap {
            for direction in directions { burst.counts[direction, default: 0] += 1 }
            burst.last = timestamp
            scrollBurst = burst
            let summary = Self.summary(of: burst)
            var entry = log[0]
            entry.badge = .symbol(summary.symbol)
            entry.title = summary.title
            entry.detail = summary.detail
            log[0] = entry
        } else {
            var burst = ScrollBurst(entryID: nextEntryID, isSmooth: scroll.isSmooth, last: timestamp)
            for direction in directions { burst.counts[direction, default: 0] += 1 }
            scrollBurst = burst
            let summary = Self.summary(of: burst)
            append(.symbol(summary.symbol), summary.title, detail: summary.detail, at: timestamp,
                   announcement: "Scrolling " + Self.list(directions.map(\.name)))
        }
    }

    private static func summary(of burst: ScrollBurst) -> (title: String, detail: String, symbol: String) {
        let used = TestScrollDirection.allCases.filter { burst.counts[$0, default: 0] > 0 }
        let title = "Scrolled " + list(used.map(\.name))
        var detail: String
        if used.count == 1 {
            let count = burst.counts[used[0], default: 0]
            detail = count == 1 ? "1 step" : "\(count) steps"
        } else {
            detail = used.map { "\(burst.counts[$0, default: 0]) \($0.name)" }.joined(separator: ", ")
        }
        if burst.isSmooth { detail += ", smooth scrolling" }
        let main = used.max { burst.counts[$0, default: 0] < burst.counts[$1, default: 0] } ?? .down
        return (title, detail, main.symbol)
    }

    // MARK: Keys

    private func keyPressed(_ key: TestPadEvent.Key, at timestamp: TimeInterval, sources: TestPadSources) {
        loneModifier = nil
        lastKey = key
        let found = sources.sources(for: key)
        let name = key.name
        let title = name.map { "\(key.combination) \($0)" } ?? key.combination
        let spoken = ([key.spoken] + (name.map { [$0] } ?? []) + found).joined(separator: ", ")
        append(.symbol("keyboard"), title, detail: found.isEmpty ? nil : found.joined(separator: ", "),
               at: timestamp, announcement: spoken)
    }

    private func modifiersChanged(_ modifiers: ModifierMask, changedKey: UInt8?, at timestamp: TimeInterval,
                                  sources: TestPadSources) {
        setHeldModifiers(modifiers)
        guard let changedKey else { return }
        if changedKey == Self.capsLock {
            // Caps Lock reports each press as its lock turning on or off.
            keyPressed(TestPadEvent.Key(modifiers: modifiers, usage: changedKey), at: timestamp, sources: sources)
            return
        }
        guard let flag = Self.modifier(forKey: changedKey) else { return }
        if modifiers.contains(flag) {
            // Down: it only counts as pressed alone if no other modifier is held with it.
            loneModifier = modifiers == flag ? changedKey : nil
        } else {
            let wasAlone = loneModifier == changedKey
            loneModifier = nil
            if wasAlone {
                keyPressed(TestPadEvent.Key(modifiers: [], usage: changedKey), at: timestamp, sources: sources)
            }
        }
    }

    private func setHeldModifiers(_ modifiers: ModifierMask) {
        if heldModifiers != modifiers { heldModifiers = modifiers }
    }

    /// HID usage of the Caps Lock key.
    private static let capsLock: UInt8 = 0x39

    /// The modifier a modifier key's usage stands for, left or right.
    private static func modifier(forKey usage: UInt8) -> ModifierMask? {
        switch usage {
        case 0xE0, 0xE4: .control
        case 0xE1, 0xE5: .shift
        case 0xE2, 0xE6: .option
        case 0xE3, 0xE7: .command
        default: nil
        }
    }

    // MARK: Pointer

    /// How often the speed readout updates, and how long without movement counts as still.
    private static let speedInterval: Duration = .milliseconds(150)
    private static let stillAfter: TimeInterval = 0.3

    private struct Movement {
        /// Points moved since `since`.
        var distance: Double = 0
        var since: TimeInterval = 0
        var last: TimeInterval = 0
    }

    private func setPointerInside(_ inside: Bool) {
        if isPointerInside != inside { isPointerInside = inside }
    }

    /// Movement events can come a thousand times a second, so they only add up here; a task
    /// publishes the speed a few times a second until the pointer stops. Times are when the
    /// events arrive, on the same clock the task reads.
    private func pointerMoved(by distance: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        movement.distance += distance
        movement.last = now
        guard movementTask == nil else { return }
        movement.since = now
        isPointerMoving = true
        movementTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: ButtonTester.speedInterval)
                guard let self, self.updateSpeed() else { return }
            }
        }
    }

    /// Publishes the speed since the last update. Returns false once the pointer has stopped.
    private func updateSpeed() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - movement.last < Self.stillAfter else {
            isPointerMoving = false
            pointerSpeed = 0
            movement = Movement()
            movementTask = nil
            return false
        }
        pointerSpeed = movement.distance / max(now - movement.since, 0.01)
        movement.distance = 0
        movement.since = now
        return true
    }

    // MARK: Log

    private func append(_ badge: TestLogEntry.Badge, _ title: String, detail: String?, at timestamp: TimeInterval,
                        announcement: String?) {
        // Event timestamps count from when the Mac started; turn them into clock times.
        let time = Date(timeIntervalSinceNow: timestamp - ProcessInfo.processInfo.systemUptime)
        log.insert(TestLogEntry(id: nextEntryID, time: time, badge: badge, title: title, detail: detail,
                                announcement: announcement), at: 0)
        if announcement != nil { announcedEntryID = nextEntryID }
        nextEntryID += 1
        if log.count > Self.logLimit { log.removeLast(log.count - Self.logLimit) }
    }
}
