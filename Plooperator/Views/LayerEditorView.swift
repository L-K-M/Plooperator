import SwiftUI

/// One layer of the keymap: the device drawing with every button's action, warnings about
/// unreachable layers, and the inspector for the selected button.
struct LayerEditorView: View {
    let session: DeviceSession
    let layer: Int
    @Binding var selection: MatrixPosition?
    @Binding var showsInspector: Bool
    let onEditMacros: () -> Void
    /// Asks about mirroring the base layer onto this one, if this is the layer that mirrors it.
    var onMirrorBaseLayer: (() -> Void)? = nil

    var body: some View {
        let describer = session.describer
        let profile = session.profile
        let buttons = presentations(describer: describer)
        VStack(alignment: .leading, spacing: 0) {
            header(describer: describer)
                .padding(.horizontal, 24)
                .padding(.top, 18)
            warnings(describer: describer)
                .padding(.horizontal, 24)
                .padding(.top, 10)
            illustration(buttons, describer: describer, profile: profile)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Grey on the text alone: the ⓘ's popover inherits the stack's environment.
                Text("Click a button to change what it does. Button changes are saved on the trackball right away.")
                    .foregroundStyle(.secondary)
                if let legend = Self.legend(for: buttons) {
                    InfoTip(legend)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 14)
        }
        .inspector(isPresented: $showsInspector) {
            Group {
                if let selection, let spec = profile.buttons.first(where: { $0.position == selection }) {
                    ButtonInspector(session: session, layer: layer, spec: spec, describer: describer,
                                    onEditMacros: onEditMacros)
                        .id("\(layer)-\(selection)")
                } else {
                    ContentUnavailableView("No Button Selected", systemImage: "cursorarrow.click",
                                           description: Text("Click a button in the drawing to see and change what it does."))
                }
            }
            .inspectorColumnWidth(min: 290, ideal: 330, max: 460)
        }
    }

    private func header(describer: KeyDescriber) -> some View {
        let info = session.profile.layers[layer]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if session.profile.illustration == .aplus {
                    Circle()
                        .fill(APlusIllustration.color(forLayer: layer).gradient)
                        .frame(width: 11, height: 11)
                        .help(APlusIllustration.lightHelp(forLayer: layer))
                }
                Text(info?.name ?? "Layer \(layer)")
                    .font(.title2.weight(.semibold))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // A layer without a name of its own already has “Layer N” as its title.
                    if info != nil {
                        Text("Layer \(layer)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    InfoTip("Each layer is a full set of button actions. Layer actions turn layers on and off, and the highest-numbered layer that is on decides what a button does, unless it is set to “Same as layer below”.")
                }
                if let onMirrorBaseLayer, session.profile.layerMirror?.target == layer {
                    Spacer(minLength: 12)
                    Button("Mirror Base Layer…", action: onMirrorBaseLayer)
                        .disabled(session.phase != .ready || session.isBusy)
                        .help("Replace this layer's buttons with the base layer's, mirrored left to right")
                }
            }
            if let detail = info?.detail, !detail.isEmpty {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(detail)
                        .foregroundStyle(.secondary)
                    if let tip = info?.tip {
                        InfoTip(tip)
                    }
                }
            } else if layer > 0 {
                Text("Buttons marked “same as” keep what they do on the base layer. Give a button on another layer a layer action to use this one.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func warnings(describer: KeyDescriber) -> some View {
        ForEach(session.layerWarnings, id: \.self) { warning in
            Label {
                Text(message(for: warning, describer: describer))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func message(for warning: LayerAnalysis.Warning, describer: KeyDescriber) -> String {
        switch warning {
        case .unreachable(let target, let mode):
            let reference = describer.layerReference(target)
            var text = mode.map { "In \($0), nothing turns on \(reference), so its buttons can't be used." }
                ?? "Nothing turns on \(reference), so its buttons can't be used."
            if session.profile.illustration == .aplus && target == 2 {
                text += " You need it to change DPI and the other trackball settings. Give a button the action “Toggle Control layer” (Layers), or restore a wheel press to its factory setting."
            } else {
                text += " Give a button on another layer a layer action for it."
            }
            return text
        case .noWayBack(let target, let mode):
            let reference = describer.layerReference(target).capitalizedFirst
            let when = mode.map { " in \($0)" } ?? ""
            return "\(reference) has no button that turns it off again\(when). Assign “Toggle \(describer.layerLabel(target))” to a button on it."
        }
    }

    @ViewBuilder
    private func illustration(_ buttons: [ButtonPresentation], describer: KeyDescriber,
                              profile: DeviceProfile) -> some View {
        switch profile.illustration {
        case .aplus:
            APlusIllustration(buttons: buttons, layer: layer, layerName: { describer.layerLabel($0) },
                              selection: $selection)
        case .grid:
            GridIllustration(buttons: buttons, bounds: profile.layoutBounds, layerName: { describer.layerLabel($0) },
                             selection: $selection)
        }
    }

    private func presentations(describer: KeyDescriber) -> [ButtonPresentation] {
        session.profile.buttons.map { spec in
            let own = session.keycode(layer: layer, position: spec.position) ?? 0
            let effective = session.effectiveKeycode(layer: layer, position: spec.position)
            let shown = effective?.keycode ?? own
            let from = effective.map(\.fromLayer)
            let factory = session.profile.factoryKeycode(layer: layer, position: spec.position)
            return ButtonPresentation(spec: spec, effective: describer.describe(shown),
                                      inheritedFrom: from.flatMap { $0 == layer ? nil : $0 },
                                      isModified: factory.map { $0 != own } ?? false)
        }
    }

    /// Explains the marks the drawing shows on this layer, or nil when it shows none.
    private static func legend(for buttons: [ButtonPresentation]) -> String? {
        var sentences: [String] = []
        if buttons.contains(where: \.isModified) {
            sentences.append("A dot marks a button changed from its factory setting.")
        }
        if buttons.contains(where: \.isInherited) {
            sentences.append("A grey action marked “↓ same as” comes from a lower layer, because the button is set to “Same as layer below” on this layer.")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}
