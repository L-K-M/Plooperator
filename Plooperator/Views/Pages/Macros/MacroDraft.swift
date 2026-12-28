import Foundation
import Observation

/// The kinds of step the macro editor offers, in plain words.
enum MacroStepKind: Identifiable, Hashable {
    case text, shortcut, press, release, delay
    /// A character code the trackball can't type, from a macro another app saved. Kept, never
    /// created.
    case characterCode

    /// The kinds the Add Step menu offers.
    static let addable: [MacroStepKind] = [.text, .shortcut, .press, .release, .delay]

    var id: Self { self }

    var title: String {
        switch self {
        case .text: "Type Text"
        case .shortcut: "Press Shortcut"
        case .press: "Hold Key Down"
        case .release: "Release Key"
        case .delay: "Wait"
        case .characterCode: "Character Code"
        }
    }

    var symbol: String {
        switch self {
        case .text: "character.cursor.ibeam"
        case .shortcut: "command"
        case .press: "arrow.down.to.line"
        case .release: "arrow.up.to.line"
        case .delay: "timer"
        case .characterCode: "number"
        }
    }

    /// What the step does, for help tags.
    var explanation: String {
        switch self {
        case .text: "Types text, as if it were typed on a keyboard."
        case .shortcut: "Presses a key or a key combination, such as ⌘C."
        case .press: "Presses a key and keeps it down while the next steps run, for example Shift."
        case .release: "Lets go of a key that an earlier step held down."
        case .delay: "Pauses before the next step."
        case .characterCode: "A character the trackball can't type, from a macro another app saved."
        }
    }
}

/// Text typed as key presses for one keyboard layout, so that it comes out right with that
/// layout.
struct MacroKeyText: Hashable {
    var text: String
    /// The layout the key presses are for.
    var layoutID: String
    var layoutName: String
    var strokes: [LayoutKeyStroke]
    /// Characters the layout can't type. They keep the macros from being saved.
    var untypeable: [Character]
}

extension MacroKeyText {
    /// Converts `text` for `layout`.
    init(text: String, layout: KeyboardLayoutMap) {
        let conversion = KeyboardLayoutText.convert(text, for: layout)
        self.init(text: text, layoutID: layout.identifier, layoutName: layout.name,
                  strokes: conversion.strokes, untypeable: conversion.untypeable)
    }
}

/// One step in the macro editor. Steps keep their identity while they are edited and moved.
struct MacroDraftStep: Identifiable, Hashable {
    enum Content: Hashable {
        /// Text the firmware types with U.S.-layout key presses, one byte per character.
        case text(String)
        /// Text typed as key presses for a keyboard layout.
        case keyText(MacroKeyText)
        /// A key tapped while the modifiers are held. Usage 0: no key chosen yet.
        case shortcut(ModifierMask, UInt8)
        /// A key pressed and kept down. Usage 0: no key chosen yet.
        case press(UInt8)
        /// A key let go. Usage 0: no key chosen yet.
        case release(UInt8)
        /// A pause, in milliseconds.
        case delay(Int)
        /// A character code the trackball can't type, kept as another app saved it.
        case characterCode(UInt8)
    }

    let id: UUID
    var content: Content

    init(_ content: Content) {
        id = UUID()
        self.content = content
    }
}

extension MacroDraftStep.Content {
    init(_ step: MacroStep) {
        switch step {
        case .text(let text): self = .text(text)
        case .tap(let modifiers, let usage): self = .shortcut(modifiers, usage)
        case .press(let usage): self = .press(usage)
        case .release(let usage): self = .release(usage)
        case .delay(let milliseconds): self = .delay(milliseconds)
        case .rawCharacter(let code): self = .characterCode(code)
        }
    }

    /// A new, empty step of `kind`.
    init(new kind: MacroStepKind) {
        switch kind {
        case .text: self = .text("")
        case .shortcut: self = .shortcut([], 0)
        case .press: self = .press(0)
        case .release: self = .release(0)
        case .delay: self = .delay(100)
        // Not in `addable`; code 0 can't be stored, so such a step would show an error.
        case .characterCode: self = .characterCode(0)
        }
    }

