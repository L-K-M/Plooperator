import SwiftUI

/// What a device drawing needs to know about one button on the layer being shown.
struct ButtonPresentation: Identifiable {
    let spec: ButtonSpec
    /// What the button does on this layer, after following transparent keys downwards.
    let effective: KeyDescription
    /// The layer the effective action comes from, if it is not this one.
    let inheritedFrom: Int?
    /// Whether this layer's keycode differs from the firmware's default.
    let isModified: Bool

    var id: MatrixPosition { spec.position }
    var isInherited: Bool { inheritedFrom != nil }
}

/// Shared look of the labels around (or on) a device drawing.
struct ButtonLabel: View {
    let button: ButtonPresentation
    let inheritedLayerName: String?
    /// Small line above the title, e.g. "Press" for a wheel.
    var header: String? = nil
    var alignment: HorizontalAlignment = .center
    var fontSize: CGFloat = 13
    var isSelected = false

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            if let header {
                Text(header)
                    .font(.system(size: fontSize * 0.78))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                if button.isModified && alignment != .trailing { modifiedDot }
                Text(button.effective.title)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(button.isInherited ? .secondary : .primary)
                if button.isModified && alignment == .trailing { modifiedDot }
            }
            if let caption = subtitle {
                Text(caption)
                    .font(.system(size: fontSize * 0.82))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(alignment.textAlignment)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : .clear)
        }
    }

    private var subtitle: String? {
        if button.isInherited, let inheritedLayerName {
            return "↓ same as \(inheritedLayerName)"
        }
        return button.effective.caption
    }

    private var modifiedDot: some View {
        Circle()
            .fill(Color.accentColor)
            .frame(width: fontSize * 0.42, height: fontSize * 0.42)
            .help("Changed from the factory setting")
    }
}

extension HorizontalAlignment {
    /// How the lines of a label's text line up when the label is aligned this way.
    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .trailing: .trailing
        default: .center
        }
    }
}

extension ButtonPresentation {
    /// Spoken description for VoiceOver.
    var accessibilityValue: String {
        var text = effective.title
        if let caption = effective.caption { text += ", \(caption)" }
        if isInherited { text += ", inherited from a lower layer" }
        return text
    }
}
