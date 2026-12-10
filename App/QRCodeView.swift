import SwiftUI
import CoreImage.CIFilterBuiltins

/// Draws `text` as a QR code, for example the `otpauth` URI that an authenticator app or the push app scans.
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.image(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 220, height: 220)
                .padding(8)
                .background(Color.white)
        } else {
            Text("The QR code couldn't be drawn.")
                .font(.caption)
                .foregroundColor(.red)
        }
    }

    /// One context for every code. Creating a `CIContext` is expensive, and `body` runs again whenever the screen around
    /// the code changes, for example with each key typed in the field below it.
    private static let context = CIContext()

    private static func image(for text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        return context.createCGImage(output, from: output.extent)
    }
}
