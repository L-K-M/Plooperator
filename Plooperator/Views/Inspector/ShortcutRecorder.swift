import AppKit
import SwiftUI

/// A key combination as QMK stores it: modifiers plus one HID key usage.
struct RecordedShortcut: Equatable {
    let modifiers: ModifierMask
    let usage: UInt8

    var keycode: UInt16 { KeyAction.modified(modifiers, usage).rawValue }

    /// How the recorder shows it, with `layout`'s key caps: "⌘Z", or a key on its own by name
    /// ("Z", "Return").
    func label(on layout: KeyboardLayoutMap?) -> String {
        modifiers.isEmpty ? KeyDescriber.keyTitle(usage, on: layout)
                          : KeyDescriber.combination(modifiers, usage, on: layout)
    }
}

/// A field that records the next key combination pressed while it has focus. Pressing a
/// modifier on its own records that modifier key. Menu shortcuts are captured too, so ⌘Q can be
/// recorded without quitting the app. Keys are labeled as the Mac's keyboard layout labels them.
/// While disabled, it doesn't record, and a recording in progress stops. Its `kind` says whether
/// it keeps the modifiers held with a key, and its texts ask for that.
struct ShortcutRecorder: View {
    @Binding var shortcut: RecordedShortcut?
    /// What the field keeps of the keys pressed, and so what it asks for. No default: every field
    /// says whether it keeps modifiers.
    let kind: Kind
    /// The field's tooltip. It is set on the AppKit view, which covers the whole field, rather
    /// than with SwiftUI's `help(_:)`.
    var help: String? = nil
    @State private var isRecording = false
    @State private var heldModifiers: ModifierMask = []
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        ZStack {
            RecorderRepresentable(isEnabled: isEnabled, help: help, isRecording: $isRecording,
                                  heldModifiers: $heldModifiers) { recorded in
                shortcut = kind.kept(from: recorded)
            }
            HStack(spacing: 6) {
                Image(systemName: isRecording ? "record.circle" : "keyboard")
                    .foregroundStyle(isRecording ? Color.red : Color.secondary)
                    .symbolEffect(.pulse, isActive: isRecording)
                Text(prompt)
                    .foregroundStyle(shortcut == nil || isRecording ? .secondary : .primary)
                    .font(shortcut != nil && !isRecording ? .body.weight(.medium) : .body)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .allowsHitTesting(false)
        }
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: isRecording ? 2 : 1))
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.accessibilityLabel)
        .accessibilityValue(prompt)
        .accessibilityHint(kind.accessibilityHint)
    }

    private var prompt: String {
        kind.prompt(isRecording: isRecording, heldModifiers: heldModifiers, recorded: shortcut,
                    layout: KeyboardLayoutMonitor.shared.layout)
    }
}

extension ShortcutRecorder {
    /// What a recorder field keeps of the keys pressed, which decides what it asks for.
    enum Kind {
        /// A key with the modifiers held with it, such as ⌘Z, or a key on its own (the button
        /// inspector, Press Shortcut steps).
        case shortcut
        /// One key (Hold Key Down and Release Key steps). Modifiers held with another key are left
        /// out; a modifier pressed and let go on its own is that key.
        case key

        /// What the field keeps of `pressed`.
        func kept(from pressed: RecordedShortcut) -> RecordedShortcut {
            switch self {
            case .shortcut: pressed
            case .key: RecordedShortcut(modifiers: [], usage: pressed.usage)
            }
        }

        /// The field's text, also its accessibility value: what to press while recording, else
        /// the recorded key or shortcut as `layout` labels it, else how to start.
        func prompt(isRecording: Bool, heldModifiers: ModifierMask, recorded: RecordedShortcut?,
                    layout: KeyboardLayoutMap?) -> String {
            switch (self, isRecording) {
            case (.shortcut, true):
                heldModifiers.isEmpty ? "Press a key or shortcut…" : "\(heldModifiers.symbols) …"
            case (.key, true):
                // Held modifiers aren't shown: they're left out unless let go on their own.
                "Press a key…"
            case (.shortcut, false):
                recorded?.label(on: layout) ?? "Click to record a shortcut"
            case (.key, false):
                recorded?.label(on: layout) ?? "Click to record a key"
            }
        }

        var accessibilityLabel: String {
            switch self {
            case .shortcut: "Shortcut recorder"
            case .key: "Key recorder"
            }
        }

