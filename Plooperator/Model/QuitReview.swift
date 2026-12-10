import Foundation

/// What Plooperator asks before it quits while a trackball's macro draft (`MacroDraftStore`) would
/// store different bytes than the trackball holds, and what each answer leads to. The app
/// delegate shows the questions as alerts (`QuitAlert`); the review carries out the saves.
///
/// - One trackball: Save, Don't Save or Cancel, as for a document. A draft that can't be saved
///   (its trackball is unplugged, Plooperator isn't connected to it, a step has an error, or the
///   trackball was flashed with firmware for another number of macros) gets only Discard
///   Changes or Cancel.
/// - Several: first whether to review them one by one, discard them all, or cancel, as for
///   several documents.
/// - A save the session refuses (the macros are too long, the firmware has no macros) or that
///   fails cancels the quit, and the next question says why.
///
/// A draft whose only edits store nothing (text made only of characters the keyboard layout has
/// no keys for) isn't asked about. Saving it would leave the trackball exactly as it is, so
/// quitting loses nothing the trackball could play, and the Macros page doesn't call it unsaved
/// or offer to save it either. `MacroDraftStore` still keeps it while Plooperator runs, which costs
/// nothing; a question when quitting would interrupt with only Discard Changes to offer.
@MainActor
struct QuitReview {
    /// A trackball whose draft would store different bytes than the trackball holds.
    @MainActor
    struct Item {
        let identity: Int
        let name: String
        let saving: Saving
        fileprivate let draft: MacroDraft
        /// The session that saves the draft; nil unless Plooperator has read the trackball and is
        /// still connected to it.
        fileprivate let session: DeviceSession?
    }

    /// Whether Save can store a draft, or why not.
    enum Saving: Equatable {
        case possible
        case unplugged
        /// The trackball is plugged in, but Plooperator is connected to another one, hasn't
        /// finished reading it, or couldn't read it.
        case notConnected
        /// A step has an error, so nothing can be saved until it is fixed.
        case hasErrors
        /// The trackball was flashed while Plooperator ran, and its firmware now has another number
        /// of macros than the draft, so the draft no longer fits it.
        case otherMacroCount(draft: Int, trackball: Int)
    }

    enum Question {
        /// Several trackballs have unsaved changes: review them one by one?
        case several(Int)
        case unsaved(Item)
        /// Saving was refused or failed, so Plooperator doesn't quit.
        case saveFailed(Item, reason: String)
    }

    enum Answer: Equatable {
        case reviewChanges, save, discard, cancel, ok
    }

    enum Step {
        case ask(Question)
        case save(Item)
        case quit
        case stay
    }

    /// The trackballs to ask about, in the order asked: the one Plooperator is connected to, then
    /// others that are plugged in, then unplugged ones.
    let items: [Item]
    /// Items not asked about yet.
    private var pending: [Item]

    /// Finds the drafts that would store different bytes than their trackball holds.
    ///
    /// The draft of the trackball Plooperator is connected to first catches up with it, as the
    /// Macros page does when it appears: an unedited draft follows macros that changed meanwhile
    /// (an undo, a restore), and edits are compared with what the trackball holds now. Other
    /// drafts are compared with what their trackball held when Plooperator last read or saved it.
    ///
    /// A draft for another number of macros than the connected trackball has doesn't catch up:
    /// `MacroDraft.sync(with:)` would load the trackball's macros over its edits, as the Macros
    /// page does when it appears. Plooperator asks about such a draft if it has edits.
    ///
    /// - Parameters:
    ///   - drafts: Drafts by trackball identity (`MacroDraftStore.drafts`).
    ///   - connected: The session Plooperator has open, if any, with its trackball's identity. It
    ///     counts as connected only once it has read the trackball (phase `.ready`).
    ///   - present: Identities of the trackballs plugged in now.
    ///   - name: Names a trackball by identity, for the questions.
    init(drafts: [Int: MacroDraft], connected: (session: DeviceSession, identity: Int)?,
         present: Set<Int>, name: (Int) -> String) {
        var items: [Item] = []
        for (identity, draft) in drafts {
            let session = connected.flatMap { $0.identity == identity && $0.session.phase == .ready ? $0.session : nil }
            guard let saving = Self.saving(draft, session: session, isPresent: present.contains(identity)) else { continue }
            items.append(Item(identity: identity, name: name(identity), saving: saving, draft: draft, session: session))
        }
        self.items = items.sorted { ($0.order, $0.identity) < ($1.order, $1.identity) }
        pending = self.items
    }

    /// Whether Save can store `draft`, or why not; nil if the draft stores what its trackball
    /// holds, so there is nothing to ask about.
    private static func saving(_ draft: MacroDraft, session: DeviceSession?, isPresent: Bool) -> Saving? {
        guard let session else {
            // A draft never loaded was never edited.
            guard let base = draft.base, draft.hasChanges(comparedTo: base) else { return nil }
            return isPresent ? .notConnected : .unplugged
        }
        let device = session.macros
        guard draft.macros.count == device.count else {
            return draft.isUnedited ? nil : .otherMacroCount(draft: draft.macros.count, trackball: device.count)
        }
        draft.sync(with: device)
        guard draft.hasChanges(comparedTo: device) else { return nil }
        return draft.savableMacros == nil ? .hasErrors : .possible
    }

