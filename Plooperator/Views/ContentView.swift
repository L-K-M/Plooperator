import SwiftUI
import UniformTypeIdentifiers

/// What the sidebar can show.
enum SidebarItem: Hashable {
    case layer(Int)
    case macros
    case test
    case device
}

/// The main window: a sidebar with the device's layers and pages, and the selected page.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem? = .layer(0)
    @State private var buttonSelection: MatrixPosition?
    @State private var showsInspector = true
    @State private var mirrorQuestion: MirrorQuestion?
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView(selection: $sidebarSelection)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            detail
                .frame(minWidth: 560, minHeight: 480)
                // Not on the same view as the alert below: SwiftUI can drop one of two dialogs.
                .confirmationDialog(mirrorQuestion?.title ?? "", isPresented: isAskingToMirror,
                                    titleVisibility: .visible, presenting: mirrorQuestion) { question in
                    Button("Mirror Base Layer", role: .destructive) { mirror(question) }
                    Button("Cancel", role: .cancel) {}
                        .keyboardShortcut(.defaultAction)
                } message: { question in
                    Text(question.message)
                }
        }
        .toolbar { toolbar }
        .fileImporter(isPresented: $model.isImportingDefinition, allowedContentTypes: [.json]) { result in
            model.finishImportingDefinition(result)
        }
        .alert(model.alert?.title ?? "", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
               presenting: model.alert) { _ in
            Button("OK") { model.alert = nil }
        } message: { alert in
            Text(alert.message)
        }
        .onChange(of: model.session?.id) {
            buttonSelection = nil
            mirrorQuestion = nil
            #if DEBUG
            if let button = DebugSnapshot.button { buttonSelection = button }
            #endif
            if case .layer(let layer) = sidebarSelection, layer >= (model.session?.layerCount ?? 1) {
                sidebarSelection = .layer(0)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .plooperatorShowMacros)) { _ in
            sidebarSelection = .macros
        }
        .onReceive(NotificationCenter.default.publisher(for: .plooperatorBackupRequest)) { _ in
            // The Settings & Info page takes the pending request when it appears.
            sidebarSelection = .device
        }
        .onReceive(NotificationCenter.default.publisher(for: .plooperatorMirrorBaseLayer)) { _ in
            askToMirror()
        }
        #if DEBUG
        .onChange(of: model.session?.phase == .ready) {
            guard model.session?.phase == .ready else { return }
            // Applied a moment later, as a click would be, once the window has settled.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                if let page = DebugSnapshot.page { sidebarSelection = page }
                if let button = DebugSnapshot.button { buttonSelection = button }
                if DebugSnapshot.asksToMirror { askToMirror() }
                if DebugSelfTest.isRequested, let session = model.session {
                    await DebugSelfTest.run(session: session)
                }
            }
        }
        #endif
    }

    @ViewBuilder
    private var detail: some View {
        if let session = model.session {
            switch session.phase {
            case .connecting:
                ProgressView("Reading your \(session.profile.name)…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Read the Trackball", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { model.reconnect() }
                }
            case .ready, .disconnected:
                page(for: session)
                    .overlay(alignment: .top) { ErrorBanner(session: session) }
                    .overlay(alignment: .bottom) { SavedToast(counter: session.saveCounter) }
                    .overlay {
                        if session.phase == .disconnected {
                            // The store's own drafts: `draft(for:present:)` would make one, and
                            // let go of other trackballs' unedited drafts.
                            DisconnectedOverlay(session: session,
                                                draft: MacroDraftStore.shared.drafts[model.deviceIdentity(of: session.info)])
                        }
                    }
            }
        } else {
            NoDeviceView()
        }
    }

    /// The page for the sidebar selection. Each new session (a reconnect, another device) gets
    /// fresh views, so no page keeps a draft or selection made against the old device state.
    private func page(for session: DeviceSession) -> some View {
        Group {
            switch sidebarSelection ?? .layer(0) {
            case .layer(let layer):
                LayerEditorView(session: session, layer: min(layer, max(0, session.layerCount - 1)),
                                selection: $buttonSelection, showsInspector: $showsInspector,
                                onEditMacros: { sidebarSelection = .macros },
                                onMirrorBaseLayer: askToMirror)
            case .macros:
                MacrosView(session: session)
            case .test:
                TestView(session: session)
            case .device:
                DeviceInfoView(session: session)
            }
        }
        .id(session.id)
    }

    // MARK: Mirroring the base layer

    private var isAskingToMirror: Binding<Bool> {
        Binding(get: { mirrorQuestion != nil }, set: { if !$0 { mirrorQuestion = nil } })
    }

    /// Shows the layer that changes and asks before mirroring the base layer onto it, or says why
    /// there is nothing to do.
    private func askToMirror() {
        guard let session = model.session, session.phase == .ready, !session.isBusy else { return }
        do {
            let change = try session.mirroringBaseLayer()
            guard !change.isEmpty else {
                let describer = session.describer
                let source = session.profile.layerMirror?.source ?? 0
                model.alert = AppAlert(title: "Nothing to Change",
                                       message: "\(describer.layerReference(change.layer).capitalizedFirst) already mirrors \(describer.layerReference(source)).")
                return
            }
            sidebarSelection = .layer(change.layer)
            mirrorQuestion = MirrorQuestion(change: change, session: session)
        } catch {
            model.alert = AppAlert(title: "Couldn't Mirror the Base Layer", message: error.localizedDescription)
        }
    }

    /// Mirrors the base layer as asked. The question can stay open while something else, such as
    /// Undo in the Edit menu, writes to the trackball, so the session writes only the change the
    /// question listed, and reports it if the buttons changed in the meantime.
    private func mirror(_ question: MirrorQuestion) {
        guard let session = model.session, session.id == question.sessionID else { return }
        Task { await session.mirrorBaseLayer(question.change, undoManager: undoManager) }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                Task { await model.session?.reload() }
            } label: {
                Label("Reload from Trackball", systemImage: "arrow.clockwise")
            }
            .help("Read the buttons and macros from the trackball again, in case what Plooperator shows is out of date. Unsaved macro edits are kept.")
            .disabled(model.session?.phase != .ready)
        }
        if case .layer = sidebarSelection ?? .layer(0), model.session?.phase == .ready {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help(showsInspector ? "Hide the button inspector" : "Show the button inspector")
            }
        }
    }
}

