#if DEBUG
import AppKit

/// Debug builds only: `-PlooperatorQuitTest YES` checks, in the running app, the questions
/// Plooperator asks before quitting with unsaved macro changes. It never writes to the trackball,
/// and while it runs, Save in a quit question saves nothing (`QuitAlert`).
///
/// Once the trackball is read, it adds a Wait step to the last macro in Plooperator's draft
/// (nothing is saved) and clicks the window's close button. The question must offer Save, Cancel
/// and Don't Save, with Save for Return, and Escape must keep Plooperator open and bring the window
/// back. It then quits, with ⌘Q if Plooperator is active and with `terminate(_:)` if it isn't
/// (`chooseQuit()`), and cancels with Escape again: AppKit's wait for the answer must end at
/// once, or the next request to quit would quit without asking. After the same edit for a
/// made-up unplugged trackball, it quits again: Plooperator must ask whether to review two
/// trackballs (Return: Review Changes), Review Changes must ask about the connected one, and ⌘D
/// (Don't Save) must go on to the unplugged one, which offers only Discard Changes and Cancel
/// and no button for Return. Discard Changes then quits. Escape and ⌘D are sent to the alert's
/// window as key events; Return needs the keyboard, so the test checks the window's default
/// button (`NSWindow.defaultButtonCell`) instead.
///
/// For each alert it prints `quittest: window N`, the text, the buttons with their keys and the
/// default button, then waits 2.5 s. With `-PlooperatorQuitTestPictures DIRECTORY` it also saves a
/// picture of each alert there, drawn in the app; `screencapture -l N` only gets a blank image of
/// an alert. Alerts come to the front without activating Plooperator, so another app keeps the
/// keyboard. The exit status is 0 only if every check passed, after `finished with 0 failure(s)`;
/// quitting any earlier fails the test.
///
/// It drives the app from a detached task through run loop blocks: while an alert is up, its
/// modal loop runs inside a main-actor task, and no other main-actor task runs.
enum DebugQuitTest {
    @MainActor static var isRequested: Bool { UserDefaults.standard.bool(forKey: "PlooperatorQuitTest") }
    @MainActor private static var hasStarted = false
    @MainActor private static var hasPassed = false

    /// `DeviceIdentities` counts from 0, so no trackball has this identity.
    private static let madeUpIdentity = -1