    var kind: MacroStepKind {
        switch self {
        case .text, .keyText: .text
        case .shortcut: .shortcut
        case .press: .press
        case .release: .release
        case .delay: .delay
        case .characterCode: .characterCode
        }
    }

    /// The steps the trackball stores for this one. Empty text stores nothing.
    var macroSteps: [MacroStep] {
        switch self {
        case .text(let text): text.isEmpty ? [] : [.text(text)]
        case .keyText(let keyText): keyText.strokes.map(\.step)
        case .shortcut(let modifiers, let usage): [.tap(modifiers, usage)]
        case .press(let usage): [.press(usage)]
        case .release(let usage): [.release(usage)]
        case .delay(let milliseconds): [.delay(milliseconds)]
        case .characterCode(let code): [.rawCharacter(code)]
        }
    }
}

/// How a step encodes: its size, and anything that keeps it from being saved or might surprise.
struct MacroStepStatus: Equatable {
    var bytes = 0
    /// Keeps the macros from being saved.
    var error: String?
    /// Worth knowing, but doesn't stop saving.
    var warning: String?
}

/// Keeps each trackball's macro draft while Plooperator runs, so unsaved edits survive visiting
/// another page, switching to another trackball and back, and reconnects and replugs, as far as
/// `DeviceIdentities` can tell a replugged trackball is the same one.
@MainActor
final class MacroDraftStore {
    static let shared = MacroDraftStore()

    /// The drafts kept, by trackball identity. Quitting asks about those with unsaved changes
    /// (`QuitReview`).
    private(set) var drafts: [Int: MacroDraft] = [:]

    /// The draft for a trackball: the one kept from before, or a new one.
    ///
    /// - Parameters:
    ///   - device: The trackball's identity (`AppModel.deviceIdentity(of:)`).
    ///   - present: Identities of the trackballs plugged in now. Drafts without edits for other
    ///     trackballs have nothing worth keeping and are let go.
    func draft(for device: Int, present: Set<Int>) -> MacroDraft {
        drafts = drafts.filter { key, draft in key == device || present.contains(key) || !draft.isUnedited }
        if let draft = drafts[device] { return draft }
        let draft = MacroDraft()
        drafts[device] = draft
        return draft
    }
}

/// The macro editor's working copy of the trackball's macros. Edits stay here until they are
/// saved, and the draft outlives the Macros page (see `MacroDraftStore`), so visiting another
/// page (to put a macro on a button, say), switching to another trackball, or a reconnect
/// doesn't lose them.
@MainActor
@Observable
final class MacroDraft {
    /// Each macro's steps, by macro number.
    var macros: [[MacroDraftStep]] = []
    var selectedMacro: Int? = 0
    /// The Mac's keyboard layout: text is converted for it, and key presses read as text with it.
    private(set) var layout: KeyboardLayoutMap?

    /// The trackball's macros as of the last load or save. When the trackball changes (a save,
    /// an undo, a reload), an unedited draft follows it and edits are kept.
    @ObservationIgnored private(set) var base: [Macro]?
    /// The steps as the last load from the trackball made them. A step still among them is no
    /// edit, even with an error (`isUnedited`).
    @ObservationIgnored private var loadedSteps: Set<MacroDraftStep> = []
    // MARK: Following the trackball

    /// Keeps up with the trackball. If its macros changed since the last load or save, an
    /// unedited draft shows the new ones, while edits are kept and compared with them.
    func sync(with device: [Macro]) {
        if let base, macros.count == device.count, Self.storeSame(base, device) { return }
        let unedited = isUnedited
        // A firmware change can add or remove slots. Keep an edited draft
        // and its original baseline until Revert or a compatible reconnect.
        guard unedited || macros.count == device.count else { return }
        base = device
        if unedited { load(device) }
    }

    /// Drops every edit.
    func revert(to device: [Macro]) {
        base = device
        load(device)
    }

    /// Records a successful save. Empty text steps, which stored nothing, go away.
    func didSave(_ device: [Macro]) {
        base = device
        for index in macros.indices {
            macros[index].removeAll { $0.content == .text("") }
        }
    }