        var accessibilityHint: String {
            switch self {
            case .shortcut: "Click, then press the key or shortcut to record."
            case .key: "Click, then press the key to record. For a modifier such as Shift, press it on its own. Modifiers you hold with another key are left out."
            }
        }
    }
}

private struct RecorderRepresentable: NSViewRepresentable {
    let isEnabled: Bool
    let help: String?
    @Binding var isRecording: Bool
    @Binding var heldModifiers: ModifierMask
    let onRecord: (RecordedShortcut) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.delegate = context.coordinator
        view.isEnabled = isEnabled
        view.toolTip = help
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        context.coordinator.parent = self
        view.isEnabled = isEnabled
        view.toolTip = help
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: ShortcutRecorderViewDelegate {
        var parent: RecorderRepresentable
        init(parent: RecorderRepresentable) { self.parent = parent }

        func recorderDidChangeRecording(_ recording: Bool) {
            parent.isRecording = recording
            if !recording { parent.heldModifiers = [] }
        }

        func recorderDidChangeModifiers(_ modifiers: ModifierMask) {
            parent.heldModifiers = modifiers
        }

        func recorderDidRecord(_ shortcut: RecordedShortcut) {
            parent.onRecord(shortcut)
        }
    }
}

@MainActor
protocol ShortcutRecorderViewDelegate: AnyObject {
    func recorderDidChangeRecording(_ recording: Bool)
    func recorderDidChangeModifiers(_ modifiers: ModifierMask)
    func recorderDidRecord(_ shortcut: RecordedShortcut)
}

/// The AppKit side of `ShortcutRecorder`: it records while it is the first responder.
final class ShortcutRecorderView: NSView {
    weak var delegate: ShortcutRecorderViewDelegate?

    /// SwiftUI's `isEnabled`. A disabled recorder takes no keyboard focus and records nothing, and
    /// a recording in progress stops.
    var isEnabled = true {
        didSet {
            guard oldValue, !isEnabled else { return }
            // Not at once: SwiftUI sets this while updating views, and ending the recording
            // changes view state.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.stopRecordingIfDisabled() }
            }
        }
    }

    /// A modifier key that went down with no other key yet; released alone, it is recorded.
    private var loneModifier: UInt8?

    override var acceptsFirstResponder: Bool { isEnabled }
    override var focusRingType: NSFocusRingType { get { .none } set {} }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return super.mouseDown(with: event) }
        if window?.firstResponder === self {
            window?.makeFirstResponder(nil)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        guard isEnabled else { return false }
        loneModifier = nil
        delegate?.recorderDidChangeRecording(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        loneModifier = nil
        delegate?.recorderDidChangeRecording(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled else { return super.keyDown(with: event) }
        record(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isEnabled, window?.firstResponder === self, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        record(event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        guard isEnabled else { return super.flagsChanged(with: event) }
        let modifiers = MacKeyMapping.modifiers(from: event.modifierFlags)
        delegate?.recorderDidChangeModifiers(modifiers)
        guard let usage = MacKeyMapping.hidUsage(forVirtualKey: event.keyCode),
              MacKeyMapping.modifierUsages.contains(usage) else { return }
        let isDown = event.modifierFlags.contains(Self.flag(forModifierUsage: usage))
        if isDown {
            // Only a single modifier pressed on its own counts.
            loneModifier = modifiers.withoutSide.rawValue.nonzeroBitCount == 1 ? usage : nil
        } else if loneModifier == usage {
            loneModifier = nil
            finish(RecordedShortcut(modifiers: [], usage: usage))
        } else {
            loneModifier = nil
        }
    }

    private func record(_ event: NSEvent) {
        loneModifier = nil
        guard !event.isARepeat, let usage = MacKeyMapping.hidUsage(forVirtualKey: event.keyCode) else {
            NSSound.beep()
            return
        }
        finish(RecordedShortcut(modifiers: MacKeyMapping.modifiers(from: event.modifierFlags), usage: usage))
    }

    private func finish(_ shortcut: RecordedShortcut) {
        delegate?.recorderDidRecord(shortcut)
        window?.makeFirstResponder(nil)
    }

    private func stopRecordingIfDisabled() {
        guard !isEnabled, window?.firstResponder === self else { return }
        window?.makeFirstResponder(nil)
    }

    private static func flag(forModifierUsage usage: UInt8) -> NSEvent.ModifierFlags {
        switch usage {
        case 0xE0, 0xE4: .control
        case 0xE1, 0xE5: .shift
        case 0xE2, 0xE6: .option
        default: .command
        }
    }
}
