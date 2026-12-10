import SwiftUI

/// The Ploopy A+ seen from above, with a label for every button, in the style of Ploopy's
/// keymap card. Clicking a button or its label selects it. The labels are buttons, so keyboard
/// navigation (Tab and Space) reaches them too.
struct APlusIllustration: View {
    let buttons: [ButtonPresentation]
    let layer: Int
    let layerName: (Int) -> String
    @Binding var selection: MatrixPosition?

    @State private var hovered: MatrixPosition?

    var body: some View {
        GeometryReader { proxy in
            let layout = Layout(size: proxy.size)
            ZStack(alignment: .topLeading) {
                deviceBody(layout)
                ForEach(buttons) { button in
                    if let part = APlusGeometry.part(for: button.spec.position) {
                        partView(button, part: part, layout: layout)
                    }
                }
                ForEach(buttons) { button in
                    if let part = APlusGeometry.part(for: button.spec.position) {
                        leaderLine(part: part, layout: layout, highlighted: selection == button.id)
                    }
                }
                ForEach(buttons) { button in
                    if let part = APlusGeometry.part(for: button.spec.position) {
                        label(button, part: part, layout: layout)
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(APlusGeometry.contentBounds.width / APlusGeometry.contentBounds.height, contentMode: .fit)
    }

    /// The colour the A+ lights switch to when the layer becomes the highest one turned on
    /// (`layer_state_set_user`, which runs when QMK's `layer_state` changes; a layer made the base
    /// with DF or PDF doesn't count, see `APlusLights`). Layer 0's blue is also the colour while no
    /// layer is turned on. For layers 3 and up the firmware sets cyan, but the colour layer that
    /// stays on paints over it at once, so the lights don't change; those layers get grey.
    static func color(forLayer layer: Int) -> Color {
        switch layer {
        case 0: .blue
        case 1: .green
        case 2: .red
        default: .gray
        }
    }

    /// The tooltip of a layer's colour dot.
    static func lightHelp(forLayer layer: Int) -> String {
        switch layer {
        case 0:
            "The trackball's lights show this colour while no layer above this one is turned on. Making a layer the base layer doesn't change the colour. \(APlusLights.otherColours)"
        case 1, 2:
            "While this is the highest-numbered layer that is turned on, the trackball's lights show this colour. Making a layer the base layer doesn't change the colour. \(APlusLights.otherColours)"
        default:
            "The trackball's lights don't change when this becomes the highest-numbered layer that is on, so they can't tell you when it is on."
        }
    }

    /// What turning the wheel does. The firmware decides it, not the keymap: while the Control
    /// layer is turned on (`layer_state_is`, so not as the base layer), both wheels change the
    /// volume. Otherwise one wheel goes up and down and the other left and right, swapped in
    /// left-handed mode, and each direction scrolls or presses arrow keys. Those settings are
    /// stored on the trackball, where Plooperator can't read them, so the caption doesn't guess;
    /// `turnHelp` explains.
    static func turnCaption(column: Int, layer: Int) -> String? {
        guard column == 6 || column == 7 else { return nil }
        return layer == 2 ? "Turn: volume" : "Turn: scroll or arrows"
    }

    /// What turning the wheel does, in more words than `turnCaption`: the text of the ⓘ after the
    /// caption, and of the tooltip on the wheel and its label, after the button's name. In
    /// right-handed mode the firmware scrolls up and down with the left wheel (column 6) and left
    /// and right with the right one (column 7).
    static func turnHelp(column: Int, layer: Int) -> String? {
        guard column == 6 || column == 7 else { return nil }
        if layer == 2 {
            return "While the Control layer is turned on, turning either wheel changes the volume. Plooperator can't change what turning does."
        }
        if column == 6 {
            return "Turning this wheel scrolls up and down, or left and right in left-handed mode. Natural scrolling in System Settings › Mouse decides which way. If you used the Control layer to switch that direction to arrow keys, it presses arrow keys instead. While the Control layer is turned on, it changes the volume. Plooperator can't read or change what turning does."
        }
        return "Turning this wheel scrolls left and right, or up and down in left-handed mode. Natural scrolling in System Settings › Mouse decides which way. If you used the Control layer to switch that direction to arrow keys, it presses arrow keys instead. While the Control layer is turned on, it changes the volume. Plooperator can't read or change what turning does."
    }

    // MARK: Layout

    struct Layout {
        let scale: CGFloat
        let origin: CGPoint

        init(size: CGSize) {
            let bounds = APlusGeometry.contentBounds
            scale = max(0.1, min(size.width / bounds.width, size.height / bounds.height))
            origin = CGPoint(x: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                             y: (size.height - bounds.height * scale) / 2 - bounds.minY * scale)
        }

        var transform: CGAffineTransform {
            CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: scale, y: scale)
        }

        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
        func length(_ value: CGFloat) -> CGFloat { value * scale }

        /// Label text size: grows with the drawing, within readable limits.
        var fontSize: CGFloat { min(15, max(10, scale * 5.4)) }
    }

    // MARK: Drawing

    private func deviceBody(_ layout: Layout) -> some View {
        let outline = APlusGeometry.bodyPath.applying(layout.transform)
        let inner = APlusGeometry.innerBodyPath.applying(layout.transform)
        let ball = APlusGeometry.ballPath.applying(layout.transform)
        let ballRect = ball.boundingRect
        let ringColor = Self.color(forLayer: layer)
        return ZStack {
            outline.fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.18), radius: layout.length(4), y: layout.length(1.5))
            outline.stroke(Color.primary.opacity(0.55), lineWidth: 1.6)
            inner.stroke(Color.primary.opacity(0.35), lineWidth: 1.2)
            ball.fill(
                RadialGradient(colors: [Color.white.opacity(0.95), ringColor.opacity(0.10)],
                               center: UnitPoint(x: 0.38, y: 0.34), startRadius: 0,
                               endRadius: ballRect.width * 0.62))
            ball.stroke(ringColor.gradient, lineWidth: layout.length(2.6))
            // A small glint, as on the keymap card.
            glint(in: ballRect)
                .stroke(ringColor.opacity(0.7), lineWidth: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func glint(in ballRect: CGRect) -> Path {
        let rect = CGRect(x: ballRect.midX + ballRect.width * 0.16, y: ballRect.minY + ballRect.height * 0.14,
                          width: ballRect.width * 0.11, height: ballRect.height * 0.15)
        let rotation = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .rotated(by: -.pi / 6)
            .translatedBy(x: -rect.midX, y: -rect.midY)
        return Path(roundedRect: rect, cornerRadius: rect.width * 0.3).applying(rotation)
    }

    @ViewBuilder
    private func partView(_ button: ButtonPresentation, part: APlusGeometry.Part, layout: Layout) -> some View {
        let path = part.path.applying(layout.transform)
        let isSelected = selection == button.id
        let isHovered = hovered == button.id
        ZStack {
            path.fill(isSelected ? Color.accentColor.opacity(0.35)
                      : isHovered ? Color.primary.opacity(0.10) : Color.primary.opacity(0.035))
            path.stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.5),
                        lineWidth: isSelected ? 2.2 : 1.3)
            if button.spec.kind == .wheelPress {
                knurl(for: button.spec.position, layout: layout)
                    .stroke(Color.primary.opacity(isSelected ? 0.6 : 0.3), lineWidth: 1)
            }
        }
        .contentShape(path)
        .onTapGesture { selection = button.id }
        .onHover { inside in
            if inside { hovered = button.id } else if hovered == button.id { hovered = nil }
        }
        .help(tooltip(for: button))
        .accessibilityHidden(true)
    }

    /// Grip marks around the rim of a wheel.
    private func knurl(for position: MatrixPosition, layout: Layout) -> Path {
        let center = position.column == 6 ? APlusGeometry.leftWheelCenter : APlusGeometry.rightWheelCenter
        let outer = APlusGeometry.wheelRadius - 1.2
        let inner = APlusGeometry.wheelRadius - 3.4
        var path = Path()
        for step in 0..<30 {
            let angle = Double(step) / 30 * 2 * .pi
            path.move(to: CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner))
            path.addLine(to: CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer))
        }
        path.addPath(APlusGeometry.circle(center, APlusGeometry.wheelRadius * 0.45))
        return path.applying(layout.transform)
    }

