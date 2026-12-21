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
    var bannerImported: [GameSystem: Bool] = [:]
    var packBusy = false
    var packStatus: String?
    var packOk = false

    func installPack(_ model: AppModel) {
        guard let access = model.sdAccess else {
            packStatus = "Start ftpd op je 3DS en vul het IP-adres in (tab 3DS-verbinding), of koppel de SD-kaart."
            packOk = false
            return
        }
        packBusy = true
        packStatus = "Bezig…"
        let log: @Sendable (String) -> Void = { line in Task { @MainActor in SettingsModel.shared.packStatus = line } }
        Task {
            do {
                try await ForwarderPack.install(to: access, log: log)
                packOk = true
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

    func run(_ action: @escaping () async throws -> Void) {
        busy = true
        message = nil
        Task {
            do {
                try await action()
                message = "Gelukt."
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

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Algemeen", systemImage: "gearshape") { GeneralPane(model: AppModel.shared) }
            Tab("Templates", systemImage: "shippingbox") { TemplatesPane() }
            Tab("3DS-verbinding", systemImage: "wifi") { ConnectionPane(model: AppModel.shared) }
            Tab("Nintendo DS", systemImage: "rectangle.split.1x2") { DsPane() }
        }
        .frame(width: 560 * AppModel.shared.uiScale.rawValue, height: 470 * AppModel.shared.uiScale.rawValue)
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
                        if let url = chooseFile(["cia", "cxi", "app"], message: "Kies een ontsleutelde GBA VC-CIA") {
                            state.run { try GbaTemplate.importDonor(url) }
                        }
                    }
                    Spacer()
                    Button("Verwijder", role: .destructive) { state.run { try GbaTemplate.remove() } }
                        .disabled(!state.gbaInstalled)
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
                        if let url = chooseFile(["cia", "cxi", "app"], message: "Kies een ontsleutelde GBC VC-CIA") {
                            state.run { try GbVcTemplate.importDonor(url) }
                        }
                    }
                    Spacer()
                    Button("Verwijder", role: .destructive) { state.run { try GbVcTemplate.remove() } }
                        .disabled(!state.gbInstalled)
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
                Text("Standaard gebruikt de app het open 3D-model van YANBF. Met een CIA die je zelf hebt (je GBC-donor, of een eigen GBA-inject) krijg je het model van die titel; de app vervangt de afbeelding en de titel.")
            }

            if let message = state.message {
                Label(message, systemImage: state.messageIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                    .foregroundStyle(state.messageIsError ? .red : .green)
            }
        }
        .formStyle(.grouped)
        .font(F.body)
        .scaledControls()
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
                            state.ftpStatus = error ?? "Verbonden met ftpd."
                            state.checkingFtp = false
                        }
                    }
                    .disabled(!model.ftpConfigured || state.checkingFtp)
                    if state.checkingFtp { ProgressView().controlSize(.small) }
                    if let status = state.ftpStatus {
                        Label(status, systemImage: state.ftpOk ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(state.ftpOk ? .green : .red)
                            .lineLimit(2)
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
                        Text(model.sdCardRoot?.path ?? "Geen").foregroundStyle(model.sdCardMounted ? .primary : .secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Zoek") { model.sdCardRoot = SdCardAccess.detect().first ?? model.sdCardRoot }
                        Button("Kies…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.message = "Kies de root van je 3DS SD-kaart"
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
        .font(F.body)
        .scaledControls()
    }
}

private struct DsPane: View {
    @Bindable private var state = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Installeer bootstrap.cia met FBI.")
                    step(2, "Zet de DS Game Forwarder pack op de SD-kaart (knop hieronder, via ftpd of kaartlezer).")
                    step(3, "Zet elke .nds op het SD-pad dat je in de app invult, of laat de app hem uploaden.")
                }
                .padding(.vertical, 4)
                HStack {
                    Button("Zet Forwarder pack op SD") { state.installPack(AppModel.shared) }
                        .disabled(state.packBusy)
                    Button("Installeer bootstrap.cia (QR-code)") {
                        if let url = try? Tools.directory().appendingPathComponent("nds/bootstrap.cia") {
                            AppModel.shared.showQr([url], title: "bootstrap.cia")
                            NSApp.windows.first { $0.identifier?.rawValue == "main" || $0.title == "NSUI for Mac" }?
                                .makeKeyAndOrderFront(nil)
                        }
                    }
                    .buttonStyle(.glassProminent)
                    Button("Toon bootstrap.cia in Finder") {
                        if let url = try? Tools.directory().appendingPathComponent("nds/bootstrap.cia") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                    Link("DS Game Forwarder pack",
                         destination: URL(string: "https://github.com/RocketRobz/NTR_Forwarder/releases")!)
                }
                if let status = state.packStatus {
                    HStack {
                        if state.packBusy { ProgressView().controlSize(.small) }
                        Text(status).font(F.callout).foregroundStyle(state.packOk ? .green : .secondary).lineLimit(2)
                    }
                }
            } header: {
                Text("Eenmalige setup")
            } footer: {
                Text("DS-games draaien via nds-bootstrap in de DS-modus van de 3DS, op volle snelheid. Saves staan als .sav naast de ROM op de SD-kaart.")
            }
        }
        .formStyle(.grouped)
        .font(F.body)
        .scaledControls()
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(F.callout.weight(.bold))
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
                    if let url = chooseFile(["cia", "cxi", "app", "bin", "bnr"], message: "Kies een CIA met een 3D-banner") {
                        state.run {
                            _ = try BannerTemplate.importDonor(url, for: system)
                            await MainActor.run { BannerTemplates.reset() }
                        }
                    }
                }
            }
        } label: {
            Text(system.label)
            Text(imported ? "Eigen model geïmporteerd" : "Ingebouwd model (YANBF)")
        }
    }
}

private struct GeneralPane: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Weergavegrootte", selection: $model.uiScale) {
                    ForEach(UIScale.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Maakt tekst en knoppen groter, handig op scherpe schermen of op afstand. Ook via Weergave → Groter (⌘+) en Kleiner (⌘−).")
            }
        }
        .formStyle(.grouped)
        .font(F.body)
        .scaledControls()
    }
}