    /// Switches to another keyboard layout. An unedited draft is reloaded, so that key presses
    /// read as text for the new layout.
    func setLayout(_ newLayout: KeyboardLayoutMap?, device: [Macro]) {
        guard newLayout?.identifier != layout?.identifier || base == nil else {
            layout = newLayout
            return
        }
        let unedited = isUnedited
        layout = newLayout
        if unedited { revert(to: device) }
    }

    /// Whether the draft stores what the trackball had at the last load or save, and no step you
    /// added or changed has an error. Such a step counts as an edit even when it stores nothing
    /// (text with only untypeable characters). A step loaded with an error, such as a key another
    /// app stored that macros can't press, doesn't count while it stays as it was loaded.
    var isUnedited: Bool {
        guard let base else { return true }
        return !hasErrorsInEdits && Self.storeSame(savedMacros, base)
    }

    /// Whether a step you added or changed has an error. A step's error depends only on its
    /// content, so a step as it was loaded has the error it was loaded with.
    private var hasErrorsInEdits: Bool {
        macros.joined().contains { step in
            !loadedSteps.contains(step) && Self.status(of: step.content).error != nil
        }
    }

    private func load(_ device: [Macro]) {
        macros = device.map { Self.editorSteps(for: $0.steps, layout: layout) }
        loadedSteps = Set(macros.joined())
        if let selected = selectedMacro, !macros.indices.contains(selected) {
            selectedMacro = macros.isEmpty ? nil : 0
        }
    }

    /// Editor steps for decoded steps. Runs of taps that type text with the layout become one
    /// text step, typed as key presses.
    static func editorSteps(for steps: [MacroStep], layout: KeyboardLayoutMap?) -> [MacroDraftStep] {
        guard let layout else { return steps.map { MacroDraftStep(.init($0)) } }
        return KeyboardLayoutText.segments(of: steps, on: layout).map { segment in
            switch segment {
            case .step(let step):
                MacroDraftStep(.init(step))
            case .text(let text, let strokes):
                MacroDraftStep(.keyText(MacroKeyText(text: text, layoutID: layout.identifier, layoutName: layout.name,
                                                     strokes: strokes, untypeable: [])))
            }
        }
    }

    /// Whether two lists of macros store the same bytes (or are the same step by step).
    private static func storeSame(_ first: [Macro], _ second: [Macro]) -> Bool {
        if first == second { return true }
        guard let firstBytes = try? MacroCodec.encode(first), let secondBytes = try? MacroCodec.encode(second) else {
            return false
        }
        return firstBytes == secondBytes
    }

    // MARK: State

    /// The macros as the trackball would store them, steps with errors included.
    var savedMacros: [Macro] {
        macros.map { Macro(steps: $0.flatMap(\.content.macroSteps)) }
    }

    /// The macros to save, or nil while a step has an error.
    var savableMacros: [Macro]? { hasErrors ? nil : savedMacros }

    /// Check again at save time in case the firmware changed while a sheet was open.
    func macrosToSave(on device: [Macro]) -> [Macro]? {
        macros.count == device.count ? savableMacros : nil
    }

    func hasChanges(comparedTo device: [Macro]) -> Bool {
        !Self.storeSame(savedMacros, device)
    }

    /// Whether Revert would change anything: the draft stores other bytes than `device`, or a
    /// step you added or changed has an error, which may store nothing (text with only
    /// untypeable characters). A step loaded with an error comes back as it was, so on its own
    /// it leaves nothing to revert.
    func canRevert(to device: [Macro]) -> Bool {
        macros.count != device.count || hasChanges(comparedTo: device) || hasErrorsInEdits
    }

    /// Whether the draft has edits the trackball doesn't hold, for saying what is saved on it
    /// (`DisconnectNotice`): edits since the last load or save that would store other bytes than
    /// `device`, the macros as Plooperator last read them, or text with characters the keyboard
    /// layout has no keys for, which can't be saved. A draft that still stores what it loaded has
    /// none, even while `device` has moved on (an undo or a restore while the Macros page wasn't
    /// showing), and even with a step marked with an error that came from the trackball: a key
    /// another app stored that macros can't press. Unlike `QuitReview`, untypeable text counts.
    func hasUnsavedEdits(comparedTo device: [Macro]) -> Bool {
        guard let base else { return false }
        let hasUntypeableText = macros.joined().contains { step in
            if case .keyText(let keyText) = step.content { return !keyText.untypeable.isEmpty }
            return false
        }
        return hasUntypeableText || (!Self.storeSame(savedMacros, base) && hasChanges(comparedTo: device))
    }

