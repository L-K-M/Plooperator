import SwiftUI

/// A small ⓘ after something that isn't self-explanatory. Hovering it shows `text` as a tooltip,
/// and clicking it shows the same text in a popover, for people who don't wait for tooltips.
///
/// It is a button, so it can't go inside another button's label. Place it after the label it
/// explains, in an `HStack` aligned on the first text baseline.
struct InfoTip: View {
    let text: String
    @State private var isShowingText = false

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Button {
            isShowingText.toggle()
        } label: {
            Image(systemName: "info.circle")
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(text)
        .accessibilityLabel("More Information")
        .popover(isPresented: $isShowingText, arrowEdge: .bottom) {
            // The popover is a window of its own, so wrapping the text here doesn't affect the
            // main window's minimum size (see "Pitfalls" in AGENTS.md).
            Text(text)
                .frame(width: 280, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(12)
        }
    }
}
