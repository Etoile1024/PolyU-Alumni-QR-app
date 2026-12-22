import SwiftUI
import CoreImage.CIFilterBuiltins

struct PassImage: View {
    let value: String

    static func image(_ value: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let quietZone = code.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: .white).cropped(to: quietZone)
        let output = code.composited(over: white)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: quietZone)
    }

    var body: some View {
        if let image = Self.image(value) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("Campus access QR code")
                .privacySensitive()
        } else {
            Text("Refresh code")
        }
    }
}

enum Ink {
    static let navy = Color(red: 0.09, green: 0.12, blue: 0.22)
    static let mint = Color(red: 0.79, green: 0.94, blue: 0.87)
}
