import SwiftUI

/// A generic drawing for devices without a dedicated illustration: one rounded key per button,
/// placed as in the device's VIA layout, with its action written on it. The keys are buttons, so
/// keyboard navigation (Tab and Space) reaches them too.
struct GridIllustration: View {
    let buttons: [ButtonPresentation]
    let bounds: CGRect
    let layerName: (Int) -> String
    @Binding var selection: MatrixPosition?

    @State private var hovered: MatrixPosition?

    var body: some View {
        GeometryReader { proxy in
            let unit = unitSize(for: proxy.size)
            let width = bounds.width * unit
            let height = bounds.height * unit
            ZStack(alignment: .topLeading) {
                ForEach(buttons) { button in
                    key(button, unit: unit)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(bounds.width / max(bounds.height, 0.1), contentMode: .fit)
    }

    private func unitSize(for size: CGSize) -> CGFloat {
        guard bounds.width > 0, bounds.height > 0 else { return 60 }
        return min(140, min(size.width / bounds.width, size.height / bounds.height))
    }

    private func key(_ button: ButtonPresentation, unit: CGFloat) -> some View {
        let frame = button.spec.frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let rect = CGRect(x: frame.minX * unit, y: frame.minY * unit, width: frame.width * unit, height: frame.height * unit)
            .insetBy(dx: 4, dy: 4)
        let isSelected = selection == button.id
        let isHovered = hovered == button.id
        let shape = RoundedRectangle(cornerRadius: min(14, unit * 0.18), style: .continuous)
        return Button {
            selection = button.id
        } label: {
            ButtonLabel(button: button,
                        inheritedLayerName: button.inheritedFrom.map(layerName),
                        fontSize: min(14, max(10, unit * 0.16)),
                        isSelected: false)
                .padding(6)
                .frame(width: rect.width, height: rect.height)
                .background {
                    shape.fill(isSelected ? Color.accentColor.opacity(0.25)
                               : isHovered ? Color.primary.opacity(0.09) : Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                }
                .overlay {
                    shape.stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.35), lineWidth: isSelected ? 2 : 1)
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = button.id } else if hovered == button.id { hovered = nil }
        }
        .help(button.spec.name)
        .offset(x: rect.minX, y: rect.minY)
        .accessibilityLabel(button.spec.name)
        .accessibilityValue(button.accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
