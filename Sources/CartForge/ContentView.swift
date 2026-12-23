import AppKit
import InjectorCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar(model: model)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            if let item = model.selected {
                GameDetailView(item: item, model: model)
                    .id(item.id)
            } else {
                EmptyQueueView(model: model)
            }
        }
        .inspector(isPresented: $model.showsLog) {
            LogInspector(item: model.selected)
                .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
        }
        .toolbar { toolbar }
        .onDrop(of: [.fileURL], isTargeted: $model.dropTargeted) { providers in
            loadURLs(providers) { model.add($0) }
            return true
        }
        .overlay {
            if model.dropTargeted { DropHighlight() }
        }
        .sheet(isPresented: Binding(get: { model.qrInstall != nil }, set: { if !$0 { model.closeQrInstall() } })) {
            if let qr = model.qrInstall {
                QrInstallSheet(state: qr.state, title: qr.title) { model.closeQrInstall() }
            }
        }
        .alert("CartForge", isPresented: Binding(
            get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.alert ?? "")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("ROM toevoegen", systemImage: "plus") { model.openRoms() }
                .help("ROMs toevoegen (⌘O)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.isBuilding {
                Button("Stop alles", systemImage: "stop.fill") { model.stopAll() }
                    .help("Stop het bouwen en versturen van alle games")
            } else if model.items.count > 1 {
                Button("Alles bouwen", systemImage: "square.stack.3d.up") { model.build(model.items) }
                    .disabled(model.buildable.isEmpty)
                    .help("Bouw alle ROMs in de lijst")
            }
            Button {
                if let item = model.selected { model.build([item]) }
            } label: {
                Label("Bouw CIA", systemImage: "hammer.fill")
            }
            .disabled(model.selected?.canBuild != true)
            .help(model.selected?.blocker ?? String(localized: "Bouw de CIA (⌘B)"))
            .keyboardShortcut("b", modifiers: .command)
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Log", systemImage: "sidebar.trailing") { model.showsLog.toggle() }
                .help("Log tonen of verbergen")
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Bindable var model: AppModel

    @ViewBuilder private func rows(_ games: [GameItem]) -> some View {
        ForEach(games) { item in
            GameRow(item: item, selected: model.selection == item.id, showsSystem: !model.groupBySystem)
                .tag(item.id)
                .contextMenu {
                    Button("Bouw CIA") { model.build([item]) }
                        .disabled(!item.canBuild)
                    if let cia = model.builtCia(item) {
                        Button("Toon CIA in Finder") { NSWorkspace.shared.activateFileViewerSelecting([cia]) }
                    }
                    Button("Toon ROM in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.rom.url])
                    }
                    Divider()
                    Button("Verwijder uit lijst", role: .destructive) { model.remove(item) }
                        .disabled(item.isTransferring)
                }
        }
        .onDelete { offsets in
            for item in offsets.map({ games[$0] }) { model.remove(item) }
        }
    }

    var body: some View {
        List(selection: $model.selection) {
            if model.groupBySystem {
                ForEach(GameSystem.allCases) { system in
                    let games = model.items.filter { $0.rom.system == system }
                    if !games.isEmpty {
                        Section(isExpanded: Binding(get: { !model.collapsedSystems.contains(system.rawValue) },
                                                    set: { open in
                                                        if open { model.collapsedSystems.remove(system.rawValue) }
                                                        else { model.collapsedSystems.insert(system.rawValue) }
                                                    })) {
                            rows(games)
                        } header: {
                            Text(system.shortLabel)
                            .contextMenu {
                                Button("Bouw alle \(games.count)") { model.build(games) }
                                    .disabled(model.isBuilding)
                            }
                        }
                    }
                }
            } else if !model.items.isEmpty {
                Section("Projecten") { rows(model.items) }
            }
        }
        .overlay {
            if model.items.isEmpty {
                ContentUnavailableView {
                    Label("Geen projecten", systemImage: "tray")
                } description: {
                    Text("Sleep ROMs hierheen")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
            // An update the user chose to install waits for building and sending to finish.
            if AppUpdater.shared.waitingToRelaunch {
                Label("De update wordt geïnstalleerd zodra CartForge klaar is met bouwen en versturen.",
                      systemImage: "arrow.down.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }
            // While ROMs are being read (a checksum of each), with a way to stop.
            if model.addingRemaining > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("ROMs toevoegen… (\(model.addingRemaining))").lineLimit(1)
                    Spacer()
                    Button("Stop") { model.stopAdding() }
                        .buttonStyle(.borderless)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }
            if model.sdAccess != nil {
                Button {
                    model.refreshInstalled()
                } label: {
                    Label(model.installedIds == nil ? "Kijk wat op je 3DS staat" : "3DS-status vernieuwen",
                          systemImage: model.checkingInstalled ? "hourglass" : "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderless)
                .disabled(model.checkingInstalled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            }
        }
        .onDeleteCommand {
            if let item = model.selected { model.remove(item) }
        }
    }
}

private struct GameRow: View {
    let item: GameItem
    let selected: Bool
    /// Under a console heading the console name would repeat, so the row leaves it out.
    let showsSystem: Bool
    /// A selected row in an active window has an accent background: colored badges turn white there.
    @Environment(\.controlActiveState) private var activeState
    private var onAccent: Bool { selected && activeState != .inactive }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = item.iconPreview {
                    Image(nsImage: icon).interpolation(.none).resizable()
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle).lineLimit(1)
                if showsSystem {
                    Text(item.rom.system.shortLabel).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if let installed = AppModel.shared.installedIds, let id = item.uniqueId, installed.contains(id) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(onAccent ? AnyShapeStyle(.white) : AnyShapeStyle(.tint))
                    .help("Staat op je 3DS")
                    .accessibilityLabel("Staat op je 3DS")
            }
            StatusBadge(status: item.status, blocker: item.blocker, onSelection: onAccent)
        }
        .padding(.vertical, 2)
    }
}

struct StatusBadge: View {
    let status: GameItem.Status
    /// Why the game cannot be built, if anything stops it.
    let blocker: String?
    var onSelection = false

    private func color(_ color: Color) -> Color { onSelection ? .white : color }

    // The reason is in the tooltip and read by VoiceOver, not only shown as a symbol.
    var body: some View {
        switch status {
        case .building:
            ProgressView().controlSize(.small).accessibilityLabel("Bezig met bouwen")
        case .uploading:
            ProgressView().controlSize(.small).accessibilityLabel("Bezig met versturen")
        case .queued:
            Image(systemName: "clock").foregroundStyle(color(.secondary))
                .help("In de wachtrij").accessibilityLabel("In de wachtrij")
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(color(.green))
                .help("CIA gebouwd").accessibilityLabel("CIA gebouwd")
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color(.orange))
                .help(message).accessibilityLabel(String(localized: "Bouwen mislukt: \(message)"))
        case .cancelled:
            Image(systemName: "stop.circle").foregroundStyle(color(.secondary))
                .help("Gestopt").accessibilityLabel("Gestopt")
        case .idle:
            if let blocker {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                    .help(blocker).accessibilityLabel(blocker)
            }
        }
    }
}

// MARK: - Empty state

private struct EmptyQueueView: View {
    let model: AppModel

    var body: some View {
        ContentUnavailableView {
            Label("Sleep een ROM hierheen", systemImage: "arrow.down.doc")
        } description: {
            Text("Game Boy, Game Boy Color, Game Boy Advance of Nintendo DS (.gb, .gbc, .gba, .nds). Ook meerdere tegelijk, of een hele map.")
        } actions: {
            VStack(spacing: 28) {
                Button("Kies ROMs…") { model.openRoms() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                SetupSummary(model: model)
            }
        }
    }
}

/// What a new user needs per system, in short, under the empty window's drop text.
private struct SetupSummary: View {
    let model: AppModel
    @Bindable private var settings = SettingsModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wat heb je nodig?").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                row(.done, "Game Boy Advance", String(localized: "niets"))
                row(settings.gbInstalled ? .done : .needed, "Game Boy (Color)",
                    settings.gbInstalled ? String(localized: "donor geïmporteerd") : String(localized: "een eigen GBC-donor"))
                row(model.dsReady ? .done : .needed, "Nintendo DS",
                    model.dsReady ? String(localized: "klaar") : String(localized: "bootstrap.cia en de Forwarder pack"))
                row(model.afterBuild == .nothing ? .needed : .done, String(localized: "Naar je 3DS"),
                    model.afterBuild == .nothing ? String(localized: "kies FBI, QR-code, ftpd of SD-kaart") : model.afterBuild.label)
            }
            .font(.callout)
            OpenSetupButton(title: String(localized: "Alles bekijken…"))
                .buttonStyle(.link)
        }
        .frame(maxWidth: 420, alignment: .leading)
        .onAppear { settings.refresh() }
    }

    private func row(_ state: SetupState, _ title: String, _ detail: String) -> some View {
        GridRow {
            SetupStateIcon(state: state)
            Text(title)
            Text(detail).foregroundStyle(.secondary)
        }
    }
}

private struct DropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
            .padding(6)
            .allowsHitTesting(false)
    }
}

// MARK: - Log

private struct LogInspector: View {
    let item: GameItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let item, !item.log.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(item.log.enumerated()), id: \.offset) { index, line in
                                LogLineView(line: line).id(index)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: item.log.count) { proxy.scrollTo(item.log.count - 1, anchor: .bottom) }
                }
            } else {
                ContentUnavailableView("Nog geen log", systemImage: "text.alignleft",
                                       description: Text("Bouw een CIA om de stappen hier te zien."))
            }
        }
    }
}

extension GameSystem {
    var shortLabel: String {
        switch self {
        case .gb: "Game Boy (Color)"
        case .gba: "Game Boy Advance"
        case .nds: "Nintendo DS"
        }
    }

    var tint: Color {
        switch self {
        case .gb: Color(red: 0.42, green: 0.36, blue: 0.75)
        case .gba: Color(red: 0.33, green: 0.27, blue: 0.68)
        case .nds: Color(red: 0.40, green: 0.45, blue: 0.52)
        }
    }

    var symbol: String {
        switch self {
        case .gb: "gamecontroller"
        case .gba: "gamecontroller.fill"
        case .nds: "rectangle.split.1x2"
        }
    }
}
