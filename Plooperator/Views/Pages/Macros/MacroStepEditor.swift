import SwiftUI

/// The steps of one macro, in the order they run. Steps can be dragged into a new order, moved
/// with the buttons below the list or from their context menu, and deleted with the Delete key.
struct MacroStepEditor: View {
    @Bindable var draft: MacroDraft
    let index: Int
    let assignments: [MacroAssignment]
    let canEdit: Bool

    @State private var selection: MacroDraftStep.ID?
    @FocusState private var focusedStep: MacroDraftStep.ID?

    var body: some View {
        let statuses = draft.statuses(inMacro: index)
        VStack(alignment: .leading, spacing: 0) {
            header(bytes: statuses.values.reduce(0) { $0 + $1.bytes })
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            Divider()
            if draft.macros[index].isEmpty {
                emptyState
            } else {
                stepList(statuses: statuses)
            }
            Divider()
            bottomBar
        }
        .disabled(!canEdit)
    }

    // MARK: Header

    private func header(bytes: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Macro \(index)")
                    .font(.title3.weight(.semibold))
                Text(MacroFormat.bytes(bytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Group {
                if assignments.isEmpty {
                    Label("No button plays this macro yet. To use it, click a button on one of the layer pages and choose it under Macros in the inspector.",
                          systemImage: "lightbulb")
                } else {
                    Label("Played by \(assignments.map(\.label).formatted(.list(type: .and))).",
                          systemImage: "cursorarrow.click")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Steps

    private func stepList(statuses: [MacroDraftStep.ID: MacroStepStatus]) -> some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach($draft.macros[index]) { $step in
                    MacroStepRow(step: $step, number: number(of: step.id), status: statuses[step.id] ?? MacroStepStatus(),
                                 layout: draft.layout, focus: $focusedStep)
                        .tag(step.id)
                        .contextMenu { stepMenu(for: step.id) }
                        .accessibilityActions { accessibilityActions(for: step.id) }
                }
                .onMove { offsets, destination in
                    draft.macros[index].move(fromOffsets: offsets, toOffset: destination)
                }
            }
            .listStyle(.inset)
            .accessibilityLabel("Steps of macro \(index)")
            .onDeleteCommand(perform: deleteSelection)
            .onChange(of: selection) {
                if let selection { withAnimation { proxy.scrollTo(selection) } }
            }
        }
    }

    private func number(of id: MacroDraftStep.ID) -> Int {
        (draft.macros[index].firstIndex { $0.id == id } ?? 0) + 1
    }

    @ViewBuilder
    private func stepMenu(for id: MacroDraftStep.ID) -> some View {
        Button("Move Up") { move(id, by: -1) }
            .disabled(!draft.canMoveStep(id, by: -1, inMacro: index))
        Button("Move Down") { move(id, by: 1) }
            .disabled(!draft.canMoveStep(id, by: 1, inMacro: index))
        Divider()
        Button("Duplicate") { selection = draft.duplicateStep(id, inMacro: index) }
        Button("Delete", role: .destructive) { delete(id) }
    }

    /// The step menu's commands for VoiceOver, without the ones that can't be used.
    @ViewBuilder
    private func accessibilityActions(for id: MacroDraftStep.ID) -> some View {
        if draft.canMoveStep(id, by: -1, inMacro: index) {
            Button("Move Up") { move(id, by: -1) }
        }
        if draft.canMoveStep(id, by: 1, inMacro: index) {
            Button("Move Down") { move(id, by: 1) }
        }
        Button("Duplicate") { selection = draft.duplicateStep(id, inMacro: index) }
        Button("Delete") { delete(id) }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Macro \(index) Is Empty", systemImage: "list.bullet.rectangle.portrait")
        } description: {
            Text("Add steps to type text, press shortcuts, hold keys down or wait. A button that plays the macro runs its steps in order.")
        } actions: {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    addButton(.text)
                    addButton(.shortcut)
                }
                // Two per row: the actions get only the description's width, and three
                // buttons in a row cut off "Hold Key Down".
                HStack(spacing: 8) {
                    addButton(.press)
                    addButton(.release)
                }
                addButton(.delay)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func addButton(_ kind: MacroStepKind) -> some View {
        Button { add(kind) } label: {
            Label(kind.title, systemImage: kind.symbol)
        }
        .help(kind.explanation)
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(MacroStepKind.addable) { kind in
                    Button { add(kind) } label: {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                    .help(kind.explanation)
                }
            } label: {
                Label("Add Step", systemImage: "plus")
            }
            .fixedSize()
            .help("Add a step after the selected one, or at the end if no step is selected")
            Button { deleteSelection() } label: {
                Label("Delete Step", systemImage: "minus")
            }
            .labelStyle(.iconOnly)
            .disabled(selection == nil)
            .help("Delete the selected step (⌫)")
            Spacer(minLength: 8)
            ControlGroup {
                Button { if let selection { move(selection, by: -1) } } label: {
                    Label("Move Up", systemImage: "arrow.up")
                }
                .keyboardShortcut(.upArrow, modifiers: [.option, .command])
                .disabled(!draft.canMoveStep(selection, by: -1, inMacro: index))
                .help("Move the selected step up (⌥⌘↑)")
                Button { if let selection { move(selection, by: 1) } } label: {
                    Label("Move Down", systemImage: "arrow.down")
                }
                .keyboardShortcut(.downArrow, modifiers: [.option, .command])
                .disabled(!draft.canMoveStep(selection, by: 1, inMacro: index))
                .help("Move the selected step down (⌥⌘↓)")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Actions

    private func add(_ kind: MacroStepKind) {
        guard let id = draft.addStep(kind, toMacro: index, after: selection) else { return }
        selection = id
        guard kind == .text || kind == .delay else { return }
        // Focus the new step's field once its row exists.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            focusedStep = id
        }
    }

    private func delete(_ id: MacroDraftStep.ID) {
        let next = draft.deleteStep(id, fromMacro: index)
        if selection == id { selection = next }
    }

    private func deleteSelection() {
        if let selection { delete(selection) }
    }

    private func move(_ id: MacroDraftStep.ID, by offset: Int) {
        withAnimation { draft.moveStep(id, by: offset, inMacro: index) }
    }
}