extension Notification.Name {
    /// Posted to bring the macro editor to the front.
    static let plooperatorShowMacros = Notification.Name("ch.lkmc.Plooperator.showMacros")
}

// MARK: - Sidebar

private struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            if let session = model.session {
                Section {
                    DeviceHeader(session: session)
                }
                if session.phase == .ready || session.phase == .disconnected {
                    Section("Layers") {
                        ForEach(0..<session.layerCount, id: \.self) { layer in
                            LayerRow(session: session, layer: layer)
                                .tag(SidebarItem.layer(layer))
                        }
                    }
                    Section("Trackball") {
                        MacrosRow(session: session)
                            .tag(SidebarItem.macros)
                        Label("Test Buttons", systemImage: "cursorarrow.click.2")
                            .tag(SidebarItem.test)
                        Label("Settings & Info", systemImage: "info.circle")
                            .tag(SidebarItem.device)
                    }
                }
            }
            // Shown whenever there is a device to switch to, including one with an imported
            // definition that Plooperator doesn't connect to on its own.
            if model.supportedDevices.contains(where: { $0.id != model.session?.id }) {
                Section("Connected Devices") {
                    ForEach(model.supportedDevices) { device in
                        Button {
                            model.connect(to: device.id)
                        } label: {
                            Label(model.profile(for: device)?.name ?? device.product,
                                  systemImage: device.id == model.session?.id ? "checkmark.circle.fill" : "circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

private struct DeviceHeader: View {
    let session: DeviceSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "smallcircle.filled.circle")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.profile.name)
                    .font(.headline)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(session.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
        .selectionDisabled()
    }

    private var statusColor: Color {
        switch session.phase {
        case .ready: .green
        case .connecting: .yellow
        case .failed: .red
        case .disconnected: .gray
        }
    }
}

private struct LayerRow: View {
    let session: DeviceSession
    let layer: Int

    var body: some View {
        let info = session.profile.layers[layer]
        HStack(spacing: 8) {
            if session.profile.illustration == .aplus {
                Circle()
                    .fill(APlusIllustration.color(forLayer: layer).gradient)
                    .frame(width: 9, height: 9)
            } else {
                Image(systemName: "square.3.layers.3d")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(info?.name ?? "Layer \(layer)")
                if isEmpty {
                    Text("Empty")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .help("Every button on this layer is set to “Same as layer below”, so turning the layer on doesn't change what the buttons do.")
                }
            }
            Spacer()
            Text("\(layer)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private var isEmpty: Bool {
        let count = session.profile.keyCount
        let start = layer * count
        guard session.keymap.count >= start + count else { return false }
        return session.keymap[start..<(start + count)].allSatisfy { $0 == 0x0001 }
    }
}

/// The Macros row, which says so when the trackball plays no macros because a save didn't finish.
private struct MacrosRow: View {
    let session: DeviceSession

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text("Macros")
                if session.macroWriteWasInterrupted {
                    Text("Not playing; save again")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("Saving the macros to the trackball didn't finish, so it plays none of them until they're saved again. Check them on the Macros page, then choose Save to Trackball.")
                }
            }
        } icon: {
            Image(systemName: "list.bullet.rectangle.portrait")
        }
    }
}

// MARK: - Status overlays

private struct ErrorBanner: View {
    let session: DeviceSession

    var body: some View {
        if let error = session.lastError {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(error)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Dismiss") { session.clearError() }
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(radius: 4, y: 2)
            .padding(12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Briefly confirms that a change reached the trackball.
private struct SavedToast: View {
    let counter: Int
    @State private var visible = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        Group {
            if visible {
                Label("Saved on the trackball", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 3, y: 1)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: visible)
        .onChange(of: counter) {
            visible = true
            hideTask?.cancel()
            hideTask = Task {
                try? await Task.sleep(for: .seconds(1.6))
                if !Task.isCancelled { visible = false }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(!visible)
    }
}

/// Shown while the trackball is disconnected: what of your changes is saved on it, as far as
/// Plooperator knows (`DisconnectNotice`).
private struct DisconnectedOverlay: View {
    let session: DeviceSession
    /// The trackball's macro draft, if the Macros page made one.
    let draft: MacroDraft?

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            ContentUnavailableView("\(session.profile.name) Disconnected", systemImage: "cable.connector.slash",
                                   description: Text(DisconnectNotice(session: session, draft: draft).message))
        }
    }
}
