import CoreMedia
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let server = MJPEGServer(port: 8080)
    private let encoder = FrameEncoder()
    private var lastFrameTime = CMTime.invalid
    private let frameInterval = CMTime(value: 1, timescale: 12)

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        do {
            try server.start()
        } catch {
            finishBroadcastWithError(error)
        }
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {}

    override func broadcastFinished() {
        server.stop()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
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