    // MARK: Steps

    /// The first step: quit at once, one trackball's question, or whether to review several.
    mutating func start() -> Step {
        pending.count > 1 ? .ask(.several(pending.count)) : nextQuestion()
    }

    /// The step after `answer` to `question`. An answer the question doesn't offer keeps
    /// Plooperator open, so nothing is saved or lost by mistake.
    mutating func step(after answer: Answer, to question: Question) -> Step {
        switch (question, answer) {
        case (.several, .reviewChanges):
            nextQuestion()
        case (.several, .discard):
            .quit
        case (.unsaved(let item), .save) where item.saving == .possible:
            .save(item)
        case (.unsaved, .discard):
            nextQuestion()
        default:
            // Cancel, and the OK after a failed save.
            .stay
        }
    }

    /// The step after saving `item`: the next question, or why the save didn't work.
    mutating func step(afterSaving item: Item, failure reason: String?) -> Step {
        guard let reason else { return nextQuestion() }
        return .ask(.saveFailed(item, reason: reason))
    }

    private mutating func nextQuestion() -> Step {
        pending.isEmpty ? .quit : .ask(.unsaved(pending.removeFirst()))
    }

    /// Asks every question with `ask` and carries out the saves. Returns whether Plooperator quits.
    mutating func run(ask: @MainActor (Prompt) async -> Answer) async -> Bool {
        var step = start()
        while true {
            switch step {
            case .ask(let question):
                step = self.step(after: await ask(Prompt(question)), to: question)
            case .save(let item):
                step = self.step(afterSaving: item, failure: await item.save())
            case .quit:
                return true
            case .stay:
                return false
            }
        }
    }
}

extension QuitReview.Item {
    /// Connected trackballs come first, then other plugged-in ones, then unplugged ones.
    fileprivate var order: Int {
        if session != nil { return 0 }
        return saving == .notConnected ? 1 : 2
    }

    /// Writes the draft to the trackball. Returns why that didn't work, or nil once the
    /// trackball holds the draft.
    fileprivate func save() async -> String? {
        guard let session, let macros = draft.savableMacros else {
            // Not reached: Save is only offered when both are there.
            return "The macros can't be saved right now."
        }
        guard await session.writeMacros(macros) else {
            return session.lastError ?? "The trackball didn't store the macros."
        }
        draft.didSave(session.macros)
        return nil
    }
}

// MARK: - Wording

extension QuitReview {
    /// An alert: what it says, and its buttons in AppKit's order, the first one rightmost and,
    /// unless destructive, the default.
    struct Prompt: Equatable {
        struct Button: Equatable {
            let title: String
            let answer: Answer
            /// Shown in red, and never the default, so pressing Return can't discard changes.
            var isDestructive = false
        }

        let message: String
        let information: String
        let buttons: [Button]
    }
}

extension QuitReview.Prompt {
    init(_ question: QuitReview.Question) {
        let cancel = Button(title: "Cancel", answer: .cancel)
        let discard = Button(title: "Discard Changes", answer: .discard, isDestructive: true)
        switch question {
        case .several(let count):
            self.init(message: "You have unsaved macro changes for \(count) trackballs. Do you want to review them before quitting?",
                      information: "If you don't review your changes, they will all be lost.",
                      buttons: [Button(title: "Review Changes…", answer: .reviewChanges), cancel, discard])
        case .unsaved(let item):
            let reason: String
            let remedy: String
            switch item.saving {
            case .possible:
                self.init(message: "Do you want to save your macro changes to “\(item.name)”?",
                          information: "Your changes will be lost if you don't save them.",
                          buttons: [Button(title: "Save", answer: .save), cancel,
                                    Button(title: "Don't Save", answer: .discard)])
                return
            case .unplugged:
                reason = "the trackball is unplugged"
                remedy = "plug it back in, and choose Save to Trackball on the Macros page"
            case .notConnected:
                reason = "Plooperator isn't connected to the trackball"
                remedy = "connect to it, and choose Save to Trackball on the Macros page"
            case .hasErrors:
                reason = "some steps have errors"
                remedy = "fix the steps marked with errors on the Macros page, and choose Save to Trackball"
            case .otherMacroCount(let draft, let trackball):
                reason = trackball == 0
                    ? "the trackball's firmware has no macros now"
                    : "the trackball's firmware now has \(Self.macros(trackball)) instead of \(draft)"
                // The Macros page loads the trackball's macros over a draft that doesn't fit.
                remedy = "and flash firmware with \(Self.macros(draft)) before you open the Macros page"
            }
            self.init(message: "Your macro changes for “\(item.name)” can't be saved because \(reason).",
                      information: "To keep them, click Cancel, \(remedy).",
                      buttons: [discard, cancel])
        case .saveFailed(let item, let reason):
            self.init(message: "Couldn't Save the Macros to “\(item.name)”",
                      information: "\(reason) Plooperator didn't quit, so your changes are still there.",
                      buttons: [Button(title: "OK", answer: .ok)])
        }
    }

    private static func macros(_ count: Int) -> String {
        count == 1 ? "1 macro" : "\(count) macros"
    }
}
