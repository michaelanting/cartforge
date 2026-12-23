import AppKit
import InjectorCore
import SwiftUI

/// Settings screen state that is not a preference (status and messages).
@MainActor
@Observable
final class SettingsModel {
    static let shared = SettingsModel()
    var gbaInstalled = GbaTemplate.isInstalled()
    var gbInstalled = GbVcTemplate.isInstalled()
    var busy = false
    var message: String?
    var messageIsError = false
    var ftpStatus: String?
    var ftpOk = false
    var checkingFtp = false
    var searching = false
    var found: [Discovery.Found]?
    var bannerImported: [GameSystem: Bool] = [:]
    var packBusy = false
    var packStatus: String?
    var packOk = false

    /// Downloads YANBF's bootstrap.cia (not bundled: GPL-2) and shows it as an FBI QR code.
    func installBootstrap(_ model: AppModel) {
        packBusy = true
        packStatus = String(localized: "Bezig…")
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in SettingsModel.shared.packStatus = line } }
        Task {
            do {
                let cia = try await BootstrapCia.ensure(log: log)
                model.showQr([cia], title: "bootstrap.cia")
                NSApp.windows.first { $0.title == "CartForge" || $0.title == "CartForge" }?.makeKeyAndOrderFront(nil)
                packStatus = String(localized: "Scan de QR-code in het hoofdvenster met FBI.")
                packOk = true
            } catch {
                packStatus = error.localizedDescription
                packOk = false
            }
            packBusy = false
        }
    }

    func installWidescreen(_ model: AppModel) {
        guard let access = model.sdAccess else {
            packStatus = String(localized: "Start ftpd op je 3DS en vul het IP-adres in (tab 3DS-verbinding), of koppel de SD-kaart.")
            packOk = false
            return
        }
        packBusy = true
        packStatus = String(localized: "Bezig…")
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in SettingsModel.shared.packStatus = line } }
        Task {
            do {
                try await WidescreenPack.install(to: access, log: log)
                packStatus = String(localized: "Breedbeeld-pack staat op de SD-kaart.")
                packOk = true
            } catch {
                packStatus = error.localizedDescription
                packOk = false
            }
            packBusy = false
        }
    }

    func installPack(_ model: AppModel) {
        guard let access = model.sdAccess else {
            packStatus = String(localized: "Start ftpd op je 3DS en vul het IP-adres in (tab 3DS-verbinding), of koppel de SD-kaart.")
            packOk = false
            return
        }
        packBusy = true
        packStatus = String(localized: "Bezig…")
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in SettingsModel.shared.packStatus = line } }
        Task {
            do {
                try await ForwarderPack.install(to: access, log: log)
                packOk = true
                model.dsPackOnCard = true
            } catch {
                packStatus = error.localizedDescription
                packOk = false
            }
            packBusy = false
        }
    }

    func refresh() {
        gbaInstalled = GbaTemplate.isInstalled()
        gbInstalled = GbVcTemplate.isInstalled()
        for system in GameSystem.allCases { bannerImported[system] = BannerTemplate.isImported(for: system) }
    }

    /// Runs `action` off the main actor: reading and repacking a donor CIA takes a while.
    func run(_ action: @escaping @Sendable () async throws -> Void) {
        busy = true
        message = nil
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try await action() }.value
                // A new or removed donor changes the models, colours and borders on offer.
                BannerTemplates.reset()
                message = String(localized: "Gelukt.")
                messageIsError = false
            } catch {
                message = error.localizedDescription
                messageIsError = true
            }
            refresh()
            busy = false
        }
    }
}

/// The Settings tabs, so other parts of the app can open Settings at the right one.
enum SettingsTab: String {
    case general, templates, defaults, connection, ds, changelog

    static let storageKey = "settingsTab"
}

struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var tab = SettingsTab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            Tab("Algemeen", systemImage: "gearshape", value: SettingsTab.general.rawValue) { GeneralPane(model: AppModel.shared) }
            Tab("Templates", systemImage: "shippingbox", value: SettingsTab.templates.rawValue) { TemplatesPane() }
            Tab("Standaarden", systemImage: "slider.horizontal.3", value: SettingsTab.defaults.rawValue) { DefaultsPane(model: AppModel.shared) }
            Tab("3DS-verbinding", systemImage: "wifi", value: SettingsTab.connection.rawValue) { ConnectionPane(model: AppModel.shared) }
            Tab("Nintendo DS", systemImage: "rectangle.split.1x2", value: SettingsTab.ds.rawValue) { DsPane() }
            Tab("Wat is er nieuw", systemImage: "sparkles", value: SettingsTab.changelog.rawValue) { ChangelogPane() }
        }
        .frame(width: 560, height: 470)
    }
}

/// What the app does online, and links: privacy choices in one visible place.
private struct GeneralPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Zoek namen en art online op", isOn: $model.lookUpOnline)
                Toggle("Zoek automatisch naar updates", isOn: Binding(get: { AppUpdater.shared.automaticallyChecks },
                                                                     set: { AppUpdater.shared.automaticallyChecks = $0 }))
                    .disabled(!AppUpdater.shared.isAvailable)
            } header: {
                Text("Online")
            } footer: {
                Text("Art en namen komen van libretro (GitHub) en GameTDB: daarvoor gaan de naam van de game en bij DS de gamecode naar die sites. De checksum van je ROM blijft op je Mac. De update-check vraagt bij GitHub op of er een nieuwe versie is. CartForge installeert alleen een update die met de sleutel van CartForge is ondertekend, en pas als jij dat kiest; tijdens bouwen of versturen naar je 3DS herstart hij nooit.")
            }
            Section {
                Link("CartForge op GitHub", destination: URL(string: "https://github.com/michaelanting/cartforge#readme")!)
                Link("Meld een probleem…", destination: URL(string: "https://github.com/michaelanting/cartforge/issues/new")!)
            } header: {
                Text("Hulp")
            }
        }
        .formStyle(.grouped)
    }
}

