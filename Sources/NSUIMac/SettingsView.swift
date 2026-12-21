import AppKit
import InjectorCore
import SwiftUI

/// Settings screen state. SwiftUI's @State is a macro that needs Xcode's plugin, so plain
/// @Observable state keeps the app buildable with only the Command Line Tools.
@MainActor
@Observable
final class SettingsModel {
    static let shared = SettingsModel()
    var gbaInstalled = GbaTemplate.isInstalled()
    var gbInstalled = GbVcTemplate.isInstalled()
    var busy = false
    var message: String?
    var messageIsError = false
}

struct SettingsView: View {
    @Bindable private var state = SettingsModel.shared

    var body: some View {
        Form {
            Section {
                status(state.gbaInstalled)
                HStack {
                    Button("Downloaden") { run { try await GbaTemplate.download() } }
                    Button("Importeer donor…") {
                        if let url = chooseFile(["cia", "cxi", "app"], message: "Kies een ontsleutelde GBA VC-CIA") {
                            run { try GbaTemplate.importDonor(url) }
                        }
                    }
                    Button("Verwijder", role: .destructive) { run { try GbaTemplate.remove() } }
                        .disabled(!state.gbaInstalled)
                }
                Text("GBA-titels draaien in AGB_FIRM en hebben geen emulator nodig, alleen een kleine template (exheader, logo, lege RomFS). Downloaden haalt de vastgepinde kopie van vcoven op en controleert de SHA-256.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("GBA-template")
            }

            Section {
                status(state.gbInstalled)
                HStack {
                    Button("Importeer donor…") {
                        if let url = chooseFile(["cia", "cxi", "app"], message: "Kies een ontsleutelde GBC VC-CIA") {
                            run { try GbVcTemplate.importDonor(url) }
                        }
                    }
                    Button("Verwijder", role: .destructive) { run { try GbVcTemplate.remove() } }
                        .disabled(!state.gbInstalled)
                }
                Text("Gebruik een Game Boy Color Virtual Console-game die je bezit. Exporteer hem op je 3DS met GodMode9: Title manager → de game → Build CIA (standard). De emulator daaruit speelt ook Game Boy-games.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("GB/GBC-donor")
            }

            Section {
                Text("""
                Eenmalig op je 3DS/SD-kaart:
                1. Installeer bootstrap.cia (YANBF) met FBI.
                2. Pak de DS Game Forwarder pack van RocketRobz uit op de root van je SD-kaart.
                3. Zet de .nds-ROM op het pad dat je in de app invult.
                """)
                .font(.callout)
                HStack {
                    Button("Toon bootstrap.cia in Finder") {
                        if let url = try? Tools.directory().appendingPathComponent("nds/bootstrap.cia") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                    Link("DS Game Forwarder pack", destination: URL(string: "https://github.com/RocketRobz/NTR_Forwarder/releases")!)
                }
            } header: {
                Text("Nintendo DS-forwarders")
            }

            if let message = state.message {
                Text(message).foregroundStyle(state.messageIsError ? .red : .green).font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .disabled(state.busy)
    }

    private func status(_ installed: Bool) -> some View {
        Label(installed ? "Geïnstalleerd" : "Niet geïnstalleerd",
              systemImage: installed ? "checkmark.circle.fill" : "xmark.circle")
            .foregroundStyle(installed ? .green : .secondary)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        state.busy = true
        state.message = nil
        Task {
            do {
                try await action()
                state.message = "Gelukt."
                state.messageIsError = false
            } catch {
                state.message = error.localizedDescription
                state.messageIsError = true
            }
            state.gbaInstalled = GbaTemplate.isInstalled()
            state.gbInstalled = GbVcTemplate.isInstalled()
            state.busy = false
        }
    }
}
