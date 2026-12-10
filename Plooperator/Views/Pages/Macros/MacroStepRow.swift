import SwiftUI

/// One step in the step list: its number, kind and size, its editor, and any error or warning.
struct MacroStepRow: View {
    @Binding var step: MacroDraftStep
    let number: Int
    let status: MacroStepStatus
    let layout: KeyboardLayoutMap?
    var focus: FocusState<MacroDraftStep.ID?>.Binding

    var body: some View {
        let kind = step.content.kind
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(minWidth: 20, alignment: .trailing)
                .accessibilityHidden(true)
            Image(systemName: kind.symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(kind.title)
                        .font(.headline)
                    Spacer(minLength: 8)
                    Text(MacroFormat.bytes(status.bytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                editor(kind)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(number), \(kind.title)")
    }

    @ViewBuilder
    private func editor(_ kind: MacroStepKind) -> some View {
        switch kind {
        case .text:
            MacroTextStepEditor(content: $step.content, stepID: step.id, layout: layout, status: status, focus: focus)
        case .shortcut:
            MacroShortcutStepEditor(content: $step.content, layout: layout)
            MacroStepMessages(status: status)
        case .press, .release:
            MacroKeyStepEditor(content: $step.content, layout: layout)
            MacroStepMessages(status: status)
        case .delay:
            MacroDelayStepEditor(content: $step.content, stepID: step.id, focus: focus)
            MacroStepMessages(status: status)
        case .characterCode:
            if case .characterCode(let code) = step.content {
                Text(String(format: "Character code 0x%02X, saved by another app. The trackball has no key for it, so it types nothing or a key you didn't intend. Plooperator keeps it as it is; delete this step to remove it.", code))
                    .foregroundStyle(.secondary)
            }
            MacroStepMessages(status: status)
        }
    }
}

/// A step's error and warning.
struct MacroStepMessages: View {
    let status: MacroStepStatus

    var body: some View {
        if let error = status.error {
            message(error, symbol: "exclamationmark.octagon.fill", tint: .red)
        }
        if let warning = status.warning {
            message(warning, symbol: "exclamationmark.triangle.fill", tint: .orange)
        }
    }

    private func message(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .font(.callout)
    }
}

// MARK: - Type Text

/// Edits a Type Text step: the text, how the trackball types it, and how it comes out with the
/// Mac's keyboard layout.
struct MacroTextStepEditor: View {
    @Binding var content: MacroDraftStep.Content
    let stepID: MacroDraftStep.ID
    let layout: KeyboardLayoutMap?
    let status: MacroStepStatus
    var focus: FocusState<MacroDraftStep.ID?>.Binding

    /// How the text is typed: as U.S. English text, or as key presses for the layout with an ID.
    private enum Typing: Hashable {
        case usText
        case keys(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Text to type", text: text, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
                .focused(focus, equals: stepID)
                .disabled(keyText != nil && layout == nil)
            typingChoice
            MacroStepMessages(status: status)
            layoutNote
        }
    }

    private var keyText: MacroKeyText? {
        if case .keyText(let keyText) = content { keyText } else { nil }
    }

    private var currentText: String {
        switch content {
        case .text(let text): text
        case .keyText(let keyText): keyText.text
        default: ""
        }
    }

    private var text: Binding<String> {
        Binding {
            currentText
        } set: { newText in
            if keyText == nil {
                content = .text(Self.straighteningQuotes(newText))
            } else if let layout {
                content = .keyText(MacroKeyText(text: newText, layout: layout))
            }
        }
    }

    @ViewBuilder
    private var typingChoice: some View {
        if let layout {
            Picker("Type as", selection: typing(for: layout)) {
                Text("U.S. English Text").tag(Typing.usText)
                Text("Key Presses for \(layout.name)").tag(Typing.keys(layout.identifier))
                if let keyText, keyText.layoutID != layout.identifier {
                    Text("Key Presses for \(keyText.layoutName)").tag(Typing.keys(keyText.layoutID))
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            .help(layout.typesUSTextCorrectly
                  ? "U.S. English text comes out as written with your keyboard layout, at one byte per character. Key presses also type characters such as é, but take three or more bytes each and need \(layout.name) to be the active layout."
                  : "U.S. English text takes one byte per character, but comes out right only with the U.S. layout. Key presses type exactly what you wrote with \(layout.name), but take three or more bytes per character and need \(layout.name) to be the active layout.")
        } else if let keyText {
            Text("Typed as key presses for \(keyText.layoutName)")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func typing(for layout: KeyboardLayoutMap) -> Binding<Typing> {
        Binding {
            keyText.map { Typing.keys($0.layoutID) } ?? .usText
        } set: { typing in
            switch typing {
            case .usText:
                content = .text(currentText)
            case .keys(let identifier):
                // The step's own, earlier layout can't be converted for again.
                if identifier == layout.identifier { convert(for: layout) }
            }
        }
    }

    /// Where text steps come out wrong with the Mac's layout, says so and offers to convert.
    @ViewBuilder
    private var layoutNote: some View {
        if let layout {
            switch content {
            case .text(let text) where !text.isEmpty:
                if status.error != nil {
                    if KeyboardLayoutText.convert(text, for: layout).untypeable.isEmpty {
                        note("\(layout.name) can type all of it as key presses.", symbol: "keyboard",
                             tint: .secondary, action: "Type as Key Presses",
                             help: conversionHelp(for: layout)) { convert(for: layout) }
                    }
                } else if !layout.typesUSTextCorrectly {
                    let typed = KeyboardLayoutText.firmwareOutput(text, on: layout)
                    if typed != KeyboardLayoutText.normalizingLineEndings(text) {
                        note("With \(layout.name), this types “\(MacroFormat.visible(typed))”.",
                             symbol: "exclamationmark.triangle.fill", tint: .orange,
                             action: "Convert for \(layout.name)",
                             help: conversionHelp(for: layout)) { convert(for: layout) }
                    }
                }
            case .keyText(let keyText) where keyText.layoutID != layout.identifier:
                let typed = layout.approximateText(typedBy: keyText.strokes)
                note("These key presses are for \(keyText.layoutName). With \(layout.name), they type “\(MacroFormat.visible(typed))”.",
                     symbol: "exclamationmark.triangle.fill", tint: .orange,
                     action: "Convert for \(layout.name)",
                     help: conversionHelp(for: layout)) { convert(for: layout) }
            default:
                EmptyView()
            }
        }
    }

    private func note(_ text: String, symbol: String, tint: Color, action title: String,
                      help: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label {
                Text(text)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
            }
            .font(.callout)
            Spacer(minLength: 8)
            Button(title, action: perform)
                .controlSize(.small)
                .help(help)
        }
    }

    private func conversionHelp(for layout: KeyboardLayoutMap) -> String {
        "Type the text with the keys \(layout.name) uses for each character. That takes three or more bytes per character and works only while \(layout.name) is the active layout."
    }

    private func convert(for layout: KeyboardLayoutMap) {
        content = .keyText(MacroKeyText(text: currentText, layout: layout))
    }

    /// Curly quotes, which macOS's smart quotes can put in, become straight ones: U.S. English
    /// text can only hold ASCII characters.
    private static func straighteningQuotes(_ text: String) -> String {
        String(text.map { character -> Character in
            switch character {
            case "“", "”", "„": "\""
            case "‘", "’", "‚": "'"
            default: character
            }
        })
    }
}

// MARK: - Press Shortcut

/// Edits a Press Shortcut step: record the combination or choose one from the menu, and adjust
/// the modifiers.
struct MacroShortcutStepEditor: View {
    @Binding var content: MacroDraftStep.Content
    let layout: KeyboardLayoutMap?

    /// The recorder can finish a recording that started before editing was turned off.
    @Environment(\.isEnabled) private var isEnabled

    private var modifiers: ModifierMask {
        if case .shortcut(let modifiers, _) = content { modifiers } else { [] }
    }

    private var usage: UInt8 {
        if case .shortcut(_, let usage) = content { usage } else { 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ShortcutRecorder(shortcut: recorded, kind: .shortcut,
                                 help: "Click, then press the shortcut. Shortcuts such as ⌘Q are recorded, not carried out. Ones that macOS handles itself, such as ⌘Space, can't be recorded, so choose them from the Choose menu.")
                    .frame(minWidth: 120, maxWidth: 240)
                MacroKeyMenu(title: "Choose", includesShortcuts: true, layout: layout, modifiers: modifiers) { picked, key in
                    content = .shortcut(picked ?? modifiers, key)
                }
            }
            HStack(spacing: 10) {
                MacroModifierToggles(modifiers: Binding { modifiers } set: { content = .shortcut($0, usage) })
                if let description = MacroKeyDescription.shortcut(modifiers: modifiers, usage: usage, layout: layout) {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var recorded: Binding<RecordedShortcut?> {
        Binding {
            usage == 0 ? nil : RecordedShortcut(modifiers: modifiers, usage: usage)
        } set: { shortcut in
            if let shortcut, isEnabled { content = .shortcut(shortcut.modifiers, shortcut.usage) }
        }
    }
}

// MARK: - Hold Key Down and Release Key

/// Edits a Hold Key Down or Release Key step: record the key or choose it from the menu.
struct MacroKeyStepEditor: View {
    @Binding var content: MacroDraftStep.Content
    let layout: KeyboardLayoutMap?

    /// The recorder can finish a recording that started before editing was turned off.
    @Environment(\.isEnabled) private var isEnabled

    private var usage: UInt8 {
        switch content {
        case .press(let usage), .release(let usage): usage
        default: 0
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ShortcutRecorder(shortcut: recorded, kind: .key,
                                 help: "Click, then press the key. For a modifier such as Shift, press it on its own. Modifiers you hold with another key are left out.")
                    .frame(minWidth: 120, maxWidth: 240)
                MacroKeyMenu(title: "Choose Key", layout: layout) { _, key in setUsage(key) }
            }
            if let description = MacroKeyDescription.key(usage: usage, layout: layout) {
                Text(description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Only the key counts: modifiers held while recording are left out.
    private var recorded: Binding<RecordedShortcut?> {
        Binding {
            usage == 0 ? nil : RecordedShortcut(modifiers: [], usage: usage)
        } set: { shortcut in
            if let shortcut, isEnabled { setUsage(shortcut.usage) }
        }
    }

    private func setUsage(_ usage: UInt8) {
        switch content {
        case .press: content = .press(usage)
        case .release: content = .release(usage)
        default: break
        }
    }
}

// MARK: - Wait

/// Edits a Wait step, in milliseconds.
struct MacroDelayStepEditor: View {
    @Binding var content: MacroDraftStep.Content
    let stepID: MacroDraftStep.ID
    var focus: FocusState<MacroDraftStep.ID?>.Binding

    private var milliseconds: Int {
        if case .delay(let milliseconds) = content { milliseconds } else { 0 }
    }

    var body: some View {
        let value = Binding { milliseconds } set: { content = .delay($0) }
        HStack(spacing: 6) {
            TextField("Milliseconds", value: value, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .focused(focus, equals: stepID)
                .accessibilityLabel("Wait time in milliseconds")
            Stepper("Wait time", value: value, in: 0...99_999, step: 50)
                .labelsHidden()
            Text("ms")
                .foregroundStyle(.secondary)
            if milliseconds >= 1000 {
                Text("(\(MacroCodec.formatDelay(milliseconds)))")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
