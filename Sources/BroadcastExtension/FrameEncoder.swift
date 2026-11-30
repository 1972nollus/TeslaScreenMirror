import CoreImage
import CoreMedia
import Foundation
import ImageIO
import ReplayKit

final class FrameEncoder {
    private let queue = DispatchQueue(label: "TeslaScreenMirror.FrameEncoder", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let swapLandscapeOrientations: Bool
    private var busy = false

    init(swapLandscapeOrientations: Bool = false) {
        self.swapLandscapeOrientations = swapLandscapeOrientations
    }

    func encode(_ sampleBuffer: CMSampleBuffer, completion: @escaping (Data?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.busy else {
                completion(nil)
                return
            }
            self.busy = true
            defer { self.busy = false }

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                completion(nil)
                return
            }

            var image = CIImage(cvPixelBuffer: pixelBuffer)
            if let attachment = CMGetAttachment(
                sampleBuffer,
                key: RPVideoSampleOrientationKey as CFString,
                attachmentModeOut: nil
            ) as? NSNumber,
               var orientation = CGImagePropertyOrientation(rawValue: attachment.uint32Value) {
                if self.swapLandscapeOrientations {
                    switch orientation {
                    case .left: orientation = .right
                    case .right: orientation = .left
                    default: break
                    }
                }
                image = image.oriented(orientation)
            }

            let extent = image.extent
            let scale = min(1280.0 / extent.width, 720.0 / extent.height, 1.0)
            if scale < 1.0 {
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            let translated = image.transformed(by: CGAffineTransform(
                translationX: -image.extent.origin.x,
                y: -image.extent.origin.y
            ))

            let options: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(
                    rawValue: kCGImageDestinationLossyCompressionQuality as String
                ): 0.55
            ]
            let data = self.context.jpegRepresentation(
                of: translated,
                colorSpace: self.colorSpace,
                options: options
            )
            completion(data)
        }
    }
}
