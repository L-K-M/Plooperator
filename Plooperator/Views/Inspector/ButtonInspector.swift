import SwiftUI

/// The inspector for one button on one layer: what it does now, its factory setting, and the
/// picker for a new action.
struct ButtonInspector: View {
    let session: DeviceSession
    let layer: Int
    let spec: ButtonSpec
    let describer: KeyDescriber
    let onEditMacros: () -> Void

    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let keycode = session.keycode(layer: layer, position: spec.position) ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                currentAction(keycode)
                factoryRow(keycode)
                Divider()
                ActionPicker(current: keycode, layer: layer, profile: session.profile,
                             layerCount: session.layerCount, macroCount: session.macroCount,
                             describer: describer, isEnabled: session.phase == .ready && !session.isBusy,
                             onAssign: assign, onEditMacros: onEditMacros)
            }
            .padding(16)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(spec.name)
                    .font(.title3.weight(.semibold))
                // The text names the A+'s Scroll Type functions and Control layer.
                if spec.kind == .wheelPress && session.profile.illustration == .aplus {
                    InfoTip("Here you choose what pressing the wheel does. The trackball decides what turning it does: scrolling, or arrow keys if you switched that with a Scroll Type function, and the volume while the Control layer is turned on. Natural scrolling in System Settings › Mouse decides which way it scrolls.")
                }
            }
            Text("On \(describer.layerReference(layer))")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func currentAction(_ keycode: UInt16) -> some View {
        let own = describer.describe(keycode)
        let effective = session.effectiveKeycode(layer: layer, position: spec.position)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: own.symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(own.title)
                            .font(.headline)
                        if let caption = own.caption {
                            Text(caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if keycode == 0x0001, let effective, effective.fromLayer != layer {
                        let inherited = describer.describe(effective.keycode)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("Currently: \(inherited.title), from \(describer.layerReference(effective.fromLayer)).")
                            // On layer 1 no layer lies between this one and the base.
                            if layer > 1 {
                                InfoTip("Plooperator can't read which layers are on, so it shows what this button does on the base layer. If a layer between the base and this one is on, the button does what it does there instead.")
                            }
                        }
                        .font(.callout)
                    }
                    if !own.detail.isEmpty {
                        Text(own.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: "\(own.qmkName) · \(String(format: "0x%04X", keycode))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .textSelection(.enabled)
                        InfoTip("This action's name and number in QMK, the trackball's firmware. QMK names keys as on a U.S. keyboard. The number is what the trackball stores; you can enter one under Other › QMK keycode.")
                    }
                    .font(.caption)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func factoryRow(_ keycode: UInt16) -> some View {
        if let factory = session.profile.factoryKeycode(layer: layer, position: spec.position) {
            HStack(alignment: .firstTextBaseline) {
                if factory == keycode {
                    Label("Factory setting", systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Factory setting: \(describer.describe(factory).title)")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer()
                    Button("Restore") { assign(factory) }
                        .disabled(session.isBusy || session.phase != .ready)
                        .help("Give this button its factory setting again, on this layer only")
                }
            }
            .font(.callout)
        }
    }

    private func assign(_ keycode: UInt16) {
        let name = "Change \(spec.name)"
        Task {
            await session.assign(keycode, layer: layer, position: spec.position, undoManager: undoManager,
                                 actionName: name)
        }
    }
}
