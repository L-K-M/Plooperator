import SwiftUI

/// Lists everything a button can do, grouped by category. Picking an entry assigns it at once.
struct ActionPicker: View {
    let current: UInt16
    let layer: Int
    let profile: DeviceProfile
    let layerCount: Int
    let macroCount: Int
    let describer: KeyDescriber
    let isEnabled: Bool
    let onAssign: (UInt16) -> Void
    let onEditMacros: () -> Void

    @State private var category: ActionCategory = .mouse
    @State private var recorded: RecordedShortcut?
    @State private var layerOperation: LayerOperation = .momentary
    @State private var targetLayer = 1
    @State private var rawKeycode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CategoryBar(selection: $category, hasDeviceFunctions: !profile.customKeycodes.isEmpty)
            Group {
                switch category {
                case .mouse: mouse
                case .keyboard: keyboard
                case .media: media
                case .device: device
                case .layers: layers
                case .macros: macros
                case .other: other
                }
            }
            .disabled(!isEnabled)
        }
        .onAppear(perform: syncWithCurrent)
        .onChange(of: current) { syncWithCurrent() }
    }

    private func syncWithCurrent() {
        category = ActionCategory.of(current, profile: profile)
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "PlooperatorSnapshotCategory"),
           let forced = ActionCategory(rawValue: name) {
            category = forced
        }
        #endif
        if case .layer(let operation, let layer) = KeyAction(rawValue: current) {
            layerOperation = operation
            targetLayer = min(layer, max(0, layerCount - 1))
        } else if layer > 0 {
            // Switching layer 0 on or off gives no button a different action
            // (`KeyDescriber.layerNote`), so start from the usual way back from this layer.
            layerOperation = .toggle
            targetLayer = layer
        } else {
            targetLayer = layerCount > 1 ? 1 : 0
        }
        if case .modified(let mods, let usage) = KeyAction(rawValue: current) {
            recorded = RecordedShortcut(modifiers: mods, usage: usage)
        } else if case .basic(let usage) = KeyAction(rawValue: current), category == .keyboard {
            recorded = RecordedShortcut(modifiers: [], usage: usage)
        } else {
            recorded = nil
        }
        rawKeycode = String(format: "%04X", current)
    }

    // MARK: Categories

    private var mouse: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChoiceSection(title: "Buttons", choices: ActionCatalog.mouseButtons, current: current, onPick: onAssign)
            ChoiceSection(title: "Scrolling", choices: ActionCatalog.scrolling, current: current, onPick: onAssign)
            DisclosureSection(title: "Pointer movement",
                              note: "Moves the pointer with a button, like mouse keys.",
                              choices: ActionCatalog.pointer, current: current, onPick: onAssign)
        }
    }

    private var keyboard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle("Record a key or shortcut")
                ShortcutRecorder(shortcut: $recorded, kind: .shortcut,
                                 help: "Click, then press a key or shortcut, and click Assign. A modifier key on its own is recorded when you let go of it. Escape and menu shortcuts such as ⌘Q are recorded too; to stop, click the field again.")
                if let recorded {
                    let description = describer.describe(recorded.keycode)
                    HStack {
                        Text(description.title)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button(recorded.keycode == current ? "Assigned" : "Assign") {
                            onAssign(recorded.keycode)
                        }
                        .disabled(recorded.keycode == current)
                        .keyboardShortcut(.defaultAction)
                    }
                    .font(.callout)
                }
            }
            ForEach(MacShortcut.Group.allCases, id: \.self) { group in
                let choices = ActionCatalog.shortcuts(in: group, on: describer.layout)
                if !choices.isEmpty {
                    ChoiceSection(title: group.rawValue, choices: choices, current: current, onPick: onAssign)
                }
            }
            ChoiceSection(title: "Hold a modifier key", choices: ActionCatalog.modifiers, current: current, onPick: onAssign)
            DisclosureSection(title: "Special keys", note: nil, choices: ActionCatalog.specialKeys, current: current,
                              onPick: onAssign)
            DisclosureSection(title: "Function keys", note: nil, choices: ActionCatalog.functionKeys, current: current,
                              onPick: onAssign)
        }
    }

    private var media: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChoiceSection(title: "Media & system", choices: ActionCatalog.media, current: current, onPick: onAssign)
            DisclosureSection(title: "More", note: "macOS ignores some of these.", choices: ActionCatalog.moreMedia,
                              current: current, onPick: onAssign)
        }
    }

    @ViewBuilder
    private var device: some View {
        let preferred = profile.customKeycodes.filter(\.preferred)
        let alternatives = profile.customKeycodes.filter { !$0.preferred }
        if profile.customKeycodes.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Plooperator doesn't know any special functions for this device.")
                    .foregroundStyle(.secondary)
                InfoTip("Plooperator learns a device's special functions from its VIA definition, and this one names none. If you know a function's keycode, you can enter it under Other › QMK keycode.")
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                ChoiceSection(title: "\(profile.name) functions", choices: preferred.map(choice), current: current,
                              detailLines: 4,
                              info: "Clicking a function assigns it to this button; the trackball runs it when you press the button. Plooperator can't read the settings these functions change, so it can't show their current values.",
                              onPick: onAssign)
                if !alternatives.isEmpty {
                    DisclosureSection(title: "Alternatives", note: nil, choices: alternatives.map(choice),
                                      current: current, onPick: onAssign)
                }
            }
        }
    }

    private func choice(_ custom: CustomKeycode) -> ActionChoice {
        // Rows show only the first lines of a description; the tooltip has all of it.
        ActionChoice(keycode: custom.value, title: custom.name, subtitle: custom.detail,
                     symbol: "smallcircle.filled.circle",
                     help: custom.detail.isEmpty ? nil : custom.detail)
    }

    private var layers: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Layer action")
            Picker("Action", selection: $layerOperation) {
                ForEach(Self.layerOperations, id: \.self) { operation in
                    Text(Self.title(for: operation)).tag(operation)
                }
            }
            Picker("Layer", selection: $targetLayer) {
                ForEach(0..<max(layerCount, 1), id: \.self) { index in
                    Text(layerTitle(index)).tag(index)
                }
            }
            let keycode = KeyAction.layer(layerOperation, targetLayer).rawValue
            Text(describer.describe(keycode).detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let note = describer.layerNote(for: keycode, onLayer: layer) {
                let isWarning = note.kind == .noEffect
                Label(note.text, systemImage: isWarning ? "exclamationmark.triangle" : "info.circle")
                    .font(.callout)
                    .foregroundStyle(isWarning ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(keycode == current ? "Assigned" : "Assign") { onAssign(keycode) }
                    .disabled(keycode == current)
            }
            Text("Layers are alternative sets of button functions. Hold or toggle a layer to give every button a second job.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func layerTitle(_ index: Int) -> String {
        if let info = profile.layers[index] { return "\(index) · \(info.name)" }
        return "Layer \(index)"
    }

    private static let layerOperations: [LayerOperation] = [
        .momentary, .toggle, .to, .oneShot, .tapToggle, .defaultLayer, .persistentDefault,
    ]

    private static func title(for operation: LayerOperation) -> String {
        switch operation {
        case .momentary: "Use while held"
        case .toggle: "Toggle on and off"
        case .to: "Switch to"
        case .oneShot: "Use for the next press"
        case .tapToggle: "Hold, or tap to toggle"
        case .defaultLayer: "Make it the base layer"
        case .persistentDefault: "Make it the base layer (saved)"
        }
    }

    @ViewBuilder
    private var macros: some View {
        if macroCount == 0 {
            Text("This firmware doesn't support macros.")
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                let choices = (0..<macroCount).map { index in
                    ActionChoice(keycode: KeyAction.macro(index).rawValue, title: "Macro \(index)",
                                 subtitle: describer.macroSummary(index) ?? "Empty",
                                 symbol: "list.bullet.rectangle.portrait")
                }
                ChoiceSection(title: "Macros", choices: choices, current: current, onPick: onAssign)
                Button("Edit Macros…", action: onEditMacros)
            }
        }
    }

    private var other: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChoiceSection(title: "General", choices: generalChoices, current: current, onPick: onAssign)
            ChoiceSection(title: "Firmware", choices: ActionCatalog.firmware, current: current, onPick: onAssign)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    SectionTitle("QMK keycode")
                    InfoTip("The trackball stores each button's action as a QMK keycode, a hexadecimal number from 0000 to FFFF. Enter one to assign an action that isn't listed. Some only work if the firmware includes that feature.")
                }
                .font(.subheadline)
                HStack {
                    Text("0x").foregroundStyle(.secondary)
                    TextField("Keycode", text: $rawKeycode)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .frame(maxWidth: 90)
                        .onSubmit(assignRaw)
                    Spacer()
                    Button("Assign", action: assignRaw)
                        .disabled(parsedRaw == nil || parsedRaw == current)
                }
                if let value = parsedRaw {
                    Text("\(describer.describe(value).title) · \(KeyDescriber.qmkName(value))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text("Enter a hexadecimal value from 0000 to FFFF.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var generalChoices: [ActionChoice] {
        var choices = [ActionChoice(keycode: 0x0000, title: "Nothing", subtitle: "Turn the button off", symbol: "nosign")]
        if layer > 0 {
            choices.append(ActionChoice(keycode: 0x0001, title: "Same as layer below",
                                        subtitle: "Keep what the button does underneath", symbol: "arrow.down.to.line"))
        }
        return choices
    }

    private var parsedRaw: UInt16? {
        var text = rawKeycode.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("0x") { text.removeFirst(2) }
        guard !text.isEmpty, text.count <= 4 else { return nil }
        return UInt16(text, radix: 16)
    }

    private func assignRaw() {
        if let value = parsedRaw, value != current { onAssign(value) }
    }
}

// MARK: - Building blocks

private struct CategoryBar: View {
    @Binding var selection: ActionCategory
    let hasDeviceFunctions: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            bar
            Text(selection.title)
                .font(.headline)
        }
    }

    private var bar: some View {
        HStack(spacing: 2) {
            ForEach(ActionCategory.allCases) { category in
                Button {
                    selection = category
                } label: {
                    Image(systemName: category.symbol)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selection == category ? Color.accentColor : .secondary)
                .background(selection == category ? Color.accentColor.opacity(0.14) : .clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help(category == .device && !hasDeviceFunctions
                      ? "Trackball: Plooperator doesn't know any special functions for this device"
                      : category.help)
                .accessibilityLabel(category.title)
                .accessibilityAddTraits(selection == category ? .isSelected : [])
                .opacity(category == .device && !hasDeviceFunctions ? 0.4 : 1)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

private struct ChoiceSection: View {
    let title: String
    let choices: [ActionChoice]
    let current: UInt16
    var detailLines = 2
    /// Shown in an ⓘ after the title.
    var info: String? = nil
    let onPick: (UInt16) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let info {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    SectionTitle(title)
                    InfoTip(info)
                }
                .font(.subheadline)
            } else {
                SectionTitle(title)
            }
            VStack(spacing: 0) {
                ForEach(choices) { choice in
                    ChoiceRow(choice: choice, isCurrent: choice.keycode == current, detailLines: detailLines) {
                        onPick(choice.keycode)
                    }
                }
            }
        }
    }
}

private struct DisclosureSection: View {
    let title: String
    let note: String?
    let choices: [ActionChoice]
    let current: UInt16
    let onPick: (UInt16) -> Void
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 0) {
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }
                ForEach(choices) { choice in
                    ChoiceRow(choice: choice, isCurrent: choice.keycode == current, detailLines: 2) {
                        onPick(choice.keycode)
                    }
                }
            }
        } label: {
            SectionTitle(title)
        }
        .onAppear {
            if choices.contains(where: { $0.keycode == current }) { isExpanded = true }
        }
    }
}

private struct ChoiceRow: View {
    let choice: ActionChoice
    let isCurrent: Bool
    let detailLines: Int
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let symbol = choice.symbol {
                    Image(systemName: symbol)
                        .frame(width: 18)
                        .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.title)
                        .foregroundStyle(.primary)
                    if let subtitle = choice.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(detailLines)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                if let trailing = choice.trailing {
                    Text(trailing)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isCurrent ? 1 : 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isCurrent ? Color.accentColor.opacity(0.12) : isHovered ? Color.primary.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ifPresent: choice.help)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityHint(isCurrent ? "Current action" : "Assigns this action to the button")
    }
}

private extension View {
    /// `help(_:)` only when there is text for it, since it also sets the accessibility hint.
    @ViewBuilder
    func help(ifPresent text: String?) -> some View {
        if let text {
            help(text)
        } else {
            self
        }
    }
}
