import AppKit
import SwiftUI

extension AppDelegate {
    /// Asks before quitting while a trackball has macro changes that haven't been saved
    /// (`QuitReview`): on ⌘Q, Quit in the Dock, logging out, and closing the window.
    ///
    /// The questions and saves run in a task while AppKit waits for the answer
    /// (`.terminateLater`). AppKit meanwhile runs the main run loop in its modal panel mode,
    /// which serves the main queue, so the main actor goes on running, and a save gets its
    /// replies. A logout waits as well, and goes ahead if Plooperator quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The questions already up decide.
        guard !isReviewingQuit else { return .terminateCancel }
        let review = model.quitReview()
        guard !review.items.isEmpty else { return .terminateNow }
        isReviewingQuit = true
        Task {
            var review = review
            let quits = await review.run(ask: QuitAlert.ask)
            isReviewingQuit = false
            sender.reply(toApplicationShouldTerminate: quits)
            sender.endWaitingForTerminateReply()
            // Closing the window may have started the quit; bring the window back.
            if !quits { openMainWindow?() }
        }
        return .terminateLater
    }
}

private extension NSApplication {
    /// Ends AppKit's wait for `reply(toApplicationShouldTerminate:)`. AppKit waits in an event
    /// loop and looks at the reply only when an event arrives. Until then the quit stays
    /// pending, and another request to quit, such as Quit in the Dock while Plooperator is in the
    /// background, quits at once without asking. An empty event at the head of the queue ends
    /// the wait before any other event is handled.
    func endWaitingForTerminateReply() {
        guard let wakeUp = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0)
        else { return }
        postEvent(wakeUp, atStart: true)
    }
}

/// Shows `QuitReview`'s questions as app-modal alerts rather than sheets: closing the window is
/// one way to quit, so there may be no window to attach them to, and while Plooperator waits for an
/// answer, no menu command should change the trackball.
///
/// Until an alert is answered, no other main-actor task runs: the alert's modal loop runs inside
/// the review's task, and the main queue doesn't serve itself again from within one of its own
/// jobs.
@MainActor
enum QuitAlert {
    static func ask(_ prompt: QuitReview.Prompt) async -> QuitReview.Answer {
        let alert = NSAlert()
        alert.messageText = prompt.message
        alert.informativeText = prompt.information
        for button in prompt.buttons {
            let added = alert.addButton(withTitle: button.title)
            if button.isDestructive {
                added.hasDestructiveAction = true
                // NSAlert gives its first button the Return key.
                added.keyEquivalent = ""
            }
        }
        // Quit in the Dock and logging out reach Plooperator in the background.
        NSApp.activate()
        let answer = answer(to: alert.runModal(), in: prompt)
        #if DEBUG
        // The quit test answers every question itself, and never with Save. Should a key press or
        // click meant for another app choose Save meanwhile, nothing is written to the trackball.
        if DebugQuitTest.isRequested, answer == .save { return .cancel }
        #endif
        return answer
    }

    /// The answer of the button that ended the alert, as NSAlert numbers its buttons; Cancel for
    /// any other response.
    static func answer(to response: NSApplication.ModalResponse, in prompt: QuitReview.Prompt) -> QuitReview.Answer {
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return prompt.buttons.indices.contains(index) ? prompt.buttons[index].answer : .cancel
    }
}

extension View {
    /// Gives the app delegate the action that opens the main window, so that a quit cancelled
    /// after the window was closed brings it back.
    func lendsWindowOpener(to delegate: AppDelegate) -> some View {
        modifier(WindowOpenerLender(delegate: delegate))
    }
}

private struct WindowOpenerLender: ViewModifier {
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            delegate.openMainWindow = { [openWindow] in openWindow(id: AppDelegate.mainWindowID) }
        }
    }
}
