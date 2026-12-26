import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Vision

enum QRReader {
    static func read(_ handler: VNImageRequestHandler) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? handler.perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }

    static func read(imageData: Data) -> [String] {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return read(VNImageRequestHandler(cgImage: image))
    }
}
