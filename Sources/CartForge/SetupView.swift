import AppKit
import InjectorCore
import SwiftUI

/// What CartForge needs before games work on the 3DS, per system, with the status the app can see
/// and a button for each step. Opened from Help and from the empty window; a window, not a sheet,
/// so it can stay open while you work on the 3DS.
struct SetupWindow: View {
    @Bindable var model: AppModel
    @Bindable private var settings = SettingsModel.shared
    @Environment(\.openSettings) private var openSettings

    private func open(_ tab: SettingsTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: SettingsTab.storageKey)
        openSettings()
    }

    var body: some View {
        Form {
            Section("Game Boy Advance") {
                SetupRow(state: .done, title: String(localized: "Niets nodig"),
                         detail: String(localized: "De template wordt bij de eerste build gedownload."))
            }

            Section {
                SetupRow(state: settings.gbInstalled ? .done : .needed,
                         title: String(localized: "GB/GBC-donor"),
                         detail: settings.gbInstalled ? String(localized: "Geïmporteerd.")
                             : String(localized: "Een Game Boy Color Virtual Console-game die je bezit, geëxporteerd met GodMode9 (Title manager → de game → Build CIA (standard)).")) {
                    Button(settings.gbInstalled ? String(localized: "Vervang…") : String(localized: "Importeer donor…")) {
                        if let url = chooseFile(["cia", "cxi", "app"], message: String(localized: "Kies een ontsleutelde GBC VC-CIA")) {
                            settings.run { try GbVcTemplate.importDonor(url) }
                        }
                    }
                }
            } header: {
                Text("Game Boy / Game Boy Color")
            }

            Section {
                SetupRow(state: model.bootstrapInstalled ? .done : .needed,
                         title: String(localized: "bootstrap.cia op je 3DS"),
                         detail: String(localized: "Installeer hem één keer met FBI. De app kan dit niet zelf zien (het staat in het interne geheugen), dus vink het aan als het gelukt is.")) {
                    HStack {
                        Button("Installeer…") { settings.installBootstrap(model) }
                            .disabled(settings.packBusy)
                        Toggle("Geïnstalleerd", isOn: $model.bootstrapInstalled)
                            .toggleStyle(.checkbox)
                    }
                }
                SetupRow(state: model.dsPackCheck ?? (model.dsPackOnCard ? .done : .unknown),
                         title: String(localized: "DS Game Forwarder pack op de SD-kaart"),
                         detail: packDetail) {
                    HStack {
                        Button("Controleer") { model.checkSetup() }
                            .disabled(model.sdAccess == nil || model.checkingSetup)
                        Button("Zet op SD") { settings.installPack(model) }
                            .disabled(model.sdAccess == nil || settings.packBusy)
                    }
                }
                if let status = settings.packStatus {
                    HStack {
                        if settings.packBusy { ProgressView().controlSize(.small) }
                        Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            } header: {
                Text("Nintendo DS")
            } footer: {
                Text("Daarna per game: de .nds op zijn SD-pad, met ROM op SD of automatisch na het bouwen.")
            }

            Section {
                SetupRow(state: routeState, title: String(localized: "Na het bouwen"),
                         detail: model.afterBuildSummary ?? String(localized: "Niets: de CIA blijft op je Mac. Kies in Instellingen hoe hij naar je 3DS gaat (FBI, QR-code, ftpd of SD-kaart).")) {
                    Button("Open Instellingen") { open(.connection) }
                }
            } header: {
                Text("Naar je 3DS")
            } footer: {
                if let checked = model.setupCheckedAt {
                    Text("Laatst gecontroleerd: \(checked.formatted(date: .omitted, time: .shortened))")
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 520)
        .onAppear {
            settings.refresh()
            if model.sdAccess != nil { model.checkSetup() }
        }
    }

    private var packDetail: String {
        if model.sdAccess == nil {
            return String(localized: "Start ftpd op je 3DS of koppel de SD-kaart, dan kan de app kijken of hij er staat.")
        }
        switch model.dsPackCheck {
        case .done: return String(localized: "Staat in /_nds/ op de kaart.")
        case .needed: return String(localized: "Niet gevonden in /_nds/.")
        default: return String(localized: "Kon de kaart niet lezen; probeer Controleer opnieuw.")
        }
    }

    private var routeState: SetupState {
        switch model.afterBuild {
        case .nothing: .needed
        case .qr: .done
        case .ftp, .fbi: model.ftpConfigured ? .done : .needed
        case .sdCard: model.sdCardMounted ? .done : .unknown
        }
    }
}

/// One setup step: a status icon, what it is, and what to do about it.
struct SetupRow<Actions: View>: View {
    let state: SetupState
    let title: String
    let detail: String
    @ViewBuilder var actions: () -> Actions

    init(state: SetupState, title: String, detail: String, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.state = state
        self.title = title
        self.detail = detail
        self.actions = actions
    }

    var body: some View {
        LabeledContent {
            actions()
        } label: {
            Label {
                Text(title)
                Text(detail)
            } icon: {
                SetupStateIcon(state: state)
            }
        }
    }
}

struct SetupStateIcon: View {
    let state: SetupState

    var body: some View {
        switch state {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Klaar")
        case .needed:
            Image(systemName: "circle.dashed").foregroundStyle(.orange).accessibilityLabel("Nog te doen")
        case .unknown:
            Image(systemName: "questionmark.circle").foregroundStyle(.secondary).accessibilityLabel("Onbekend")
        }
    }
}

/// The Help menu item and the buttons that open the setup window.
struct OpenSetupButton: View {
    var title = String(localized: "CartForge instellen…")
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) { openWindow(id: "setup") }
    }
}
