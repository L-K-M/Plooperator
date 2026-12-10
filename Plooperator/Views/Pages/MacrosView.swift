import SwiftUI

/// The Macros page: the macros stored on the trackball, the buttons that play them, and an
/// editor whose changes stay a draft until they are saved to the trackball.
struct MacrosView: View {
    @Environment(AppModel.self) private var model
    let session: DeviceSession

    var body: some View {
        if session.macroCount > 0, session.macroBufferSize > 1 {
            MacroEditorPage(session: session, draft: draft)
        } else {
            ContentUnavailableView {
                Label("Macros Not Available", systemImage: "list.bullet.rectangle.portrait")
            } description: {
                Text("This trackball's firmware doesn't support VIA macros, so it can't store any.")
            }
        }
    }

    /// The trackball's draft, kept across visits to the page, reconnects and replugs.
    private var draft: MacroDraft {
        let present = Set(model.supportedDevices.map { model.deviceIdentity(of: $0) })
        return MacroDraftStore.shared.draft(for: model.deviceIdentity(of: session.info), present: present)
    }
}
