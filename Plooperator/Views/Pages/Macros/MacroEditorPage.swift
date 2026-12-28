import SwiftUI

/// The macro editor: a header with the space used and Save, the list of macros, and the steps
/// of the selected macro.
struct MacroEditorPage: View {
    let session: DeviceSession
    @Bindable var draft: MacroDraft

    @Environment(\.undoManager) private var undoManager
    @State private var confirmsRevert = false
    @State private var isSaving = false

    /// The Mac's keyboard layout, kept current when macOS switches input sources.
    private var layoutMonitor: KeyboardLayoutMonitor { .shared }

    var body: some View {
        let device = session.macros
        let canEdit = session.phase == .ready && !session.isBusy
        let assignments = MacroAssignment.find(in: session)
        VStack(spacing: 0) {
            MacroPageHeader(usedBytes: draft.usedBytes, capacity: session.macroSpace,
                            draftCount: draft.macros.count, deviceCount: device.count,
                            hasChanges: draft.hasChanges(comparedTo: device), hasErrors: draft.hasErrors,
                            canRevert: draft.canRevert(to: device),
                            isInterrupted: session.macroWriteWasInterrupted,
                            canUndoSave: !session.macrosAreUncertain,
                            isSaving: isSaving, canEdit: canEdit, layout: draft.layout,
                            onRevert: { confirmsRevert = true }, onSave: save)
            Divider()
            HStack(spacing: 0) {
                MacroList(draft: draft, device: device, assignments: assignments)
                    .frame(width: 240)
                Divider()
                editor(assignments: assignments, canEdit: canEdit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            draft.setLayout(layoutMonitor.layout, device: session.macros)
            draft.sync(with: session.macros)
        }
        .onChange(of: session.macroBuffer) {
            draft.sync(with: session.macros)
        }
        .onChange(of: layoutMonitor.layout?.identifier) {
            draft.setLayout(layoutMonitor.layout, device: session.macros)
        }
        .confirmationDialog("Revert to the macros on the trackball?", isPresented: $confirmsRevert) {
            Button("Revert", role: .destructive) { draft.revert(to: session.macros) }
        } message: {
            Text("Your changes to the macros will be lost.")
        }
    }

    @ViewBuilder
    private func editor(assignments: [Int: [MacroAssignment]], canEdit: Bool) -> some View {
        if let index = draft.selectedMacro, draft.macros.indices.contains(index) {
            MacroStepEditor(draft: draft, index: index, assignments: assignments[index] ?? [], canEdit: canEdit)
                .id(index)
        } else {
            ContentUnavailableView("No Macro Selected", systemImage: "list.bullet.rectangle.portrait",
                                   description: Text("Select a macro to see and change its steps."))
        }
    }

    private func save() {
        guard let macros = draft.macrosToSave(on: session.macros) else { return }
        isSaving = true
        Task {
            if await session.writeMacros(macros, undoManager: undoManager, actionName: "Edit Macros") {
                draft.didSave(session.macros)
            }
            isSaving = false
        }
    }
}

// MARK: - Header

/// What macros are, the space they use, whether there are unsaved changes, and Save and Revert.
private struct MacroPageHeader: View {
    let usedBytes: Int
    let capacity: Int
    let draftCount: Int
    let deviceCount: Int
    let hasChanges: Bool
    let hasErrors: Bool
    /// Whether Revert would change anything (`MacroDraft.canRevert(to:)`).
    let canRevert: Bool
    /// A save didn't finish, so the trackball plays no macro until they're saved again.
    let isInterrupted: Bool
    /// Whether Undo can take a save back: it can't while the macros as read aren't a state to
    /// go back to (`DeviceSession.macrosAreUncertain`).
    let canUndoSave: Bool
    let isSaving: Bool
    let canEdit: Bool
    let layout: KeyboardLayoutMap?
    let onRevert: () -> Void
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Macros")
                        .font(.title2.weight(.semibold))
                    Text("A macro types text and presses keys for you when a button plays it. Macros are stored on the trackball.")
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button("Revert", action: onRevert)
                        .disabled(!canEdit || !canRevert)
                        .help("Discard your changes and show the macros stored on the trackball")
                    Button("Save to Trackball", action: onSave)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                        .help(saveHelp)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                // The tip stays outside the gauge, which hides its children from VoiceOver.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    MacroStorageGauge(used: usedBytes, capacity: capacity)
                    InfoTip("All macros share this space on the trackball, and each step shows how many bytes it takes. You can't save macros that don't fit.")
                }
                .font(.callout)
                Spacer(minLength: 0)
                status
            }
            if draftCount == deviceCount { interruptedNotice }
            layoutNotice
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var isTooLong: Bool { usedBytes > capacity }
    /// Saving unchanged macros is allowed after an interrupted save: it lets the firmware play them again.
    private var canSave: Bool {
        canEdit && draftCount == deviceCount && (hasChanges || isInterrupted) && !hasErrors && !isTooLong
    }

