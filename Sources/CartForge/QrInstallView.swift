import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import InjectorCore
import SwiftUI

/// FBI's "Scan QR Code" route: the Mac serves the CIA and shows its link as a QR code.
@MainActor
@Observable
final class QrInstall {
    var image: NSImage?
    var text = ""
    var error: String?
    private var session: FbiQrSession?

    func start(files: [URL], host: String) {
        Task {
            do {
                let session = try FbiQrSession(files: files)
                self.session = session
                text = try await session.start(reaching: host)
                image = Self.qr(text)
                // A QR code holds about 2 KB: too many links do not fit, and the sheet would spin forever.
                if image == nil {
                    self.error = String(localized: "Te veel games voor één QR-code. Kies minder games, of installeer via FBI → Remote Install → Receive URLs over the network.")
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func stop() {
        session?.stop()
        session = nil
    }

    private static func qr(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: output.extent.width, height: output.extent.height))
    }
}

struct QrInstallSheet: View {
    let state: QrInstall
    let title: String
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Installeer \(title) met FBI").font(.title2.weight(.semibold))
            Group {
                if let image = state.image {
                    Image(nsImage: image).interpolation(.none).resizable().frame(width: 280, height: 280)
                        .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
                } else if let error = state.error {
                    Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                } else {
                    ProgressView()
                }
            }
            .frame(minHeight: 300)
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Open op je 3DS: FBI → Remote Install → Scan QR Code.")
                Text("2. Richt de camera op deze code en bevestig met A.")
                Text("3. Laat dit venster open tot FBI klaar is met installeren.")
            }
            .font(.callout)
            Text(state.text).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Button("Klaar", action: close).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
        }
        .padding(28)
        .frame(width: 440)
    }
}
