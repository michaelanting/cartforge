import AppKit
import InjectorCore
import SwiftUI
import UniformTypeIdentifiers

struct InjectView: View {
    @Bindable var model: InjectModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HSplitView {
            Form {
                romSection
                if let rom = model.rom {
                    titleSection
                    artSection
                    switch rom.system {
                    case .gba: gbaSection
                    case .nds: ndsSection
                    case .gb: gbSection
                    }
                    outputSection
                }
            }
            .formStyle(.grouped)
            .frame(minWidth: 460, idealWidth: 520)

            logPane
                .frame(minWidth: 280, idealWidth: 340)
        }
        .onDrop(of: [.fileURL], isTargeted: $model.dropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.load(url) } }
            }
            return true
        }
        .overlay {
            if model.dropTargeted {
                RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 3).padding(4)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.build()
                } label: {
                    Label("Bouw CIA", systemImage: "hammer.fill")
                }
                .disabled(model.blocker != nil || model.isBuilding)
                .help(model.blocker ?? "Maak de CIA")
                .keyboardShortcut("b", modifiers: .command)
            }
        }
    }

    // MARK: Sections

    private var romSection: some View {
        Section("ROM") {
            HStack(spacing: 12) {
                Image(systemName: model.rom == nil ? "square.and.arrow.down.on.square" : "gamecontroller.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    if let rom = model.rom {
                        Text(rom.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                        Text("\(rom.system.label) · \(rom.gameCode) · \(rom.internalTitle)")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Sleep een ROM hierheen").font(.headline)
                        Text(".gb, .gbc, .gba of .nds").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Kies ROM…") {
                    if let url = chooseFile(["gb", "gbc", "gba", "nds"], message: "Kies een ROM") { model.load(url) }
                }
            }
            .padding(.vertical, 4)
            if let error = model.errorMessage, model.rom == nil {
                Text(error).foregroundStyle(.red).font(.caption)
            }
        }
    }

    private var titleSection: some View {
        Section("HOME Menu") {
            TextField("Korte titel", text: $model.shortTitle)
                .onChange(of: model.shortTitle) { model.refreshPreviews() }
            TextField("Lange titel", text: $model.longTitle, prompt: Text(model.shortTitle))
            TextField("Uitgever", text: $model.publisher)
            LabeledContent("Unique ID") {
                HStack {
                    TextField("", text: $model.uniqueIdText)
                        .labelsHidden()
                        .font(.body.monospaced())
                        .frame(width: 90)
                        .foregroundStyle(model.uniqueId == nil ? .red : .primary)
                    Text(model.uniqueIdRangeText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Standaard") {
                        if let rom = model.rom {
                            model.uniqueIdText = String(format: "%05X", BuildJob.defaultUniqueId(for: rom))
                        }
                    }
                }
            }
        }
    }

    private var artSection: some View {
        Section("Icoon en banner") {
            HStack(alignment: .top, spacing: 20) {
                artWell(title: "Icoon 48×48", image: model.iconPreview, size: CGSize(width: 96, height: 96),
                        custom: model.iconImage != nil,
                        choose: { model.iconImage = $0 }, reset: { model.iconImage = nil })
                artWell(title: "Banner 256×128", image: model.bannerPreview, size: CGSize(width: 192, height: 96),
                        custom: model.bannerImage != nil,
                        choose: { model.bannerImage = $0 }, reset: { model.bannerImage = nil })
            }
            .padding(.vertical, 4)
        }
    }

    private func artWell(title: String, image: NSImage?, size: CGSize, custom: Bool,
                         choose: @escaping (URL) -> Void, reset: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor))
                if let image {
                    Image(nsImage: image).interpolation(.none).resizable().aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: size.width, height: size.height)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in choose(url) } }
                }
                return true
            }
            HStack {
                Button("Kies…") {
                    if let url = chooseFile(["png", "jpg", "jpeg", "gif", "bmp", "tiff", "heic"],
                                            message: "Kies een afbeelding") { choose(url) }
                }
                if custom { Button("Standaard", action: reset) }
            }
            .controlSize(.small)
        }
    }

    private var gbaSection: some View {
        Section("Game Boy Advance") {
            Picker("Save-type", selection: $model.gbaSave) {
                Text("Automatisch\(model.detectedSave.map { " (\($0.label))" } ?? "")").tag(GbaSaveType?.none)
                Divider()
                ForEach(GbaSaveType.allCases) { Text($0.label).tag(GbaSaveType?.some($0)) }
            }
            Picker("Scherm", selection: $model.gbaScreen) {
                ForEach(GbaScreen.allCases) { Text($0.label).tag($0) }
            }
            Picker("Ghosting", selection: $model.gbaGhosting) {
                ForEach(GbaGhosting.allCases) { Text($0.label).tag($0) }
            }
            if !GbaTemplate.isInstalled() {
                Label("De GBA-template wordt bij de eerste build gedownload. Je kunt ook een eigen donor importeren.",
                      systemImage: "arrow.down.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var gbSection: some View {
        Section("Game Boy / Color") {
            if GbVcTemplate.isInstalled() {
                Label("GBC-emulator uit je donor wordt gebruikt.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Geen GB/GBC-donor geïmporteerd.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("De Virtual Console-emulator is van Nintendo en zit daarom niet in deze app. Exporteer een GBC Virtual Console-game die je bezit met GodMode9 (Build CIA (standard)) en importeer die.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Open Instellingen") { openSettings() }
                }
            }
        }
    }

    private var ndsSection: some View {
        Section("Nintendo DS-forwarder") {
            TextField("Pad op SD-kaart", text: $model.ndsSdPath)
                .font(.body.monospaced())
            Text("De forwarder start de ROM vanaf dit pad via nds-bootstrap. Zet de ROM daar op je SD-kaart. Eenmalig nodig: de DS Game Forwarder pack en bootstrap.cia (zie Instellingen).")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var outputSection: some View {
        Section("Uitvoer") {
            LabeledContent("Map") {
                HStack {
                    Text(model.outputFolder.path).lineLimit(1).truncationMode(.head).foregroundStyle(.secondary)
                    Button("Wijzig…") { model.chooseOutputFolder() }
                }
            }
            LabeledContent("Bestand", value: model.outputURL.lastPathComponent)
            HStack {
                if let blocker = model.blocker {
                    Label(blocker, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.build()
                } label: {
                    if model.isBuilding {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Bouw CIA")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.blocker != nil || model.isBuilding)
            }
        }
    }

    private var logPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Log").font(.headline).padding([.horizontal, .top], 12).padding(.bottom, 6)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundStyle(line.hasPrefix("Fout") ? .red : .primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: model.log.count) { proxy.scrollTo(model.log.count - 1, anchor: .bottom) }
            }
            if let output = model.lastOutput {
                Divider()
                HStack {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    Text(output.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Toon in Finder") { NSWorkspace.shared.activateFileViewerSelecting([output]) }
                }
                .padding(12)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
