#if os(tvOS)
import SwiftUI
import CoreImage.CIFilterBuiltins

struct TVDrivePreview: View {
    let preview: DrivePreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 120) {
            VStack(alignment: .leading, spacing: 36) {
                Text("Google Drive").font(.headline).foregroundStyle(.secondary)
                Text(preview.title).font(.title.bold()).lineLimit(3)
                Text("Адскануйце QR-код камерай iPhone і адкрыйце відэа ў Google Drive.")
                Text("Каб глядзець на Apple TV, выберыце AirPlay або паўтор экрана на iPhone.")
                    .foregroundStyle(.secondary)
                Button("Назад") { dismiss() }.buttonBorderShape(.capsule)
            }.frame(maxWidth: 810, alignment: .leading)
            if let image = code {
                Image(decorative: image, scale: 1)
                    .interpolation(.none).resizable().scaledToFit()
                    .frame(width: 480, height: 480)
                    .padding(64).background(.white, in: .rect(cornerRadius: 44))
                    .accessibilityLabel("QR-код Google Drive")
                    .accessibilityIdentifier("drive-qr")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.appBackground.ignoresSafeArea())
        .onExitCommand { dismiss() }
    }

    private var code: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(preview.url.absoluteString.utf8)
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
#endif