    func hasChanges(inMacro index: Int, comparedTo device: [Macro]) -> Bool {
        guard macros.indices.contains(index) else { return false }
        let stored = device.indices.contains(index) ? device[index] : Macro()
        return !Self.storeSame([Macro(steps: macros[index].flatMap(\.content.macroSteps))], [stored])
    }

    var hasErrors: Bool {
        macros.indices.contains { hasErrors(inMacro: $0) }
    }

    func hasErrors(inMacro index: Int) -> Bool {
        statuses(inMacro: index).values.contains { $0.error != nil }
    }

    /// The bytes the macros take on the trackball, counted as Settings & Info counts them
    /// (`MacroCodec.storedSize(ofMacrosSized:)`): every macro up to the last one with bytes,
    /// each ended by a zero byte. Steps with errors count only the bytes they can store, so a
    /// macro whose steps all have errors and store nothing counts as empty.
    var usedBytes: Int {
        MacroCodec.storedSize(ofMacrosSized: macros.indices.map { bytes(inMacro: $0) })
    }

    func bytes(inMacro index: Int) -> Int {
        statuses(inMacro: index).values.reduce(0) { $0 + $1.bytes }
    }

    /// Size, errors and warnings of every step in a macro.
    func statuses(inMacro index: Int) -> [MacroDraftStep.ID: MacroStepStatus] {
        guard macros.indices.contains(index) else { return [:] }
        let steps = macros[index]
        var result: [MacroDraftStep.ID: MacroStepStatus] = [:]
        for (offset, step) in steps.enumerated() {
            var status = Self.status(of: step.content)
            if case .press(let usage) = step.content, usage != 0,
               !steps[(offset + 1)...].contains(where: { $0.content == .release(usage) }) {
                status.warning = "\(KeyDescriber.keyTitle(usage, on: layout)) stays down after the macro ends. Add a Release Key step for it."
            }
            result[step.id] = status
        }
        return result
    }

    private static func status(of content: MacroDraftStep.Content) -> MacroStepStatus {
        var status = MacroStepStatus()
        switch content {
        case .shortcut(_, 0):
            status.error = "Record a shortcut, or choose one from the menu."
            return status
        case .press(0), .release(0):
            status.error = "Record a key, or choose one from the menu."
            return status
        case .keyText(let keyText) where !keyText.untypeable.isEmpty:
            let pronoun = keyText.untypeable.count == 1 ? "it" : "them"
            status.error = "\(keyText.layoutName) has no keys for \(MacroFormat.quoted(keyText.untypeable)). Remove \(pronoun) to save."
        default:
            break
        }
        do {
            status.bytes = try MacroCodec.encode(Macro(steps: content.macroSteps)).count
        } catch MacroCodecError.unsupportedCharacter(let character) {
            status.error = "\(MacroFormat.quoted([character])) isn't a plain ASCII character, so it can't be typed as U.S. English text."
        } catch {
            status.error = error.localizedDescription
        }
        return status
    }

    /// A one-line summary of a macro like `MacroCodec.summary`, with text typed as key presses
    /// shown as text.
    func summary(ofMacro index: Int, limit: Int = 48) -> String? {
        guard macros.indices.contains(index) else { return nil }
        let parts = macros[index].compactMap { step -> String? in
            switch step.content {
            case .text(""): nil
            case .keyText(let keyText): "“\(MacroFormat.visible(keyText.text))”"
            case .shortcut(_, 0), .press(0), .release(0): "…"
            default: MacroCodec.summary(Macro(steps: step.content.macroSteps), limit: .max)
            }
        }
        guard !parts.isEmpty else { return nil }
        let joined = parts.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }

    // MARK: Editing

