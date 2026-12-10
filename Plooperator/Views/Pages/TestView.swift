import AppKit
import SwiftUI

/// Shows what the Mac receives from the trackball (mouse buttons, scrolling, pointer movement
/// and keys) and which trackball buttons send each of them.
struct TestView: View {
    let session: DeviceSession

    @State private var tester = ButtonTester()
    /// Which of the profile's start states to name buttons for (right- or left-handed mode on the
    /// A+): Plooperator can't read it from the trackball.
    @AppStorage("TestButtonsMode") private var modeIndex = 0
    /// Width of the page's content, which decides between one and two columns.
    @State private var contentWidth: CGFloat = 900
    @Environment(\.appearsActive) private var appearsActive

    init(session: DeviceSession) {
        self.session = session
    }

    private static let padCornerRadius: CGFloat = 14

    var body: some View {
        let modes = session.profile.startStates
        let mode = modes.indices.contains(modeIndex) ? modes[modeIndex] : modes.first ?? StartState(layers: [0], name: nil)
        let sources = TestPadSources(session: session, mode: mode)
        let isWide = contentWidth >= 760
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(modes: modes)
                pad(sources: sources)
                let columns = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 28))
                                     : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                columns {
                    TestEventLog(tester: tester)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    TestNotes(isAPlus: sources.isAPlus)
                        .frame(maxWidth: isWide ? 330 : .infinity, alignment: .topLeading)
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                contentWidth = width
            }
            .padding(24)
            .background { TestAnnouncer(tester: tester) }
        }
        .onChange(of: appearsActive) { _, isActive in
            // Releases that happened while the window was in the background never arrived, and
            // while it is there, modifier keys don't reach the pad.
            tester.resync(pressedButtons: NSEvent.pressedMouseButtons,
                          modifiers: isActive ? MacKeyMapping.modifiers(from: NSEvent.modifierFlags) : [])
        }
    }

    private func header(modes: [StartState]) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Test Buttons")
                    .font(.title2.weight(.semibold))
                Text("Point at the test pad, then press buttons, turn the wheels or move the ball to see what your Mac receives. Under each mouse button are the trackball buttons Plooperator finds that send it.")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if modes.count > 1 {
                Picker("Mode", selection: $modeIndex) {
                    ForEach(modes.indices, id: \.self) { index in
                        Text(modes[index].name?.capitalized ?? "Mode \(index + 1)")
                            .tag(index)
                    }
                }
                .labelsHidden()
                .fixedSize()
                // Names the A+'s colours: only the A+ has more than one start state.
                .help(APlusLights.modeHelp + " Your choice only changes the button names on this page.")
            }
            Button("Clear") {
                tester.clear(pressedButtons: NSEvent.pressedMouseButtons,
                             modifiers: MacKeyMapping.modifiers(from: NSEvent.modifierFlags))
            }
            .help("Reset the counts, the last key and the list of recent events. Nothing on the trackball changes.")
        }
    }

    /// The indicators, drawn over the view that catches the events. They let clicks through,
    /// except for the ⓘ on each panel, which `TestPanel` keeps clickable.
    private func pad(sources: TestPadSources) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // 8 tiles of at least 72 points fit in one row from about 670 points.
            TestMouseButtons(tester: tester, sources: sources, columns: contentWidth >= 670 ? 8 : 4)
                .allowsHitTesting(false)
            HStack(alignment: .top, spacing: 12) {
                TestScrollPanel(tester: tester, isAPlus: sources.isAPlus)
                TestKeyPanel(tester: tester, sources: sources)
                TestPointerPanel(tester: tester)
            }
            TestPadStatus(tester: tester)
                .allowsHitTesting(false)
        }
        .padding(16)
        .background {
            TestPad { event in
                tester.handle(event, sources: sources)
            }
        }
        .background(Color.primary.opacity(0.025),
                    in: RoundedRectangle(cornerRadius: Self.padCornerRadius, style: .continuous))
        .overlay {
            TestPadBorder(tester: tester, cornerRadius: Self.padCornerRadius)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Mac quirks that explain what the page shows, and what it can't.
private struct TestNotes: View {
    let isAPlus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Good to know")
                .font(.headline)
            note("safari", "Safari and Finder ignore mouse buttons 4 and 5 (Back and Forward), even though they show up here. The shortcuts ⌘[ and ⌘] go back and forward in those apps and most others, so assign them instead if you use Safari or Finder.")
            if isAPlus {
                note("slider.horizontal.3", "Buttons that change the trackball's own settings, such as DPI, send nothing to the Mac, so they don't show up here. While the Control layer is turned on, both wheels change the volume instead of scrolling.")
                note("arrow.up.and.down.and.arrow.left.and.right", "While drag scroll is on, moving the ball scrolls instead of moving the pointer, so the pad shows scroll steps.")
                note("dial.low", "On a Mac, each wheel scrolls in coarse steps, 12 per full turn.")
                note("hand.draw", "Mouse gestures send ⌃C, ⌃V, ⌃X and ⌃Z instead of ⌘C, ⌘V, ⌘X and ⌘Z, so most Mac apps ignore them.")
            }
            note("keyboard", "Some keys never reach the pad: shortcuts that macOS handles itself, such as ⌃← and ⌃→ for switching desktops, and media keys such as Play/Pause and the volume keys.")
        }
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
        }
        .font(.callout)
    }
}