private struct TemplatesPane: View {
    @Bindable private var state = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                status(state.gbaInstalled)
                HStack {
                    Button("Downloaden") { state.run { try await GbaTemplate.download() } }
                    Button("Importeer donor…") {
                        if let url = chooseFile(["cia", "cxi", "app"], message: String(localized: "Kies een ontsleutelde GBA VC-CIA")) {
                            state.run { try GbaTemplate.importDonor(url) }
                        }
                    }
                    Spacer()
                    Button("Verwijder", role: .destructive) { state.run { try GbaTemplate.remove() } }
                        .disabled(!state.gbaInstalled)
                    RebuildButton(system: .gba)
                }
            } header: {
                Text("GBA-template")
            } footer: {
                Text("GBA-games draaien in de ingebouwde GBA-modus van de 3DS en hebben alleen een kleine template nodig. Downloaden haalt een vaste kopie op en controleert de SHA-256.")
            }

            Section {
                status(state.gbInstalled)
                HStack {
                    Button("Importeer donor…") {
                        if let url = chooseFile(["cia", "cxi", "app"], message: String(localized: "Kies een ontsleutelde GBC VC-CIA")) {
                            state.run { try GbVcTemplate.importDonor(url) }
                        }
                    }
                    Spacer()
                    Button("Verwijder", role: .destructive) { state.run { try GbVcTemplate.remove() } }
                        .disabled(!state.gbInstalled)
                    RebuildButton(system: .gb)
                }
            } header: {
                Text("GB/GBC-donor")
            } footer: {
                Text("Een Game Boy Color Virtual Console-game die je bezit, geëxporteerd met GodMode9 (Title manager → de game → Build CIA (standard)). De emulator daarin speelt ook Game Boy-games.")
            }

            Section {
                ForEach([GameSystem.gb, .gba, .nds]) { system in
                    BannerDonorRow(system: system, state: state)
                }
            } header: {
                Text("3D-banners")
            } footer: {
                Text("Het 3D-model komt uit een CIA die je zelf hebt: je GBC-donor, of een eigen GBA-inject. De app vervangt de afbeelding en de titel. Zonder model biedt de app de 2D-stijlen aan; voor DS-games is de stijl DS wat de 3DS zelf bij DS-games laat zien.")
            }

            if let message = state.message {
                Label(message, systemImage: state.messageIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(state.messageIsError ? .red : .green)
            }
        }
        .formStyle(.grouped)
        .disabled(state.busy)
        .onAppear { state.refresh() }
    }

    fileprivate static func statusLabel(_ installed: Bool) -> some View {
        Label(installed ? "Geïnstalleerd" : "Niet geïnstalleerd",
              systemImage: installed ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(installed ? .green : .secondary)
    }

    private func status(_ installed: Bool) -> some View {
        Label(installed ? "Geïnstalleerd" : "Niet geïnstalleerd",
              systemImage: installed ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(installed ? .green : .secondary)
    }
}

private struct ConnectionPane: View {
    @Bindable var model: AppModel
    @Bindable private var state = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                TextField("IP-adres van je 3DS", text: $model.ftpHost, prompt: Text("bijv. 192.168.1.42"))
                TextField("Poort van ftpd", value: $model.ftpPort, format: .number.grouping(.never))
                HStack {
                    Button("Test verbinding") {
                        state.checkingFtp = true
                        state.ftpStatus = nil
                        let target = FtpUpload.Target(host: model.ftpHost, port: model.ftpPort)
                        Task {
                            let error = await FtpUpload.check(target)
                            state.ftpOk = error == nil
                            state.ftpStatus = error ?? String(localized: "Verbonden met ftpd.")
                            state.checkingFtp = false
                        }
                    }
                    .disabled(!model.ftpConfigured || state.checkingFtp)
                    Button("Zoek mijn 3DS") {
                        state.searching = true
                        state.found = nil
                        Task {
                            let found = await Discovery.findFtpd()
                            state.found = found
                            state.searching = false
                            if found.count == 1 { model.ftpHost = found[0].host }
                        }
                    }
                    .disabled(state.searching)
                    .help("Zoekt in je netwerk naar een 3DS met ftpd open")
                    if state.searching { ProgressView().controlSize(.small) }
                    if state.checkingFtp { ProgressView().controlSize(.small) }
                    if let status = state.ftpStatus {
                        Label(status, systemImage: state.ftpOk ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(state.ftpOk ? .green : .red)
                            .lineLimit(2)
                    }
                }
                if let found = state.found {
                    if found.isEmpty {
                        Label("Geen 3DS met ftpd gevonden. Staat ftpd open en zit je 3DS op hetzelfde wifi?",
                              systemImage: "magnifyingglass").foregroundStyle(.secondary)
                    } else {
                        ForEach(found, id: \.self) { result in
                            HStack {
                                Label(result.host, systemImage: "gamecontroller").font(.body.monospaced())
                                Text(result.greeting).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                if model.ftpHost == result.host {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                } else {
                                    Button("Gebruik") { model.ftpHost = result.host }
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("3DS in je netwerk")
            } footer: {
                Text("Het IP-adres staat bovenin ftpd en in FBI → Remote Install → Receive URLs over the network. ftpd gebruikt poort 5000; FBI luistert ook op 5000, dus gebruik ze niet tegelijk.")
            }

            Section {
                LabeledContent {
                    HStack {
                        Text(model.sdCardRoot?.path ?? String(localized: "Geen")).foregroundStyle(model.sdCardMounted ? .primary : .secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Zoek") { model.sdCardRoot = SdCardAccess.detect().first ?? model.sdCardRoot }
                        Button("Kies…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.message = String(localized: "Kies de root van je 3DS SD-kaart")
                            if panel.runModal() == .OK { model.sdCardRoot = panel.url }
                        }
                    }
                } label: {
                    Text("SD-kaart")
                    Text(model.sdCardMounted ? "Gekoppeld" : "Niet gekoppeld (kaartlezer)")
                }
            } header: {
                Text("SD-kaart op de Mac")
            } footer: {
                Text("Als de kaart in een kaartlezer zit, kan de app er direct naar schrijven. De app herkent hem aan de map \"Nintendo 3DS\".")
            }

            Section("Na het bouwen") {
                Picker("CIA", selection: $model.afterBuild) {
                    ForEach(AfterBuild.allCases) { Text($0.label).tag($0) }
                }
                TextField("Map op SD-kaart", text: $model.ciaFolderOnSd)
                    .disabled(model.afterBuild != .ftp && model.afterBuild != .sdCard)
                Toggle("Bij NDS ook de .nds op het SD-pad zetten", isOn: $model.uploadNdsRom)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DsPane: View {
    @Bindable private var state = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                // One row per step, each with its own button, so labels never get cut off.
                LabeledContent {
                    Button("Installeer…") { state.installBootstrap(AppModel.shared) }
                        .buttonStyle(.glassProminent)
                        .disabled(state.packBusy)
                        .help("Toont een QR-code voor FBI; de app downloadt bootstrap.cia van YANBF")
                } label: {
                    step(1, String(localized: "Installeer bootstrap.cia met FBI."))
                }
                LabeledContent {
                    Button("Zet op SD") { state.installPack(AppModel.shared) }
                        .disabled(state.packBusy)
                        .help("Via ftpd of de SD-kaart in je Mac; bestaande .ini-bestanden blijven staan")
                } label: {
                    step(2, String(localized: "Zet de DS Game Forwarder pack op de SD-kaart."))
                }
                LabeledContent {
                    EmptyView()
                } label: {
                    step(3, String(localized: "Zet per game de .nds op zijn SD-pad: met ROM op SD, of automatisch na het bouwen."))
                }
                LabeledContent {
                    Button("Zet op SD") { state.installWidescreen(AppModel.shared) }
                        .disabled(state.packBusy)
                        .help("widescreen.pck van TWiLight Menu++, nodig voor Breedbeeld bij een DS-game")
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Breedbeeld-pack (optioneel)")
                        Text("Nodig voor de instelling Breedbeeld bij een DS-game")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let status = state.packStatus {
                    HStack {
                        if state.packBusy { ProgressView().controlSize(.small) }
                        Text(status).font(.callout).foregroundStyle(state.packOk ? .green : .secondary).lineLimit(2)
                    }
                }
            } header: {
                Text("Eenmalige setup")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DS-games draaien via nds-bootstrap in de DS-modus van de 3DS, op volle snelheid. Saves staan als .sav naast de ROM op de SD-kaart.")
                    Link("DS Game Forwarder pack op GitHub",
                         destination: URL(string: "https://github.com/RocketRobz/NTR_Forwarder/releases")!)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .frame(width: 22, height: 22)
                .glassEffect(.regular.tint(.accentColor), in: .circle)
            Text(text)
        }
    }
}

private struct BannerDonorRow: View {
    let system: GameSystem
    @Bindable var state: SettingsModel

    var body: some View {
        let imported = state.bannerImported[system] ?? BannerTemplate.isImported(for: system)
        LabeledContent {
            HStack {
                if imported {
                    Button("Verwijder", role: .destructive) {
                        state.run {
                            try BannerTemplate.remove(for: system)
                            await MainActor.run { BannerTemplates.reset() }
                        }
                    }
                }
                Button("Importeer…") {
                    if let url = chooseFile(["cia", "cxi", "app", "bin", "bnr"], message: String(localized: "Kies een CIA met een 3D-banner")) {
                        state.run {
                            _ = try BannerTemplate.importDonor(url, for: system)
                            await MainActor.run { BannerTemplates.reset() }
                        }
                    }
                }
            }
        } label: {
            Text(system.label)
            Text(imported ? "Eigen 3D-model geïmporteerd" : "Geen 3D-model")
        }
    }
}

/// The settings new games start with, per system.
private struct DefaultsPane: View {
    @Bindable var model: AppModel

    private func binding<T>(_ system: GameSystem, _ path: WritableKeyPath<SystemDefaults, T>) -> Binding<T> {
        Binding(get: { (model.systemDefaults[system.rawValue] ?? SystemDefaults())[keyPath: path] },
                set: {
                    var defaults = model.systemDefaults[system.rawValue] ?? SystemDefaults()
                    defaults[keyPath: path] = $0
                    model.systemDefaults[system.rawValue] = defaults
                })
    }

    private func stylePicker(_ system: GameSystem) -> some View {
        Picker("Banner", selection: binding(system, \.bannerStyle)) {
            Text("Automatisch").tag(String?.none)
            ForEach(BannerStyle.allCases) { Text($0.label).tag(String?.some($0.rawValue)) }
        }
    }

    var body: some View {
        Form {
            Section("Game Boy / Color") {
                stylePicker(.gb)
                Picker("Kleurpalet", selection: binding(.gb, \.gbPalette)) {
                    Text("Zoals donor").tag(String?.none)
                    ForEach(GbPalette.presets) { Text($0.name).tag(String?.some($0.id)) }
                }
                Picker("Scherm", selection: binding(.gb, \.gbDarkFilter)) {
                    Text("Zoals donor").tag(Bool?.none)
                    Text("Gedimd (officieel)").tag(Bool?.some(true))
                    Text("Helder").tag(Bool?.some(false))
                }
                Picker("Bewegingsonscherpte", selection: binding(.gb, \.gbMotionBlur)) {
                    Text("Zoals donor").tag(Bool?.none)
                    Text("Aan").tag(Bool?.some(true))
                    Text("Uit").tag(Bool?.some(false))
                }
            }
            Section("Game Boy Advance") {
                stylePicker(.gba)
                Picker("Scherm", selection: binding(.gba, \.gbaScreen)) {
                    Text("Automatisch").tag(String?.none)
                    ForEach(GbaScreen.allCases) { Text($0.label).tag(String?.some($0.rawValue)) }
                }
                LabeledContent("Ghosting") {
                    HStack {
                        Slider(value: Binding(get: { binding(.gba, \.gbaGhosting).wrappedValue ?? 128 },
                                              set: { binding(.gba, \.gbaGhosting).wrappedValue = $0.rounded() }),
                               in: 0...255)
                        Text("\(Int(binding(.gba, \.gbaGhosting).wrappedValue ?? 128))").monospacedDigit().frame(width: 32)
                    }
                }
            }
            Section("Nintendo DS") {
                stylePicker(.nds)
            }
            Section {
                Button("Alles terug naar automatisch", role: .destructive) { model.systemDefaults = [:] }
            } footer: {
                Text("Geldt voor games die je hierna toevoegt. Bij een game kun je ook kiezen voor \"Bewaar als standaard\".")
            }
        }
        .formStyle(.grouped)
    }
}

/// Rebuilds the queue's games of one system, e.g. after a new donor or template.
private struct RebuildButton: View {
    let system: GameSystem

    var body: some View {
        let games = AppModel.shared.items.filter { $0.rom.system == system }
        if !games.isEmpty {
            Button("Bouw opnieuw (\(games.count))") { AppModel.shared.build(games) }
                .help("Bouwt de projecten van dit systeem opnieuw, met de nieuwe template")
        }
    }
}

/// CHANGELOG.md from the app bundle: versions as headings, sections and bullet points.
private struct ChangelogPane: View {
    private enum Line: Hashable {
        case version(String), section(String), bullet(String), text(String)
    }

    private var lines: [Line] {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                return .version(line.dropFirst(3).replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: ""))
            }
            if line.hasPrefix("### ") { return .section(String(line.dropFirst(4))) }
            if line.hasPrefix("- ") { return .bullet(String(line.dropFirst(2))) }
            if line.hasPrefix("#") || line.isEmpty { return nil }
            return .text(line)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Versie \(AppUpdater.currentVersion)")
                    .font(.caption).foregroundStyle(.secondary)
                if lines.isEmpty {
                    ContentUnavailableView("Geen changelog", systemImage: "doc.text")
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    switch line {
                    case .version(let title):
                        Text(title).font(.title3.weight(.semibold)).padding(.top, 14)
                    case .section(let title):
                        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                    case .bullet(let text):
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.tint)
                            Text((try? AttributedString(markdown: text)) ?? AttributedString(text))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    case .text(let text):
                        Text((try? AttributedString(markdown: text)) ?? AttributedString(text)).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Spacer()
                    CheckForUpdatesButton()
                }
                .padding(.top, 12)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
