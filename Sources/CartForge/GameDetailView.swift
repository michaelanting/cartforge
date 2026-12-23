import AppKit
import InjectorCore
import SwiftUI

struct GameDetailView: View {
    @Bindable var item: GameItem
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

    /// Opens Settings at a given tab (the tab is remembered, also when Settings is already open).
    private func open(_ tab: SettingsTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: SettingsTab.storageKey)
        openSettings()
    }

    var body: some View {
        GeometryReader { pane in
        ScrollViewReader { proxy in
        Form {
            Section {
            } header: {
                // In the header, so it sits on the backdrop without a form card behind it.
                ProjectHero(item: item, installed: model.installedIds, built: model.builtCia(item) != nil)
                    .padding(.bottom, 8)
                    // Part of the scrolling content, so it moves in the same frame as the form. It spans
                    // the whole pane (the header itself is inset) and reaches up under the toolbar.
                    .background(alignment: .top) {
                        HeroBackdrop(item: item)
                            .frame(width: pane.size.width)
                            .offset(y: -(pane.safeAreaInsets.top + 24))
                    }
                    .id("header")
            } footer: {
                // Free on the backdrop, not in a form card: the page is long, so one part at a time.
                Picker("Onderdeel", selection: $model.detailTab) {
                    ForEach(DetailTab.allCases) { Text($0.label(for: item.rom.system)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .fixedSize()
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
            }

            switch model.detailTab {
            case .general:
                Section("HOME Menu") {
                    TextField("Titel", text: $item.shortTitle)
                    TextField("Lange titel", text: $item.longTitle, prompt: Text(item.shortTitle))
                    TextField("Uitgever", text: $item.publisher)
                }
                outputSection
            case .look:
                LookSection(item: item)
            case .options:
                switch item.rom.system {
                case .gba: GbaOptionsSection(item: item)
                case .gb: GbOptionsSection(item: item, openSettings: { open(.templates) })
                case .nds: NdsOptionsSection(item: item, model: model, openSettings: { open(.ds) })
                }
                Section {
                    LabeledContent {
                        Button("Bewaar als standaard") {
                            model.systemDefaults[item.rom.system.rawValue] = item.settingsAsDefaults
                        }
                    } label: {
                        Text("Standaard voor \(item.rom.system.shortLabel)")
                        Text("Nieuwe games van dit systeem beginnen met deze banner- en beeldinstellingen")
                    }
                }
            case .saves:
                SaveSection(item: item, model: model)
            case .advanced:
                advancedSection
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)

        .task(id: item.id) {
            // For checking the header while scrolling (CARTFORGE_SCROLL_TEST=1).
            if let tab = ProcessInfo.processInfo.environment["CARTFORGE_TAB"].flatMap(DetailTab.init(rawValue:)) {
                model.detailTab = tab
            }
            guard let target = ProcessInfo.processInfo.environment["CARTFORGE_SCROLL_TEST"] else { return }
            try? await Task.sleep(for: .seconds(2))
            withAnimation { proxy.scrollTo(["top": "header", "look": "look", "saves": "saves", "nds": "nds"][target] ?? "output", anchor: .top) }
        }
        }
        }
        // No band behind the toolbar: the header runs up to the window edge, and the title sits in
        // its own glass bubble instead of on the band.
        .scrollEdgeEffectHidden(true, for: .top)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        // The system title stays (it keeps the actions at the trailing edge) but empty: the bubble shows it.
        .navigationTitle("")
        .navigationSubtitle("")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.displayTitle)
                        .font(.headline)
                    Text(item.rom.url.lastPathComponent)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .glassEffect(.regular, in: .capsule)
                .padding(.leading, 8)
            }
            // Its own bubble, not part of the add button's.
            .sharedBackgroundVisibility(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ActionBar(item: item, model: model)
        }
    }

    private var imageTypes: [String] { ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "heic", "webp"] }

    private var advancedSection: some View {
        Section("Geavanceerd") {
            if item.rom.system != .nds {
                ArtRow(title: String(localized: "Patch"), detail: String(localized: "IPS, BPS of UPS, op de ROM vóór het injecteren"), url: $item.ipsPatch,
                       kinds: RomPatch.fileExtensions)
            }
            LabeledContent("Unique ID") {
                HStack(spacing: 8) {
                    TextField("Unique ID", text: $item.uniqueIdText)
                        .labelsHidden()
                        .font(.body.monospaced())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .foregroundStyle(item.uniqueId == nil ? .red : .primary)
                    Button("Standaard") {
                        let others = Set(model.items.filter { $0 !== item }.compactMap(\.uniqueId))
                        item.uniqueIdText = String(format: "%05X", IdRegistry.suggestedId(for: item.rom, avoiding: others))
                    }
                    .controlSize(.small)
                }
            }
            if let installed = model.installedIds, let id = item.uniqueId, installed.contains(id),
               item.idClash == nil, !model.knownBuilt(item) {
                Label("Er staat al een titel met dit ID op je 3DS. Installeren vervangt die.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            if let other = item.idClash {
                Label("Dit ID is al gebruikt door \(other). Installeren vervangt die titel.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            // The code the build really uses (homebrew codes such as #### become HBRW).
            LabeledContent("Productcode", value: "CTR-H-\(Builder.sanitizedCode(item.rom.gameCode))")
        }
    }

    private var outputSection: some View {
        Section("Uitvoer") {
            LabeledContent("Bestand") {
                Text(model.outputURL(for: item).lastPathComponent).foregroundStyle(.secondary)
            }
            LabeledContent("Map") {
                Button(model.outputFolder.lastPathComponent) { model.chooseOutputFolder() }
                    .buttonStyle(.link)
            }
            if let summary = model.afterBuildSummary {
                Label(summary, systemImage: model.afterBuild == .sdCard ? "sdcard" : model.afterBuild == .qr ? "qrcode" : "wifi")
                    .foregroundStyle(.secondary)
            }
        }
        .id("output")
    }
}

// MARK: - HOME Menu preview

/// The project's header: the cover and what matters about the game at a glance.
private struct ProjectHero: View {
    let item: GameItem
    let installed: Set<UInt32>?
    /// A CIA of this game is in the output folder.
    let built: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 32) {
            cover
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.rom.system.shortLabel, systemImage: item.rom.system.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.displayTitle)
                        .font(.largeTitle.bold())
                        .lineLimit(2)
                    // Virtual Console titles often carry the console as publisher; that is already above.
                    if !item.publisher.isEmpty, item.publisher != item.rom.system.shortLabel {
                        Text(item.publisher)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                facts
                statusLine
            }
            Spacer(minLength: 0)
        }
        // Always the same height, whatever the cover, so the page does not jump between games.
        .frame(maxWidth: .infinity)
        .frame(height: 300)
    }

    @ViewBuilder private var cover: some View {
        if let cover = item.heroCover {
            Image(nsImage: cover)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 220, height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
        } else {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(item.rom.system.tint.opacity(0.35))
                .frame(width: 180, height: 200)
                .overlay {
                    Image(systemName: item.rom.system.symbol)
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(.secondary)
                }
        }
    }

    private var facts: some View {
        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 8) {
            GridRow {
                fact("Gamecode", item.rom.gameCode.isEmpty ? "–" : item.rom.gameCode, mono: true)
                fact("Regio", region ?? "–")
            }
            GridRow {
                fact("Unique ID", item.uniqueId.map { String(format: "%05X", $0) } ?? "–", mono: true)
                fact("Grootte", size ?? "–")
            }
            if item.rom.system == .gba, let save = item.gbaSave ?? item.detectedSave {
                GridRow {
                    fact("Save", save.label)
                        .gridCellColumns(2)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func fact(_ title: LocalizedStringKey, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(mono ? .body.monospaced() : .body)
                .lineLimit(1)
        }
    }

    @ViewBuilder private var statusLine: some View {
        HStack(spacing: 16) {
            switch item.status {
            case .failed: Label("Bouwen mislukt", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .building, .uploading: Label("Bezig…", systemImage: "hammer.fill").foregroundStyle(.secondary)
            case .queued: Label("In de wachtrij", systemImage: "clock").foregroundStyle(.secondary)
            case .cancelled, .done, .idle:
                if built {
                    Label("CIA gebouwd", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Nog niet gebouwd", systemImage: "circle.dashed").foregroundStyle(.secondary)
                }
            }
            if let installed, let id = item.uniqueId {
                if installed.contains(id) {
                    Label("Op je 3DS", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Label("Niet op je 3DS", systemImage: "circle.dashed").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline.weight(.medium))
    }

    /// The region from the No-Intro name, e.g. "USA, Europe".
    private var region: String? {
        guard let name = item.match?.name, let open = name.firstIndex(of: "("),
              let close = name[open...].firstIndex(of: ")") else { return nil }
        return String(name[name.index(after: open)..<close])
    }

    private var size: String? {
        guard let bytes = try? item.rom.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// The top screen as the HOME Menu shows the title: banner above, icon tile below.
private struct HomeMenuPreview: View {
    let item: GameItem

    /// Only pictures can become a banner or icon; a dropped ROM or sound is ignored.
    private func isImage(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "heic", "webp"].contains(url.pathExtension.lowercased())
    }

    var body: some View {
        HStack {
            VStack(spacing: 14) {
                if let preview = item.preview3D {
                    BannerModelView(preview: preview)
                        .frame(maxWidth: 420)
                        .frame(height: 210)
                        .overlay(alignment: .topTrailing) {
                            Text("3D-preview · sleep om te draaien")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .glassEffect(.regular, in: .capsule)
                                .padding(6)
                        }
                } else if let banner = item.bannerPreview {
                    Image(nsImage: banner)
                        .interpolation(.high)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 360, maxHeight: item.previewIsTexture ? 190 : 180)
                        .clipShape(RoundedRectangle(cornerRadius: item.previewIsTexture ? 12 : 0, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            if item.previewIsTexture {
                                Text("3D-model · textuur")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .glassEffect(.regular, in: .capsule)
                                    .padding(6)
                            }
                        }
                        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            loadURLs(providers) { if let url = $0.first(where: isImage) { item.bannerImage = url } }
                            return true
                        }
                        .help("Sleep een afbeelding hierheen voor de banner")
                }
                HStack(spacing: 12) {
                    if let icon = item.iconPreview {
                        Image(nsImage: icon)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                                loadURLs(providers) { if let url = $0.first(where: isImage) { item.iconImage = url } }
                                return true
                            }
                            .help("Sleep een afbeelding hierheen voor het icoon")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.longTitle.isEmpty ? item.displayTitle : item.longTitle)
                            .font(.headline).lineLimit(2)
                        if !item.publisher.isEmpty {
                            Text(item.publisher).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    SystemBadge(system: item.rom.system, code: item.rom.gameCode)
                }
                .padding(12)
                .frame(maxWidth: 360)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
            }
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if let error = item.previewError {
                Text(error).font(.caption).foregroundStyle(.red).padding(6)
            }
        }
    }
}

/// The project's header behind the form: the game's cover over the full width, blurred and
/// fading into the window background. Without art, the console's color.
private struct HeroBackdrop: View {
    let item: GameItem
    private let height: CGFloat = 460

    var body: some View {
        ZStack {
            if let cover = item.heroCover {
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .clipped()
                    .blur(radius: 40, opaque: true)
                    .saturation(1.15)
                    .overlay(Color.black.opacity(0.5))
            } else {
                LinearGradient(colors: [item.rom.system.tint.opacity(0.6), item.rom.system.tint.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.4),
                                   .init(color: .clear, location: 0.95)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.3), value: item.heroCover == nil)
    }
}

private struct SystemBadge: View {
    let system: GameSystem
    let code: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Label(system == .gb ? "GB/GBC" : system == .gba ? "GBA" : "NDS", systemImage: system.symbol)
                .font(.caption.weight(.semibold))
            Text(code).font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Look

/// The console's shell colour: the donor's own, a real GBC colour, or any colour.
private struct ShellColorPicker: View {
    @Bindable var item: GameItem

    private var donor: ColorRGB? { BannerTemplates.donorBody(.gb) }
    private var columns: [GridItem] { Array(repeating: GridItem(.fixed(20), spacing: 6), count: 13) }

    private var currentName: String {
        guard let color = item.bodyColor else { return String(localized: "Kleur van de donor") }
        return ShellColors.gbc.first { $0.color == color }?.name ?? color.hex
    }

    private var colorBinding: Binding<Color> {
        Binding {
            let c = item.effectiveBodyColor
            return Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
        } set: { color in
            guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, (v * 255).rounded()))) }
            item.bodyColor = ColorRGB(r: byte(srgb.redComponent), g: byte(srgb.greenComponent), b: byte(srgb.blueComponent))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Kleur van de console")
                Spacer()
                Text(currentName).foregroundStyle(.secondary)
                ColorPicker("Eigen kleur", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .help("Kies een eigen kleur")
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                if let donor {
                    swatch(donor, selected: item.bodyColor == nil, name: String(localized: "Kleur van de donor")) {
                        item.bodyColor = nil
                    }
                }
                ForEach(ShellColors.gbc) { shell in
                    swatch(shell.color, selected: item.bodyColor == shell.color, name: shell.name) {
                        item.bodyColor = shell.color
                    }
                }
            }
        }
    }

    private func swatch(_ color: ColorRGB, selected: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255))
                .frame(width: 18, height: 18)
                .overlay {
                    Circle().strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: selected ? 2 : 1)
                        .padding(selected ? -3 : 0)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The border with SELECT or START, with the top screen as the 3DS shows it.
private struct BorderPicker: View {
    @Bindable var item: GameItem

    var body: some View {
        Picker("Rand bij SELECT/START", selection: $item.borderStyle) {
            ForEach(BorderStyle.allCases) { Text($0.label).tag($0) }
        }
        if item.borderStyle == .custom {
            ArtRow(title: String(localized: "Randbestand"), detail: String(localized: "PNG van 400 × 240 met een doorzichtig gamevenster"),
                   url: $item.borderImage, kinds: ["png"])
        }
        if let preview = item.borderPreview {
            Image(nsImage: preview)
                .interpolation(.none)
                .resizable()
                .aspectRatio(400.0 / 240.0, contentMode: .fit)
                .frame(maxWidth: 400)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Voorbeeld van het bovenscherm met de rand")
        }
        if let problem = item.borderProblem {
            Label(problem, systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
        }
        switch item.borderStyle {
        case .original:
            EmptyView()
        case .drawn:
            Text("Een eigen console-voorkant zonder logo's, in de kleur van de console. Controleer hem op je 3DS voordat je hem overal gebruikt.")
                .font(.caption).foregroundStyle(.secondary)
        case .custom:
            Text("Een eigen rand vervangt die van de donor. Controleer hem op je 3DS voordat je hem overal gebruikt.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct LookSection: View {
    @Bindable var item: GameItem

    private var imageTypes: [String] { ["png", "jpg", "jpeg", "gif", "bmp", "tiff", "heic", "webp"] }

    var body: some View {
        Section {
            HomeMenuPreview(item: item)
                .id("look")
            Picker("Banner", selection: $item.bannerStyle) {
                ForEach(BannerStyle.allCases.filter { $0 != .model3D || BannerTemplates.get(item.rom.system) != nil }) {
                    Text($0.label).tag($0)
                }
            }
            .pickerStyle(.segmented)
            if BannerTemplates.get(item.rom.system) == nil {
                Text("Voor een 3D-banner: importeer een banner-donor bij Instellingen → Templates.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if item.rom.system == .gb {
                let recolorable = item.bannerStyle == .model3D && BannerTemplates.donorBody(.gb) != nil
                if recolorable || item.borderStyle == .drawn {
                    ShellColorPicker(item: item)
                }
                if BannerTemplates.donorFace != nil {
                    BorderPicker(item: item)
                }
            }
            if item.bannerImage == nil, item.match?.hasArt == true, item.bannerStyle != .card, item.bannerStyle != .dsTile {
                Picker(item.bannerStyle == .cartridge ? "Label" : "Afbeelding", selection: $item.labelArt) {
                    ForEach(ArtChoice.allCases.filter { $0 == .none || item.art($0) != nil }) { Text($0.label).tag($0) }
                }
            }
            if item.rom.system != .nds, item.iconImage == nil, item.match?.hasArt == true {
                Picker("Icoon", selection: $item.iconArt) {
                    ForEach(ArtChoice.allCases.filter { $0 == .none || item.art($0) != nil }) { choice in
                        Text(choice == .none ? String(localized: "Gegenereerd") : choice.label).tag(choice)
                    }
                }
            }
            ArtRow(title: String(localized: "Eigen icoon"), detail: item.rom.system == .nds ? String(localized: "Anders het icoon uit de ROM") : "48 × 48",
                   url: $item.iconImage, kinds: imageTypes)
            ArtRow(title: item.bannerStyle == .cartridge ? String(localized: "Eigen label") : String(localized: "Eigen banner"),
                   detail: item.bannerStyle == .cartridge ? String(localized: "Afbeelding op de cartridge") : "256 × 128",
                   url: $item.bannerImage, kinds: imageTypes)
            ArtRow(title: String(localized: "Bannergeluid"), detail: item.rom.system == .nds ? String(localized: "Standaard DS-geluid") : String(localized: "Standaard stil"),
                   url: $item.bannerSound, kinds: ["wav", "ogg"])
        } header: {
            HStack {
                Text("Uiterlijk")
                Spacer()
                if item.lookingUp {
                    ProgressView().controlSize(.mini)
                    Text("Zoeken in database…").font(.caption).foregroundStyle(.secondary)
                } else if let match = item.match {
                    Label(match.name ?? String(localized: "Box art van GameTDB"), systemImage: "checkmark.seal.fill")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if item.lookupDone {
                    Button("Opnieuw zoeken") { item.lookUpArt() }
                        .font(.caption).buttonStyle(.link)
                }
            }
        } footer: {
            if item.lookupDone && item.match == nil {
                Text("Niet gevonden in de No-Intro-database (libretro). Kies zelf een afbeelding, of gebruik de stijl Kaart.")
            }
        }
    }
}

// MARK: - Save import

private struct SaveSection: View {
    @Bindable var item: GameItem
    let model: AppModel

    var body: some View {
        Section {
            ArtRow(title: String(localized: "Emulator-save"), detail: String(localized: ".sav, .srm of .dsv"), url: $item.emulatorSave,
                   kinds: ["sav", "srm", "dsv", "sa1", "saveram"])
                .id("saves")
            LabeledContent {
                Button("Haal save op…") { model.pullSave(item) }
                    .disabled(model.sdAccess == nil || item.savingBusy || item.uniqueId == nil)
            } label: {
                Text("Save van de 3DS")
                Text(model.sdAccess.map { "Van \($0.label), als emulator-save" } ?? "Stel ftpd in of koppel de SD-kaart")
            }
            if item.emulatorSave != nil {
                HStack {
                    if item.savingBusy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Exporteer naar map…") { model.transferSave(item, upload: false) }
                    Button("Zet op 3DS") { model.transferSave(item, upload: true) }
                        .buttonStyle(.glassProminent)
                        .disabled(model.sdAccess == nil)
                        .help(model.sdAccess?.label ?? String(localized: "Stel ftpd in of koppel de SD-kaart (Instellingen)"))
                }
                .disabled(item.savingBusy || item.uniqueId == nil)
            }
            if item.rom.system != .nds, let id = item.uniqueId {
                LabeledContent("Title ID") {
                    Text(String(format: "%016llX", 0x0004_0000_0000_0000 | UInt64(id) << 8))
                        .font(.body.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Checkpoint-map") {
                    Text(SaveTransfer.checkpointTitleFolder(uniqueId: id, shortTitle: item.shortTitle)
                        .replacingOccurrences(of: "/3ds/Checkpoint/saves/", with: ""))
                        .font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                }
            }
            if let result = item.saveResult {
                SaveResultView(result: result, item: item)
            }
        } header: {
            Text("Save overzetten")
        } footer: {
            switch item.rom.system {
            case .nds: Text("Gaat naar de map saves/ naast de ROM op je SD-kaart; nds-bootstrap gebruikt hem direct.")
            case .gba: Text("Wordt omgezet naar het save-type van deze CIA en als Checkpoint-backup klaargezet. Installeer eerst de CIA.")
            case .gb: Text("Wordt omgezet naar sav.dat en als Checkpoint-backup klaargezet. Installeer eerst de CIA.")
            }
        }
    }
}

/// The outcome of a save transfer: what was placed where, and what to do on the 3DS.
private struct SaveResultView: View {
    let result: SaveResult
    @Bindable var item: GameItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .font(.headline)
                .foregroundStyle(result.ok ? .green : .red)

            if !result.steps.isEmpty {
                HStack {
                    Text("Op je 3DS").font(.subheadline.weight(.semibold))
                    Spacer()
                    if !result.fallback.isEmpty {
                        Picker("Route", selection: $item.saveRoute) {
                            Text("Checkpoint").tag(0)
                            Text("GodMode9").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                StepList(steps: item.saveRoute == 1 && !result.fallback.isEmpty ? result.fallback : result.steps)
            }

            if !result.files.isEmpty || !result.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(result.files, id: \.self) { path in
                        Label(path, systemImage: "doc")
                            .font(.caption.monospaced())
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    ForEach(result.notes, id: \.self) { Label($0, systemImage: "info.circle").font(.caption) }
                    // The save that was on the 3DS was copied to the Mac before it was overwritten.
                    if result.notes.contains(where: { $0.contains(SaveTransfer.overwrittenSavesFolder.path) }) {
                        Button("Toon de vorige save in Finder") {
                            NSWorkspace.shared.open(SaveTransfer.overwrittenSavesFolder)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Numbered steps: a bold title per step with its details below.
private struct StepList: View {
    let steps: [SaveTransfer.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.callout.weight(.medium))
                        if let detail = step.detail {
                            Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - File rows

/// A row for an optional file: its name with "Kies…" and a reset, and drop support.
private struct ArtRow: View {
    let title: String
    let detail: String
    @Binding var url: URL?
    let kinds: [String]

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if let url {
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Button("Wis", systemImage: "xmark.circle.fill") { self.url = nil }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                Button("Kies…") {
                    if let chosen = chooseFile(kinds, message: title) { url = chosen }
                }
            }
        } label: {
            Text(title)
            Text(url == nil ? detail : String(localized: "Eigen bestand"))
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            loadURLs(providers) { urls in
                if let first = urls.first(where: { kinds.contains($0.pathExtension.lowercased()) }) { url = first }
            }
            return true
        }
    }
}

// MARK: - System options

private struct GbaOptionsSection: View {
    @Bindable var item: GameItem

    var body: some View {
        Section {
            Picker("Save-type", selection: $item.gbaSave) {
                Text("Automatisch\(item.detectedSave.map { " · \($0.label)" } ?? "")").tag(GbaSaveType?.none)
                Divider()
                ForEach(GbaSaveType.allCases) { Text($0.label).tag(GbaSaveType?.some($0)) }
            }
            Picker("Scherm", selection: $item.gbaScreen) {
                ForEach(GbaScreen.allCases) { Text($0.label).tag($0) }
            }
            LabeledContent {
                HStack {
                    Slider(value: Binding(get: { item.gbaGhosting }, set: { item.gbaGhosting = $0.rounded() }), in: 0...255) {
                        Text("Ghosting")
                    } minimumValueLabel: {
                        Text("Sterk").font(.caption)
                    } maximumValueLabel: {
                        Text("Uit").font(.caption)
                    }
                    .labelsHidden()
                    Text("\(Int(item.gbaGhosting))").monospacedDigit().foregroundStyle(.secondary).frame(width: 32)
                }
            } label: {
                Text("Ghosting")
                Text("Naijlen van het vorige beeld, zoals op een echt GBA-scherm")
            }
            if !GbaTemplate.isInstalled() {
                Label("De GBA-template wordt bij de eerste build gedownload.", systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Game Boy Advance")
        }
    }
}

private struct GbOptionsSection: View {
    @Bindable var item: GameItem
    let openSettings: () -> Void

    var body: some View {
        Section {
            if !GbVcTemplate.isInstalled() {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Geen GB/GBC-donor geïmporteerd", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("De Virtual Console-emulator is van Nintendo en zit niet in de app. Importeer een GBC Virtual Console-game die je bezit.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Open Instellingen", action: openSettings)
                }
            }
            LabeledContent {
                PaletteChooser(selection: $item.gbOptions.palette)
            } label: {
                Text("Kleurpalet")
                Text("Voor Game Boy-games zonder kleur")
            }
            if item.canForceDmg {
                Toggle(isOn: $item.gbOptions.forceDmg) {
                    Text("Als Game Boy spelen")
                    Text("Deze GBC-game draait ook op een gewone Game Boy; speel hem met het palet")
                }
            }
            Picker("Scherm", selection: Binding(get: { item.gbOptions.darkFilter }, set: { item.gbOptions.darkFilter = $0 })) {
                Text("Zoals donor").tag(Bool?.none)
                Text("Gedimd (officieel)").tag(Bool?.some(true))
                Text("Helder").tag(Bool?.some(false))
            }
            Picker("Bewegingsonscherpte", selection: Binding(get: { item.gbOptions.motionBlur },
                                                             set: { item.gbOptions.motionBlur = $0 })) {
                Text("Zoals donor").tag(Bool?.none)
                Text("Aan").tag(Bool?.some(true))
                Text("Uit").tag(Bool?.some(false))
            }
        } header: {
            Text("Game Boy / Color")
        }
    }
}

/// Palette swatches: "donor" plus the presets.
private struct PaletteChooser: View {
    @Binding var selection: GbPalette?

    var body: some View {
        HStack(spacing: 8) {
            chip(nil, help: String(localized: "Zoals donor"))
            ForEach(GbPalette.presets) { chip($0, help: $0.name) }
        }
    }

    private func chip(_ palette: GbPalette?, help: String) -> some View {
        let selected = selection == palette
        return Button {
            selection = palette
        } label: {
            Group {
                if let palette {
                    HStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { index in
                            let color = palette.colors[index]
                            Color(red: Double(color.r) / 31, green: Double(color.g) / 31, blue: Double(color.b) / 31)
                        }
                    }
                } else {
                    Image(systemName: "shippingbox").font(.caption).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                }
            }
            .frame(width: 34, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct NdsOptionsSection: View {
    @Bindable var item: GameItem
    let model: AppModel
    let openSettings: () -> Void

    var body: some View {
        Section {
            LabeledContent {
                TextField("SD-pad", text: $item.ndsSdPath)
                    .labelsHidden()
                    .font(.body.monospaced())
            } label: {
                Text("SD-pad van de ROM")
                // Said here, next to the field, not only in the action bar.
                if let problem = BuildJob.ndsSdPathProblem(item.ndsSdPath) {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("De forwarder start de game vanaf dit pad")
                }
            }
            .id("nds")
            if !model.dsReady {
                // Builds work without it, but the game does not start: say so before that surprises.
                LabeledContent {
                    OpenSetupButton(title: String(localized: "Bekijk setup…"))
                } label: {
                    Label("Werkt pas als bootstrap.cia en de Forwarder pack op je 3DS staan.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            LabeledContent {
                HStack {
                    switch item.romUpload {
                    case .idle: EmptyView()
                    case .busy: ProgressView().controlSize(.small)
                    case .done(let target):
                        Label("Op \(target)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed(let message):
                        Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red).lineLimit(2)
                    }
                    Button("Zet ROM op SD") { model.putNdsRom(item) }
                        .disabled(item.isTransferring)
                }
            } label: {
                Text("ROM naar de SD-kaart")
                Text(model.sdAccess.map { "Via \($0.label)" } ?? "Start ftpd of koppel de SD-kaart")
            }
            Picker("Modus", selection: $item.dsSettings.dsiMode) {
                Text("Standaard").tag(-1)
                Text("DS").tag(0)
                Text("Automatisch").tag(1)
                Text("DSi").tag(2)
            }
            Picker("Processor", selection: $item.dsSettings.boostCpu) {
                Text("Standaard").tag(-1)
                Text("67 MHz (DS)").tag(0)
                Text("133 MHz (DSi)").tag(1)
            }
            Picker("VRAM", selection: $item.dsSettings.boostVram) {
                Text("Standaard").tag(-1)
                Text("DS").tag(0)
                Text("DSi").tag(1)
            }
            Picker("Breedbeeld", selection: $item.dsSettings.widescreen) {
                Text("Standaard").tag(-1)
                Text("Uit").tag(0)
                Text("Aan").tag(1)
                Text("Geforceerd").tag(2)
            }
            if !item.dsSettings.isDefault {
                Label("Deze instellingen gaan met de ROM mee naar de SD-kaart.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Nintendo DS-forwarder")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("De game draait in de DS-modus van de 3DS via nds-bootstrap. Standaard betekent: wat nds-bootstrap zelf kiest. Eenmalig nodig: bootstrap.cia en de DS Game Forwarder pack.")
                Button("Open DS-setup in Instellingen", action: openSettings)
                    .buttonStyle(.link)
            }
        }
    }
}

// MARK: - Floating action bar

/// The main actions for the selected game, floating in glass at the bottom of the window.
struct ActionBar: View {
    let item: GameItem
    let model: AppModel

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 10) {
                status
                    .frame(maxWidth: 320, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .glassEffect(.regular, in: .capsule)

                if item.rom.system == .nds {
                    Button {
                        model.putNdsRom(item)
                    } label: {
                        Label("ROM op SD", systemImage: item.romUpload.isDone ? "checkmark.circle.fill" : "sdcard")
                    }
                    .buttonStyle(.glass)
                    // While building, the build itself may be copying the same .nds.
                    .disabled(item.isTransferring)
                    .help(model.sdAccess.map { "Zet de .nds op \(item.ndsSdPath) via \($0.label)" } ?? "Start ftpd of koppel de SD-kaart")
                }

                if let cia = model.builtCia(item) {
                    Menu {
                        Button("Via QR-code (Scan QR Code)", systemImage: "qrcode") { model.installViaQr(item) }
                        Button(model.ftpConfigured ? String(localized: "Via netwerk (Receive URLs)")
                                                   : String(localized: "Via netwerk: vul eerst het IP-adres in"),
                               systemImage: "wifi") { model.installViaFbi(item) }
                            .disabled(!model.ftpConfigured)
                        Divider()
                        Button("Toon in Finder", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting([cia])
                        }
                    } label: {
                        Label("Installeer", systemImage: "square.and.arrow.down.on.square")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .fixedSize()
                    .disabled(item.isTransferring || item.status == .queued)
                }

                if item.isBusy || item.romUpload == .busy || item.status == .queued {
                    // While something runs for this game, the main button stops it (⌘. as elsewhere on the Mac).
                    Button {
                        model.stop(item)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .frame(minWidth: 110)
                    }
                    .buttonStyle(.glass)
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop het bouwen, versturen of installeren (⌘.)")
                } else {
                    Button {
                        model.build([item])
                    } label: {
                        Label(model.builtCia(item) == nil ? "Bouw CIA" : "Opnieuw bouwen", systemImage: "hammer.fill")
                            .frame(minWidth: 110)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(item.blocker != nil)
                    .help(item.blocker ?? String(localized: "Bouw de CIA (⌘B)"))
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var status: some View {
        if let fraction = item.transferProgress {
            HStack(spacing: 8) {
                ProgressView(value: fraction).frame(width: 110)
                Text("\(Int(fraction * 100))%").monospacedDigit()
                Text(item.romUpload == .busy ? "ROM naar SD" : "Uploaden").lineLimit(1)
            }
            .foregroundStyle(.secondary)
        } else {
            statusText
        }
    }

    @ViewBuilder private var statusText: some View {
        switch item.status {
        case .building, .uploading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(item.log.last ?? (item.status == .building ? String(localized: "Bouwen…") : String(localized: "Uploaden…"))).lineLimit(1)
            }
            .foregroundStyle(.secondary)
        case .queued:
            Label("In de wachtrij", systemImage: "clock").foregroundStyle(.secondary)
        case .done(let url):
            Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).lineLimit(1).truncationMode(.middle)
        case .failed(let message):
            Button {
                model.showsLog = true
            } label: {
                Label(message, systemImage: "exclamationmark.triangle.fill").lineLimit(1)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.orange)
            .help(message)
        case .cancelled:
            Label("Gestopt", systemImage: "stop.circle").foregroundStyle(.secondary)
        case .idle:
            if let blocker = item.blocker {
                Label(blocker, systemImage: "info.circle").foregroundStyle(.secondary).lineLimit(1).help(blocker)
            } else if let summary = model.afterBuildSummary {
                Label(summary, systemImage: "sparkles").foregroundStyle(.secondary).lineLimit(1)
            } else {
                Label("Klaar om te bouwen", systemImage: "checkmark.seal").foregroundStyle(.secondary)
            }
        }
    }
}

extension GameItem.RomUpload {
    var isDone: Bool { if case .done = self { true } else { false } }
}

/// The parts of the project page, one at a time under the header.
enum DetailTab: String, CaseIterable, Identifiable {
    case general, look, options, saves, advanced
    var id: String { rawValue }

    func label(for system: GameSystem) -> String {
        switch self {
        case .general: String(localized: "Algemeen")
        case .look: String(localized: "Uiterlijk")
        case .options: system == .nds ? String(localized: "DS-forwarder") : String(localized: "Opties")
        case .saves: String(localized: "Saves")
        case .advanced: String(localized: "Geavanceerd")
        }
    }
}
