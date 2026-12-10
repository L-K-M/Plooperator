import SwiftUI

/// How to change the settings the A+ keeps to itself (DPI, left-handed mode and so on), built
/// from the current keymap, with what the lights mean.
struct ControlLayerSection: View {
    let guide: ControlLayerGuide
    let describer: KeyDescriber

    /// Only the A+ has a Control layer with functions Plooperator knows.
    static func isShown(for profile: DeviceProfile) -> Bool {
        profile.id == DeviceProfile.aplus.id && !profile.customKeycodes.isEmpty
    }

    var body: some View {
        Section("Trackball settings") {
            Text("DPI, left-handed mode, scroll types, drag-scroll mode and LED brightness are stored on the trackball. Apps can't read or change them, so you change them with the trackball's own buttons, on \(layerName).")
            if guide.isUnreachable {
                Label {
                    Text("Nothing turns on \(layerName) any more, so these settings can't be changed. Give a button the action “Toggle \(describer.layerLabel(guide.layer))” (under Layers in the button inspector), or restore the factory buttons.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } else {
                GuideStep(number: 1, title: "Turn on \(layerName)") { entering }
                GuideStep(number: 2, title: "Press a button to change a setting") { settings }
                GuideStep(number: 3, title: "Leave \(layerName)") { leaving }
            }
            GuideLightLegend(controlLayer: layerName)
        }
    }

    private var layerName: String { describer.layerReference(guide.layer) }

    // MARK: Steps

    @ViewBuilder
    private var entering: some View {
        if guide.waysAreTheSameInEveryMode, let mode = guide.modes.first {
            ways(in: mode)
        } else {
            ForEach(guide.modes, id: \.state) { mode in
                VStack(alignment: .leading, spacing: 4) {
                    GuideModeTitle(state: mode.state)
                    ways(in: mode)
                }
            }
        }
    }

    @ViewBuilder
    private func ways(in mode: ControlLayerGuide.Mode) -> some View {
        if !mode.ways.isEmpty {
            GuideStepList(steps: mode.ways, describer: describer)
        } else if mode.isReachable {
            Text("Only through another layer. The layer pages show which buttons switch layers.")
                .foregroundStyle(.secondary)
        } else {
            GuideWarning(text: "Nothing turns on \(layerName) in this mode.")
        }
    }

    @ViewBuilder
    private var settings: some View {
        if guide.settings.isEmpty {
            Text("No button on \(layerName) changes a trackball setting. Give its buttons functions from the Trackball category in the button inspector.")
                .foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
                ForEach(guide.settings) { setting in
                    GridRow {
                        Text(setting.button.name)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(setting.function.name)
                            if !setting.function.detail.isEmpty {
                                Text(setting.function.detail)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private var leaving: some View {
        let kinds = guide.entryKinds
        if let text = ControlLayerGuide.leavingText(for: kinds, layerName: layerName) {
            Text(text)
        } else if guide.exitsAreTheSameInEveryMode, let mode = guide.modes.first {
            exits(in: mode, kinds: kinds)
        } else {
            ForEach(guide.modes, id: \.state) { mode in
                VStack(alignment: .leading, spacing: 4) {
                    GuideModeTitle(state: mode.state)
                    exits(in: mode, kinds: kinds)
                }
            }
        }
    }

    /// The buttons that leave the layer, for the ways in that `kinds` lists. With no way in from
    /// the start state, the layer is turned on from another layer.
    @ViewBuilder
    private func exits(in mode: ControlLayerGuide.Mode, kinds: Set<ControlLayerGuide.EntryKind>) -> some View {
        let madeBase = !kinds.isDisjoint(with: [.base, .savedBase])
        if !madeBase || !kinds.isDisjoint(with: [.latch, .hold, .oneShot]) {
            if mode.exits.isEmpty {
                GuideWarning(text: "No button on \(layerName) turns it off again. Unplug the trackball and plug it back in to leave it.")
            } else {
                GuideStepList(steps: mode.exits, describer: describer)
            }
        }
        if madeBase {
            Text("A button that makes \(layerName) the base layer keeps it on until a button makes another layer the base.")
            if !mode.baseExits.isEmpty {
                GuideStepList(steps: mode.baseExits, describer: describer)
            } else if kinds.contains(.savedBase) {
                GuideWarning(text: "No button on \(layerName) makes another layer the base, and the trackball keeps it as the base after unplugging. Give a button on \(layerName) the action “Make it the base layer (saved)” for \(describer.layerReference(0)), then press it.")
            } else {
                GuideWarning(text: "No button on \(layerName) makes another layer the base. Unplug the trackball and plug it back in to leave it.")
            }
        }
    }
}

// MARK: - Building blocks

/// A numbered step with its title and details.
private struct GuideStep<Content: View>: View {
    let number: Int
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "\(number).circle.fill")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                content
            }
        }
        .padding(.vertical, 2)
    }
}

/// Buttons and what they do, one per line.
private struct GuideStepList: View {
    let steps: [ControlLayerGuide.Step]
    let describer: KeyDescriber

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
            ForEach(steps) { step in
                GridRow {
                    Text(step.button.name)
                    Text(describer.describe(step.keycode).title)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The name of a start state, with the colour the lights show in it.
private struct GuideModeTitle: View {
    let state: StartState

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(APlusIllustration.color(forLayer: state.layers.max() ?? 0).gradient)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(state.name?.capitalizedFirst ?? "After starting up")
                    .font(.subheadline.weight(.semibold))
                InfoTip(APlusLights.modeHelp)
            }
        }
    }
}

private struct GuideWarning: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }
}

/// What the A+ lights say when a setting changes.
private struct GuideLightLegend: View {
    let controlLayer: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What the lights mean")
                .font(.headline)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                row("One long blink", "The setting is now on (the lights blink once, for 400 ms).")
                row("Two short blinks", "The setting is now off.")
                row("1 to 5 blinks", "Cycle DPI: 1 blink for 600 DPI, 2 for 900, 3 for 1200, 4 for 1600 and 5 for 2400. 900 DPI is the default.")
                row("Brighter or dimmer", "Cycle LED Brightness steps through four levels. The lights can't be switched off.")
                // keymap.c: red only when the Control layer becomes the highest one turned on
                // (layer_state_set_user); volume while it is turned on (layer_state_is).
                row("Red", "Turning on \(controlLayer) makes the lights red, unless a higher layer is already turned on. While it is turned on, both wheels change the volume. \(APlusLights.otherColours)")
            }
        }
        .padding(.vertical, 2)
    }

    private func row(_ signal: String, _ meaning: String) -> some View {
        GridRow {
            Text(signal)
                .foregroundStyle(.secondary)
            Text(meaning)
        }
        .accessibilityElement(children: .combine)
    }
}