    /// Adds a step of `kind` after the step `id` (at the end if nil) and returns its ID. A new
    /// Release Key step releases the last key still held down before it.
    @discardableResult
    func addStep(_ kind: MacroStepKind, toMacro index: Int, after id: MacroDraftStep.ID?) -> MacroDraftStep.ID? {
        guard macros.indices.contains(index) else { return nil }
        let position = id.flatMap { id in macros[index].firstIndex { $0.id == id } }.map { $0 + 1 } ?? macros[index].count
        var content = MacroDraftStep.Content(new: kind)
        if kind == .release, let held = heldKey(inMacro: index, before: position) {
            content = .release(held)
        }
        let step = MacroDraftStep(content)
        macros[index].insert(step, at: position)
        return step.id
    }

    /// Deletes a step and returns the step that takes its place in the selection.
    @discardableResult
    func deleteStep(_ id: MacroDraftStep.ID, fromMacro index: Int) -> MacroDraftStep.ID? {
        guard macros.indices.contains(index), let position = macros[index].firstIndex(where: { $0.id == id }) else {
            return nil
        }
        macros[index].remove(at: position)
        let steps = macros[index]
        return steps.indices.contains(position) ? steps[position].id : steps.last?.id
    }

    /// Adds a copy of a step right after it and returns the copy's ID.
    @discardableResult
    func duplicateStep(_ id: MacroDraftStep.ID, inMacro index: Int) -> MacroDraftStep.ID? {
        guard macros.indices.contains(index), let position = macros[index].firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let copy = MacroDraftStep(macros[index][position].content)
        macros[index].insert(copy, at: position + 1)
        return copy.id
    }

    func canMoveStep(_ id: MacroDraftStep.ID?, by offset: Int, inMacro index: Int) -> Bool {
        guard let id, macros.indices.contains(index),
              let position = macros[index].firstIndex(where: { $0.id == id }) else { return false }
        return macros[index].indices.contains(position + offset)
    }

    /// Moves a step up (negative offset) or down.
    func moveStep(_ id: MacroDraftStep.ID, by offset: Int, inMacro index: Int) {
        guard canMoveStep(id, by: offset, inMacro: index),
              let position = macros[index].firstIndex(where: { $0.id == id }) else { return }
        macros[index].swapAt(position, position + offset)
    }

    /// The last key still held down before `position`, which a new Release Key step most likely
    /// wants to release.
    private func heldKey(inMacro index: Int, before position: Int) -> UInt8? {
        var held: [UInt8] = []
        for step in macros[index].prefix(position) {
            switch step.content {
            case .press(let usage) where usage != 0:
                held.removeAll { $0 == usage }
                held.append(usage)
            case .release(let usage):
                held.removeAll { $0 == usage }
            default:
                break
            }
        }
        return held.last
    }
}

/// Wording shared by the macro editor's views and Settings & Info.
enum MacroFormat {
    /// “1 byte”, “1,234 bytes”, with the user's number format.
    static func bytes(_ count: Int) -> String {
        count == 1 ? "1 byte" : "\(count.formatted()) bytes"
    }

    /// Settings & Info's Macro space row: how much of the macro space the macros take, counted
    /// as the Macros page counts them. `used` is `DeviceSession.macroSpaceUsed`, nil if
    /// Plooperator couldn't read the macros, and `capacity` is `DeviceSession.macroSpace`.
    static func space(used: Int?, capacity: Int) -> String {
        guard let used else {
            return "\(bytes(capacity)). Plooperator couldn't read how many are used. Choose Trackball › Reload from Trackball."
        }
        return "\(used.formatted()) of \(bytes(capacity)) used"
    }

    /// Text with line breaks and tabs shown as ↩ and ⇥, for one-line display.
    static func visible(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "↩")
            .replacingOccurrences(of: "\n", with: "↩")
            .replacingOccurrences(of: "\r", with: "↩")
            .replacingOccurrences(of: "\t", with: "⇥")
    }

    /// Characters in quotes, as a list: “€”, “→” and 3 more.
    static func quoted(_ characters: [Character]) -> String {
        let shown = characters.prefix(5).map { "“\(visible(String($0)))”" }
        let rest = characters.count - shown.count
        return (rest > 0 ? shown + ["\(rest) more"] : shown).formatted(.list(type: .and))
    }
}
