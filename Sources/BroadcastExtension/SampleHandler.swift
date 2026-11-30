import CoreMedia
import Foundation
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let server = MJPEGServer(port: 8080)
    private let encoder = FrameEncoder(swapLandscapeOrientations: true)
    private let audioEncoder = AudioEncoder()
    private var lastFrameTime = CMTime.invalid
    private let frameInterval = CMTime(value: 1, timescale: 12)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        do {
            try server.start { [weak self] error in
                self?.finishAfterServerFailure(error)
            }
        } catch {
            finishAfterServerFailure(error)
        }
    }

    private func finishAfterServerFailure(_ error: Error) {
        finishBroadcastWithError(NSError(
            domain: "TeslaScreenMirror.BroadcastServer",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: "De spiegelserver kon poort 8080 niet openen. \(error.localizedDescription)",
                NSUnderlyingErrorKey: error
            ]
        ))
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {}

    override func broadcastFinished() {
        server.stop()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        if sampleBufferType == .audioApp {
            if let packet = audioEncoder.encode(sampleBuffer) {
                server.broadcast(audioPacket: packet)
            }
            return
        }
        guard sampleBufferType == .video else { return }

        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if lastFrameTime.isValid,
           CMTimeCompare(CMTimeSubtract(presentationTime, lastFrameTime), frameInterval) < 0 {
            return
        }
        lastFrameTime = presentationTime

        encoder.encode(sampleBuffer) { [weak self] data in
            guard let data else { return }
            self?.server.broadcast(jpeg: data)
        }
    }
}