    private var saveHelp: String {
        if draftCount != deviceCount { return "Use firmware with \(draftCount) macro slots to save this draft" }
        if hasErrors { return "Fix the steps marked with errors first" }
        if isTooLong { return "The macros need more space than the trackball has" }
        if isInterrupted { return "Store the macros on the trackball, so it plays them again" }
        if !hasChanges { return "There are no changes to save" }
        return canUndoSave
            ? "Store your changes on the trackball. Edit › Undo puts the old macros back."
            : "Store your changes on the trackball"
    }

    @ViewBuilder
    private var status: some View {
        if isSaving {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Saving…")
            }
            .foregroundStyle(.secondary)
        } else if draftCount != deviceCount {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                statusLabel("Draft for \(draftCount) slots, trackball has \(deviceCount)",
                            symbol: "exclamationmark.triangle.fill", color: .orange)
                InfoTip("Your changes are still here. Use firmware with \(draftCount) macro slots to save them, or choose Revert to load the trackball’s current macros.")
            }
        } else if hasErrors {
            statusLabel("Some steps have errors", symbol: "exclamationmark.octagon.fill", color: .red)
        } else if isTooLong {
            statusLabel("Too long by \(MacroFormat.bytes(usedBytes - capacity))", symbol: "exclamationmark.octagon.fill",
                        color: .red)
        } else if isInterrupted {
            statusLabel("Not playing", symbol: "exclamationmark.triangle.fill", color: .orange)
        } else if hasChanges {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                statusLabel("Unsaved changes", symbol: "circle.fill", color: .orange)
                InfoTip("Unlike button changes, macro changes are saved only when you choose Save to Trackball. Until then, buttons play the stored macros. Plooperator keeps your changes while you visit other pages and asks before you quit.")
            }
            .font(.callout)
        } else {
            statusLabel("Saved on the trackball", symbol: "checkmark.circle", color: .secondary)
        }
    }

    private func statusLabel(_ text: String, symbol: String, color: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .imageScale(symbol == "circle.fill" ? .small : .medium)
        }
        .font(.callout)
    }

    /// Explains why the trackball plays no macros after a save that didn't finish.
    @ViewBuilder
    private var interruptedNotice: some View {
        if isInterrupted {
            Label {
                Text("Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again. They may be incomplete: check them, then choose Save to Trackball.")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    /// Explains, for layouts other than U.S. English, why text steps can come out wrong.
    @ViewBuilder
    private var layoutNotice: some View {
        if let layout, !layout.typesUSTextCorrectly {
            let mismatches = KeyboardLayoutText.mismatches(on: layout)
                .map { "“\($0.written)” types \($0.typed.isEmpty ? "nothing" : "“\(MacroFormat.visible($0.typed))”")" }
            let examples = mismatches.isEmpty ? "" : " (\(mismatches.formatted(.list(type: .and))))"
            Label {
                Text("Your keyboard layout is \(layout.name), but the trackball types text for the U.S. English layout, so some characters come out differently\(examples). Type Text steps show when this happens, and can type key presses for \(layout.name) instead.")
            } icon: {
                Image(systemName: "keyboard")
                    .foregroundStyle(.blue)
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// How much of the trackball's macro space the draft uses.
private struct MacroStorageGauge: View {
    let used: Int
    let capacity: Int

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: Double(min(used, capacity)), total: Double(max(capacity, 1)))
                .tint(tint)
                .frame(width: 160)
            Text("\(used.formatted()) of \(capacity.formatted()) bytes")
                .font(.callout.monospacedDigit())
                .foregroundStyle(used > capacity ? Color.red : Color.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Space used")
        .accessibilityValue("\(used.formatted()) of \(capacity.formatted()) bytes")
    }

    private var tint: Color {
        if used > capacity { return .red }
        return Double(used) > Double(capacity) * 0.9 ? .orange : .accentColor
    }
}

// MARK: - Macro list

/// Every macro on the trackball, with a summary and the buttons that play it.
private struct MacroList: View {
    @Bindable var draft: MacroDraft
    let device: [Macro]
    let assignments: [Int: [MacroAssignment]]

    var body: some View {
        List(selection: $draft.selectedMacro) {
            ForEach(draft.macros.indices, id: \.self) { index in
                MacroListRow(number: index, summary: draft.summary(ofMacro: index),
                             isEdited: draft.hasChanges(inMacro: index, comparedTo: device),
                             hasErrors: draft.hasErrors(inMacro: index), assignments: assignments[index] ?? [])
                    .tag(index)
            }
        }
        .listStyle(.inset)
        .accessibilityLabel("Macros")
    }
}

private struct MacroListRow: View {
    let number: Int
    let summary: String?
    let isEdited: Bool
    let hasErrors: Bool
    let assignments: [MacroAssignment]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text("Macro \(number)")
                    .fontWeight(.medium)
                if hasErrors {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .help("A step in this macro has an error. You can't save any macros until you fix or delete it.")
                } else if isEdited {
                    Circle()
                        .fill(.orange)
                        .frame(width: 7, height: 7)
                        .help("Changed, not saved yet")
                }
            }
            Text(summary ?? "Empty")
                .font(.callout)
                .foregroundStyle(summary == nil ? HierarchicalShapeStyle.tertiary : .secondary)
                .lineLimit(1)
            Group {
                if assignments.isEmpty {
                    Text("Not on any button")
                        .foregroundStyle(.tertiary)
                } else {
                    Label(assignments.map(\.label).joined(separator: ", "), systemImage: "cursorarrow.click")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .lineLimit(2)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["Macro \(number)"]
        if hasErrors { parts.append("has errors") } else if isEdited { parts.append("changed") }
        parts.append(summary ?? "empty")
        parts.append(assignments.isEmpty ? "not on any button"
                                         : "played by " + assignments.map(\.label).formatted(.list(type: .and)))
        return parts.joined(separator: ", ")
    }
}

// MARK: - Buttons that play a macro

/// A button that plays a macro, on one layer.
struct MacroAssignment: Hashable {
    let button: String
    let layer: Int
    /// “Base layer”, “layer 3”.
    let layerLabel: String

    var label: String { "\(button) (\(layerLabel))" }

    /// The buttons that play each macro, by macro number, in keymap order.
    @MainActor
    static func find(in session: DeviceSession) -> [Int: [MacroAssignment]] {
        let profile = session.profile
        let keyCount = profile.keyCount
        guard keyCount > 0, profile.columns > 0 else { return [:] }
        let describer = KeyDescriber(profile: profile)
        var result: [Int: [MacroAssignment]] = [:]
        for (offset, keycode) in session.keymap.enumerated() {
            guard case .macro(let number) = KeyAction(rawValue: keycode) else { continue }
            let layer = offset / keyCount
            let position = MatrixPosition(row: offset % keyCount / profile.columns, column: offset % profile.columns)
            let button = profile.buttons.first { $0.position == position }?.name ?? "Key \(position)"
            result[number, default: []].append(MacroAssignment(button: button, layer: layer,
                                                               layerLabel: describer.layerLabel(layer)))
        }
        return result
    }
}
