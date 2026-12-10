import SwiftUI

/// The eight mouse-button indicators. Each lights up while its button is held and names the
/// trackball buttons that send it.
struct TestMouseButtons: View {
    let tester: ButtonTester
    let sources: TestPadSources
    /// 8 in one row, or 4 in two rows where space is tight.
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TestPanelTitle("Mouse buttons", symbol: "computermouse")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(1...ButtonTester.mouseButtonCount, id: \.self) { number in
                    MouseButtonTile(number: number, isHeld: tester.heldButtons.contains(number),
                                    presses: tester.pressCounts[number, default: 0],
                                    assigned: sources.buttons(forMouseButton: number))
                }
            }
        }
    }
}

private struct MouseButtonTile: View {
    let number: Int
    let isHeld: Bool
    let presses: Int
    let assigned: [String]

    var body: some View {
        let name = ButtonTester.mouseButtonName(number)
        VStack(spacing: 3) {
            HStack {
                Text(verbatim: "\(number)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Circle().fill(Color.primary.opacity(0.1)))
                Spacer(minLength: 0)
                if presses > 0 {
                    Text(verbatim: "×\(presses)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Text(name)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(assigned.isEmpty ? "No button found" : ButtonTester.list(assigned))
                .font(.caption)
                .foregroundStyle(assigned.isEmpty ? .tertiary : .secondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 88)
        .foregroundStyle(isHeld ? Color.white : Color.primary)
        .background(isHeld ? Color.accentColor : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(isHeld ? 0 : 0.12))
        }
        // On at once; off with a short fade, so quick clicks still show.
        .animation(isHeld ? nil : .easeOut(duration: 0.4), value: isHeld)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(number <= 5 ? "Mouse button \(number), \(name)" : name)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        var parts = [isHeld ? "Held" : "Not held"]
        parts.append(assigned.isEmpty ? "No trackball button found that sends it"
                                      : "Sent by \(ButtonTester.list(assigned, conjunction: "or"))")
        parts.append(presses == 1 ? "Pressed once" : presses > 1 ? "Pressed \(presses) times" : "Not pressed yet")
        return parts.joined(separator: ", ")
    }
}

/// Scroll steps per direction, as the device sent them.
struct TestScrollPanel: View {
    let tester: ButtonTester
    /// Whether the trackball is an A+, whose wheels can send arrow keys instead of scrolling.
    let isAPlus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TestPanel("Scrolling", symbol: "arrow.up.and.down", info: info) {
            Grid(horizontalSpacing: 6, verticalSpacing: 2) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    cell(.up)
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                }
                GridRow {
                    cell(.left)
                    Image(systemName: "dial.low")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    cell(.right)
                }
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    cell(.down)
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scroll steps")
        .accessibilityValue(TestScrollDirection.allCases.map { direction in
            "\(direction.name) \(tester.scrollCounts[direction, default: 0])"
        }.joined(separator: ", "))
        .accessibilityHint(info)
    }

    private var info: String {
        let text = "Scroll steps in each direction, as the trackball sent them, so natural scrolling doesn't reverse them."
        guard isAPlus else { return text }
        return text + " A wheel switched to arrow keys sends keys instead, shown under Keys once you click the pad."
    }

    private func cell(_ direction: TestScrollDirection) -> some View {
        let count = tester.scrollCounts[direction, default: 0]
        let style: AnyShapeStyle = tester.lastScrollDirection == direction ? AnyShapeStyle(.tint)
            : count > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary)
        return VStack(spacing: 0) {
            Image(systemName: direction.symbol)
                .font(.title3.weight(.semibold))
                .symbolEffect(.bounce, value: reduceMotion ? 0 : count)
            Text(count, format: .number)
                .font(.callout.monospacedDigit())
        }
        .frame(minWidth: 48)
        .foregroundStyle(style)
    }
}

/// The last key or shortcut, where it can come from, and the modifier keys held right now.
struct TestKeyPanel: View {
    let tester: ButtonTester
    let sources: TestPadSources

    /// The panel's ⓘ text and accessibility hint. Not private, so tests can check what it claims.
    static let info = "The last key or shortcut the pad received, and the trackball buttons Plooperator finds that send it, including through a macro or on a layer you switch to. A modifier on one button and a key on another, such as Command and C, aren't listed for the shortcut they make together. While the pad shows keys, ⌃ ⌥ ⇧ ⌘ light up as you hold them."

    var body: some View {
        let key = tester.lastKey
        let found = key.map { sources.sources(for: $0) } ?? []
        TestPanel("Keys", symbol: "keyboard", info: Self.info) {
            VStack(alignment: .leading, spacing: 4) {
                if let key {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(key.combination)
                            .font(.system(.title, design: .rounded, weight: .semibold))
                        if let name = key.name {
                            Text(name)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if found.isEmpty {
                        Text("No trackball button found")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        ForEach(found, id: \.self) { source in
                            Text(source)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No keys yet")
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 6)
                ModifierIndicators(held: tester.heldModifiers)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last key")
        .accessibilityValue(accessibilityValue(key: key, found: found))
        .accessibilityHint(Self.info)
    }

    private func accessibilityValue(key: TestPadEvent.Key?, found: [String]) -> String {
        var parts: [String] = []
        if let key {
            parts.append(key.spoken)
            if let name = key.name { parts.append(name) }
            parts.append(found.isEmpty ? "No trackball button found that sends it" : found.joined(separator: ", "))
        } else {
            parts.append("None yet")
        }
        let held = tester.heldModifiers.names
        parts.append(held.isEmpty ? "No modifier keys held" : "Held: \(ButtonTester.list(held))")
        return parts.joined(separator: ". ")
    }
}

/// ⌃ ⌥ ⇧ ⌘, lit while held.
private struct ModifierIndicators: View {
    let held: ModifierMask

    private struct Key {
        let symbol: String
        let modifier: ModifierMask
    }

    private static let keys = [
        Key(symbol: "⌃", modifier: .control), Key(symbol: "⌥", modifier: .option),
        Key(symbol: "⇧", modifier: .shift), Key(symbol: "⌘", modifier: .command),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.keys, id: \.symbol) { key in
                let isHeld = held.contains(key.modifier)
                Text(verbatim: key.symbol)
                    .font(.callout.weight(.medium))
                    .frame(width: 26, height: 22)
                    .foregroundStyle(isHeld ? Color.white : Color.secondary)
                    .background(isHeld ? Color.accentColor : Color.primary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
        }
    }
}

/// Whether the pointer moves, and how fast.
struct TestPointerPanel: View {
    let tester: ButtonTester

    /// Speed that fills the bar, in points per second.
    private static let fullSpeed = 3000.0

    private static let info = "How fast the pointer moves, in screen points per second. DPI, acceleration and how fast you move the ball all play a part, so it doesn't tell you the trackball's DPI."

    var body: some View {
        let speed = tester.pointerSpeed
        let isMoving = tester.isPointerMoving
        TestPanel("Pointer", symbol: "cursorarrow", info: Self.info) {
            VStack(alignment: .leading, spacing: 8) {
                Label(status, systemImage: isMoving ? "cursorarrow.motionlines" : "cursorarrow")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isMoving ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.accentColor)
                            .scaleEffect(x: min(speed / Self.fullSpeed, 1), anchor: .leading)
                    }
                    .frame(height: 6)
                    .animation(.easeOut(duration: 0.15), value: speed)
                Text(speed > 0 ? "\(speed.formatted(.number.precision(.fractionLength(0)))) points per second" : " ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pointer")
        .accessibilityValue(speed > 0 ? "\(status), \(Int(speed.rounded())) points per second" : status)
        .accessibilityHint(Self.info)
    }

    private var status: String {
        if tester.isPointerMoving { return "Moving" }
        return tester.isPointerInside ? "Still" : "Not on the pad"
    }
}

/// Whether the pad takes keys, shown at the bottom of the pad.
struct TestPadStatus: View {
    let tester: ButtonTester
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let isCapturing = tester.hasFocus && appearsActive
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: isCapturing ? "keyboard.fill" : "cursorarrow.click")
                .foregroundStyle(isCapturing ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(isCapturing ? "Showing keys and shortcuts instead of running them, except ⌘Q and ⌘W. Press Esc to stop."
                             : "Click the test pad to see keys and shortcuts as well.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

/// The pad's outline: dashed, or a solid focus ring while it takes keys.
struct TestPadBorder: View {
    let tester: ButtonTester
    let cornerRadius: CGFloat
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if tester.hasFocus && appearsActive {
            shape.strokeBorder(Color.accentColor, lineWidth: 2.5)
        } else {
            shape.strokeBorder(Color.primary.opacity(tester.isPointerInside ? 0.4 : 0.22),
                               style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
    }
}

/// A titled box on the pad. Only the ⓘ after its title takes the pointer: everything else lets
/// clicks, scrolling and movement through to the pad behind it.
struct TestPanel<Content: View>: View {
    let title: String
    let symbol: String
    /// What the panel shows, for an ⓘ after its title.
    let info: String?
    let content: Content

    init(_ title: String, symbol: String, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.info = info
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TestPanelTitle(title, symbol: symbol)
                    .allowsHitTesting(false)
                if let info {
                    InfoTip(info)
                }
            }
            content
                .allowsHitTesting(false)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
                .allowsHitTesting(false)
        }
    }
}

struct TestPanelTitle: View {
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}
