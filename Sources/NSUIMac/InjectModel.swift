import AppKit
import InjectorCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class InjectModel {
    static let shared = InjectModel()

    var rom: RomInfo?
    var shortTitle = ""
    var longTitle = ""
    var publisher = ""
    var uniqueIdText = ""
    var iconImage: URL? { didSet { refreshPreviews() } }
    var bannerImage: URL? { didSet { refreshPreviews() } }
    var gbaSave: GbaSaveType?  // nil = auto
    var detectedSave: GbaSaveType?
    var gbaScreen: GbaScreen = .vc
    var gbaGhosting: GbaGhosting = .default
    var ndsSdPath = ""
    var outputFolder: URL = InjectModel.defaultOutputFolder

    var iconPreview: NSImage?
    var bannerPreview: NSImage?
    var log: [String] = []
    var isBuilding = false
    var dropTargeted = false
    var lastOutput: URL?
    var errorMessage: String?

    static var defaultOutputFolder: URL {
        if let saved = UserDefaults.standard.url(forKey: "outputFolder") { return saved }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    var uniqueId: UInt32? {
        let text = uniqueIdText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "0x", with: "")
        guard let rom, let value = UInt32(text, radix: 16),
              BuildJob.validUniqueIdRange(for: rom.system).contains(value) else { return nil }
        return value
    }

    var uniqueIdRangeText: String {
        guard let rom else { return "" }
        let range = BuildJob.validUniqueIdRange(for: rom.system)
        return String(format: "0x%05X – 0x%05X", range.lowerBound, range.upperBound)
    }

    var outputURL: URL {
        outputFolder.appendingPathComponent(Builder.outputName(for: shortTitle.isEmpty ? "game" : shortTitle))
    }

    /// Why the build button is disabled, if it is.
    var blocker: String? {
        guard let rom else { return "Kies eerst een ROM." }
        if uniqueId == nil { return "Unique ID moet hexadecimaal zijn, binnen \(uniqueIdRangeText)." }
        if shortTitle.trimmingCharacters(in: .whitespaces).isEmpty { return "Vul een titel in." }
        switch rom.system {
        case .gb where !GbVcTemplate.isInstalled():
            return "Importeer eerst een GB/GBC-donor in Instellingen."
        case .nds where !ndsSdPath.hasPrefix("sd:/"):
            return "Het SD-pad moet beginnen met sd:/."
        default:
            return nil
        }
    }

    func load(_ url: URL) {
        errorMessage = nil
        do {
            let info = try RomInfo.read(url)
            rom = info
            shortTitle = info.titleLines[0]
            longTitle = info.titleLines[1]
            publisher = info.titleLines[2]
            uniqueIdText = String(format: "%05X", BuildJob.defaultUniqueId(for: info))
            iconImage = nil
            bannerImage = nil
            gbaSave = nil
            detectedSave = nil
            ndsSdPath = info.system == .nds ? "sd:/roms/nds/\(url.lastPathComponent)" : ""
            lastOutput = nil
            log = []
            if info.system == .gba {
                Task.detached {
                    let detected = (try? Data(contentsOf: url)).map { GbaSaveType.detect(Array($0)) }
                    await MainActor.run { self.detectedSave = detected }
                }
            }
            refreshPreviews()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshPreviews() {
        guard let rom else {
            iconPreview = nil
            bannerPreview = nil
            return
        }
        let title = shortTitle.isEmpty ? rom.internalTitle : shortTitle
        do {
            let icon: CGImage
            if let iconImage {
                icon = try Art.icon(from: Art.loadImage(iconImage))
            } else if rom.system == .nds, let pixels = try? NdsRom.icon(rom.url) {
                icon = try Art.icon(fromNdsRgba: pixels)
            } else {
                icon = try Art.generatedIcon(title: title, system: rom.system)
            }
            let banner = try bannerImage.map { try Art.banner(from: Art.loadImage($0)) }
                ?? Art.generatedBanner(title: title, system: rom.system, icon: icon)
            iconPreview = NSImage(cgImage: icon, size: NSSize(width: icon.width, height: icon.height))
            bannerPreview = NSImage(cgImage: banner, size: NSSize(width: banner.width, height: banner.height))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func build() {
        guard let rom, let uniqueId, blocker == nil else { return }
        var job = BuildJob(rom: rom, output: outputURL)
        job.titleLines = [shortTitle, longTitle.isEmpty ? shortTitle : longTitle, publisher]
        job.uniqueId = uniqueId
        job.iconImage = iconImage
        job.bannerImage = bannerImage
        job.gbaSaveType = gbaSave
        job.gbaScreen = gbaScreen
        job.gbaGhosting = gbaGhosting
        job.ndsSdPath = ndsSdPath
        isBuilding = true
        errorMessage = nil
        lastOutput = nil
        log = []
        Task {
            do {
                let url = try await Builder.build(job) { line in
                    Task { @MainActor in self.log.append(line) }
                }
                lastOutput = url
            } catch {
                errorMessage = error.localizedDescription
                log.append("Fout: \(error.localizedDescription)")
            }
            isBuilding = false
        }
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let url = panel.url {
            outputFolder = url
            UserDefaults.standard.set(url, forKey: "outputFolder")
        }
    }
}

/// Opens a file panel for the given extensions.
@MainActor
func chooseFile(_ extensions: [String], message: String) -> URL? {
    let panel = NSOpenPanel()
    panel.message = message
    panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
    panel.allowsOtherFileTypes = true
    return panel.runModal() == .OK ? panel.url : nil
}