    private func leaderLine(part: APlusGeometry.Part, layout: Layout, highlighted: Bool) -> some View {
        let start = layout.point(part.anchor)
        let end = layout.point(part.labelPoint)
        return Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(highlighted ? Color.accentColor : Color.primary.opacity(0.7),
                style: StrokeStyle(lineWidth: max(2, layout.length(0.9)), lineCap: .round,
                                   dash: [0.01, max(4, layout.length(1.9))]))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func label(_ button: ButtonPresentation, part: APlusGeometry.Part, layout: Layout) -> some View {
        let anchorPoint = layout.point(part.labelPoint)
        let size: CGSize
        let alignment: Alignment
        let center: CGPoint
        switch part.side {
        case .left:
            size = APlusGeometry.sideLabelSize
            alignment = .trailing
            center = CGPoint(x: anchorPoint.x - layout.length(size.width) / 2, y: anchorPoint.y)
        case .right:
            size = APlusGeometry.sideLabelSize
            alignment = .leading
            center = CGPoint(x: anchorPoint.x + layout.length(size.width) / 2, y: anchorPoint.y)
        case .top:
            size = APlusGeometry.topLabelSize
            alignment = .bottom
            center = CGPoint(x: anchorPoint.x, y: anchorPoint.y - layout.length(size.height) / 2)
        case .bottom:
            size = APlusGeometry.bottomLabelSize
            alignment = .top
            center = CGPoint(x: anchorPoint.x, y: anchorPoint.y + layout.length(size.height) / 2)
        }
        let isWheel = button.spec.kind == .wheelPress
        let horizontal: HorizontalAlignment = part.side == .left ? .trailing : part.side == .right ? .leading : .center
        return VStack(alignment: horizontal, spacing: 0) {
            Button {
                selection = button.id
            } label: {
                ButtonLabel(button: button,
                            inheritedLayerName: button.inheritedFrom.map(layerName),
                            header: isWheel ? "Press" : nil,
                            alignment: horizontal,
                            fontSize: layout.fontSize,
                            isSelected: selection == button.id)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tooltip(for: button))
            .accessibilityLabel(button.spec.name)
            .accessibilityValue(button.accessibilityValue)
            .accessibilityAddTraits(selection == button.id ? .isSelected : [])
            wheelCaption(for: button, alignment: horizontal, layout: layout)
        }
        .frame(width: layout.length(size.width), height: layout.length(size.height), alignment: alignment)
        .position(center)
    }

    /// What turning a wheel does, under the wheel's label. It isn't part of the label's button,
    /// so the ⓘ after it can be a button of its own; clicking the caption still selects the wheel.
    @ViewBuilder
    private func wheelCaption(for button: ButtonPresentation, alignment: HorizontalAlignment,
                              layout: Layout) -> some View {
        let column = button.spec.position.column
        if let caption = Self.turnCaption(column: column, layer: layer),
           let tip = Self.turnHelp(column: column, layer: layer) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(caption)
                    .font(.system(size: layout.fontSize * 0.78))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(alignment.textAlignment)
                    .lineLimit(2)
                    .help(tip)
                    .onTapGesture { selection = button.id }
                // The label font's size, so the ⓘ stays big enough to hit.
                InfoTip(tip)
                    .font(.system(size: layout.fontSize))
            }
            .padding(.horizontal, 6)
        }
    }

    /// The tooltip of a button's drawn part and of its label: the button's name, and for a wheel
    /// what turning it does.
    private func tooltip(for button: ButtonPresentation) -> String {
        guard let turn = Self.turnHelp(column: button.spec.position.column, layer: layer) else {
            return button.spec.name
        }
        return "\(button.spec.name). \(turn)"
    }
}
