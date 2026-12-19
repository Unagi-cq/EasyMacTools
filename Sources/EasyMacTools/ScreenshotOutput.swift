import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PinBudget {
    static func accepts(count: Int, used: Int, adding: Int) -> Bool {
        count < 12 && adding <= 256 * 1_048_576 - used
    }
}

enum ScreenshotPNG {
    private static let queue = DispatchQueue(label: "EasyMacTools.png", qos: .userInitiated)

    static func write(_ image: CGImage, to url: URL?, completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            let result = Result<Data, Error> {
                let data = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
                let png = data as Data
                if let url { try png.write(to: url, options: .atomic) }
                return png
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