    @MainActor
    static func start(model: AppModel) {
        guard isRequested, !hasStarted else { return }
        hasStarted = true
        // AppKit exits with status 0. Quitting before every check passed, such as without asking,
        // fails the test.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                if !hasPassed { fail("Plooperator quit before every check passed") }
            }
        }
        Task.detached { await run(model) }
    }

    private static func run(_ model: AppModel) async {
        var failures = 0
        func check(_ passed: Bool, _ what: String) {
            report("\(passed ? "ok" : "FAILED"): \(what)")
            if !passed { failures += 1 }
        }
        let saveQuestion: Set = ["Save", "Cancel", "Don't Save"]

        guard await wait(seconds: 20, until: { model.session?.phase == .ready }) else {
            return fail("the trackball wasn't read within 20 s")
        }
        let name = await onMain { model.session?.profile.name ?? "?" }
        check(await onMain { addUnsavedStep(model, identity: nil) }, "added an unsaved step to the draft")

        perform { mainWindow()?.standardWindowButton(.closeButton)?.performClick(nil) }
        guard let closing = await question(after: nil) else { return fail("closing the window asked nothing") }
        check(closing.text.contains(name), "the question names “\(name)”")
        check(closing.buttons == saveQuestion, "it offers Save, Cancel and Don't Save")
        check(closing.defaultButton == "Save", "Return chooses Save")
        check(await press(.escape), "pressed Escape")
        check(await wait(seconds: 5, until: { NSApp.modalWindow == nil && mainWindow() != nil }),
              "Escape keeps Plooperator open and brings the window back")

        // Cancelled with the window open, so that no window events reach Plooperator afterwards: in
        // the background, nothing but `endWaitingForTerminateReply()` ends AppKit's wait.
        let quitWay = await onMain { chooseQuit() }
        check(quitWay != nil, "quit with \(quitWay ?? "the menu item, which wasn't found")")
        guard let quitting = await question(after: closing) else { return fail("quitting asked nothing") }
        check(quitting.text.contains(name) && quitting.buttons == saveQuestion, "it asks about “\(name)” with Save")
        check(await press(.escape), "pressed Escape")
        check(await wait(seconds: 5, until: { NSApp.modalWindow == nil }), "Escape keeps Plooperator open")
        check(await wait(seconds: 0.5, until: { !isQuitPending() }), "the cancelled quit is over, so the next one asks again")
        if await onMain({ NSApp.isActive }) {
            report("note: Plooperator is active, and its events may end AppKit's wait without `endWaitingForTerminateReply()`. "
                + "To check that it ends the wait, run the test with another app in front.")
        }

        check(await onMain { addUnsavedStep(model, identity: madeUpIdentity) }, "added an unsaved step for an unplugged trackball")
        check(await onMain { chooseQuit() } != nil, "quit again")
        guard let overview = await question(after: quitting) else { return fail("quitting again asked nothing") }
        check(overview.text.contains("2 trackballs"), "it asks whether to review 2 trackballs")
        check(overview.buttons == ["Review Changes…", "Cancel", "Discard Changes"], "it offers Review Changes, Cancel and Discard Changes")
        check(overview.defaultButton == "Review Changes…", "Return chooses Review Changes")
        perform { button("Review Changes…")?.performClick(nil) }
        guard let connected = await question(after: overview) else { return fail("Review Changes asked nothing more") }
        check(connected.text.contains(name) && connected.buttons == saveQuestion, "Review Changes asks about “\(name)” with Save")
        check(await press(.commandD), "pressed ⌘D")
        guard let unplugged = await question(after: connected) else {
            return fail("⌘D asked nothing about the unplugged trackball")
        }
        check(unplugged.text.contains("unplugged") && unplugged.buttons == ["Discard Changes", "Cancel"],
              "⌘D doesn't save: it asks about the unplugged trackball, without Save")
        check(unplugged.defaultButton == nil, "Return doesn't discard the changes: the alert has no default button")

        report("finished with \(failures) failure(s)")
        // Quitting without answering saves nothing either.
        guard failures == 0 else { exit(1) }
        perform {
            hasPassed = true
            button("Discard Changes")?.performClick(nil)
        }
        try? await Task.sleep(for: .seconds(10))
        fail("Plooperator didn't quit after Discard Changes")
    }

    // MARK: The app

    /// Adds a Wait step to the last macro of a trackball's draft: the connected trackball's, or
    /// the one for `identity`, started from the connected trackball's macros.
    @MainActor
    private static func addUnsavedStep(_ model: AppModel, identity: Int?) -> Bool {
        guard let session = model.session, session.phase == .ready, let last = session.macros.indices.last else {
            return false
        }
        let present = Set(model.supportedDevices.map { model.deviceIdentity(of: $0) })
        let draft = MacroDraftStore.shared.draft(for: identity ?? model.deviceIdentity(of: session.info), present: present)
        draft.sync(with: session.macros)
        guard draft.macros.indices.contains(last) else { return false }
        draft.macros[last].append(MacroDraftStep(.delay(100)))
        return draft.hasChanges(comparedTo: session.macros)
    }

    /// Whether AppKit's `terminate(_:)` is still waiting for its answer, further up the main
    /// thread's stack. A request to quit made meanwhile quits at once, without asking.
    @MainActor
    private static func isQuitPending() -> Bool {
        Thread.callStackSymbols.contains { $0.contains("[NSApplication _shouldTerminate]") }
    }

    @MainActor
    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && !($0 is NSPanel) && $0.contentView != nil }
    }

    /// Asks Plooperator to quit, and returns how: while Plooperator is active, with the app menu's
    /// ⌘Q item, as a click on it would; in the background, where its app menu does nothing, with
    /// `terminate(_:)`, which Quit in the Dock leads to.
    @MainActor
    private static func chooseQuit() -> String? {
        guard NSApp.isActive else {
            performFromTimer { NSApp.terminate(nil) }
            return "terminate(_:), as Quit in the Dock does while Plooperator is in the background"
        }
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: { $0.keyEquivalent == "q" && $0.keyEquivalentModifierMask == .command })
        else { return nil }
        let title = menu.items[index].title
        performFromTimer { menu.performActionForItem(at: index) }
        return "the menu item “\(title)”"
    }

    private struct Question: Sendable {
        let window: Int
        let text: String
        let buttons: Set<String>
        /// The button Return clicks (`NSWindow.defaultButtonCell`), if any.
        let defaultButton: String?
    }

    /// Waits for an alert other than `previous`, brings it to the front without activating
    /// Plooperator, reports it, and leaves it up for 2.5 s, long enough to capture it.
    private static func question(after previous: Question?) async -> Question? {
        guard await wait(seconds: 10, until: { NSApp.modalWindow.map { $0.windowNumber != previous?.window } ?? false }) else {
            return nil
        }
        let found = await onMain { () -> (Question, String)? in
            guard let window = NSApp.modalWindow, let content = window.contentView else { return nil }
            window.orderFrontRegardless()
            var texts: [String] = []
            var buttons: [NSButton] = []
            collect(in: content, texts: &texts, buttons: &buttons)
            // Reported top to bottom, right to left, in window coordinates.
            let frames = Dictionary(uniqueKeysWithValues: buttons.map { (ObjectIdentifier($0), $0.convert($0.bounds, to: nil)) })
            buttons.sort { first, second in
                let (a, b) = (frames[ObjectIdentifier(first)]!, frames[ObjectIdentifier(second)]!)
                return (a.midY, a.midX) > (b.midY, b.midX)
            }
            let keys = buttons.map { "\($0.title) (\(keyName($0)))" }.joined(separator: ", ")
            let question = Question(window: window.windowNumber, text: texts.joined(separator: " | "),
                                    buttons: Set(buttons.map(\.title)), defaultButton: window.defaultButtonCell?.title)
            let picture = savePicture(of: window).map { " | picture: \($0)" } ?? ""
            return (question, "window \(window.windowNumber): \(question.text) | buttons: \(keys) | "
                + "default button: \(question.defaultButton ?? "none") | Plooperator active: \(NSApp.isActive)\(picture)")
        }
        guard let found else { return nil }
        let (question, description) = found
        report(description)
        try? await Task.sleep(for: .seconds(2.5))
        return question
    }

    @MainActor private static var pictureCount = 0

    /// With `-PlooperatorQuitTestPictures DIRECTORY`, draws the alert's layers over the window
    /// background color into a PNG there, and returns its path. (`screencapture -l` gets a blank
    /// image of an alert, and `cacheDisplay` leaves out its text.)
    @MainActor
    private static func savePicture(of window: NSWindow) -> String? {
        guard let directory = UserDefaults.standard.string(forKey: "PlooperatorQuitTestPictures"),
              let layer = window.contentView?.superview?.layer,
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        let scale = window.backingScaleFactor
        let size = layer.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            context.setFillColor(NSColor.windowBackgroundColor.cgColor)
        }
        context.fill(CGRect(origin: .zero, size: size))
        layer.render(in: context)
        guard let image = context.makeImage() else { return nil }
        pictureCount += 1
        let url = URL(fileURLWithPath: directory).appendingPathComponent("quit-question-\(pictureCount).png")
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              (try? png.write(to: url)) != nil
        else { return nil }
        return url.path
    }

    @MainActor
    private static func collect(in view: NSView, texts: inout [String], buttons: inout [NSButton]) {
        if let button = view as? NSButton, !button.title.isEmpty {
            buttons.append(button)
        } else if let field = view as? NSTextField, !field.stringValue.isEmpty {
            texts.append(field.stringValue)
        }
        for subview in view.subviews { collect(in: subview, texts: &texts, buttons: &buttons) }
    }

    @MainActor
    private static func keyName(_ button: NSButton) -> String {
        switch button.keyEquivalent {
        case "": "no key"
        case "\r": "Return"
        case "\u{1B}": "Escape"
        case let key: (button.keyEquivalentModifierMask.contains(.command) ? "⌘" : "") + key.uppercased()
        }
    }

    @MainActor
    private static func button(_ title: String) -> NSButton? {
        guard let content = NSApp.modalWindow?.contentView else { return nil }
        var texts: [String] = []
        var buttons: [NSButton] = []
        collect(in: content, texts: &texts, buttons: &buttons)
        return buttons.first { $0.title == title }
    }

    /// Keys that buttons take as key equivalents. (Return clicks the window's default button,
    /// which needs the keyboard; the test checks which button that is instead.)
    private enum Key {
        case escape, commandD

        var characters: String {
            switch self {
            case .escape: "\u{1B}"
            case .commandD: "d"
            }
        }

        /// The virtual key code (`kVK_Escape`, `kVK_ANSI_D`).
        var code: UInt16 {
            switch self {
            case .escape: 53
            case .commandD: 2
            }
        }
    }

    /// Sends a key-down to the alert's window as AppKit would if it had the keyboard: first as a
    /// key equivalent, then as a key press. Returns whether an alert was up.
    private static func press(_ key: Key) async -> Bool {
        await onMain {
            guard let window = NSApp.modalWindow,
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                               modifierFlags: key == .commandD ? .command : [],
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: key.characters, charactersIgnoringModifiers: key.characters,
                                               isARepeat: false, keyCode: key.code)
            else { return false }
            if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
            return true
        }
    }

    // MARK: Plumbing

    /// Polls `condition` on the main thread every 100 ms.
    private static func wait(seconds: Double, until condition: @escaping @Sendable @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if await onMain(condition) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func onMain<T: Sendable>(_ body: @escaping @Sendable @MainActor () -> T) async -> T {
        await withCheckedContinuation { continuation in
            perform { continuation.resume(returning: body()) }
        }
    }

    /// Runs `body` on the main thread in a run loop block. Those run in every common mode, the
    /// modal panel mode of alerts included, even while the main queue is held up.
    private static func perform(_ body: @escaping @Sendable @MainActor () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { body() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// Runs `body` on the main thread from a run loop timer, as AppKit runs its check after the
    /// last window closes. Quitting runs run loops of its own until the questions are answered;
    /// started from a run loop block, it would hold up the blocks scheduled with it, the test's
    /// next ones among them.
    private static func performFromTimer(_ body: @escaping @Sendable @MainActor () -> Void) {
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 0, 0, 0) { _ in
            MainActor.assumeIsolated { body() }
        }
        CFRunLoopAddTimer(CFRunLoopGetMain(), timer, .commonModes)
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private static func report(_ line: String) {
        FileHandle.standardOutput.write(Data("quittest: \(line)\n".utf8))
    }

    private static func fail(_ reason: String) {
        report("FAILED: \(reason)")
        exit(1)
    }
}
#endif
