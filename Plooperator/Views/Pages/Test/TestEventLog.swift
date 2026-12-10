import Accessibility
import SwiftUI

/// The last events, newest first. Times are to the millisecond, which shows a switch that
/// bounces: two clicks only a few milliseconds apart.
struct TestEventLog: View {
    let tester: ButtonTester

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Recent events")
                        .font(.headline)
                    InfoTip("Times are to the millisecond. If one press shows up as two presses a few milliseconds apart, the button is double-clicking by itself. On the right are the trackball buttons Plooperator finds that send each click or key.")
                }
                Spacer()
                Text("Newest first")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                if tester.log.isEmpty {
                    Text("Nothing yet. Events appear here as they happen.")
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(tester.log) { entry in
                        LogRow(entry: entry)
                        if entry.id != tester.log.last?.id {
                            Divider()
                                .padding(.leading, 10)
                        }
                    }
                }
            }
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct LogRow: View {
    let entry: TestLogEntry

    private static let timeFormat = Date.FormatStyle.dateTime.hour().minute().second().secondFraction(.fractional(3))

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.time, format: Self.timeFormat)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            badge
                .frame(width: 18)
            Text(entry.title)
            Spacer(minLength: 8)
            if let detail = entry.detail {
                Text(detail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var badge: some View {
        switch entry.badge {
        case .mouseButton(let number, let isDown):
            Image(systemName: isDown ? "\(number).circle.fill" : "\(number).circle")
                .foregroundStyle(isDown ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityLabel("Mouse button \(number)")
        case .symbol(let name):
            Image(systemName: name)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// Tells VoiceOver about each new event as it is logged. Kept in a view of its own so that only
/// it, and not the whole page, updates with every event.
struct TestAnnouncer: View {
    let tester: ButtonTester

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: tester.announcedEntryID) { _, id in
                guard let text = tester.log.first(where: { $0.id == id })?.announcement else { return }
                AccessibilityNotification.Announcement(text).post()
            }
    }
}
