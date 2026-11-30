import Combine
import CoreMedia
import Foundation
import ReplayKit

/// Foreground-only fallback for container-based installs that cannot register
/// the embedded Broadcast Upload Extension. This can capture this app, but iOS
/// does not allow it to capture the Home Screen or other apps.
final class InAppStreamController: ObservableObject {
    @Published private(set) var isStreaming = false
    @Published private(set) var status = "Niet actief"

    private let recorder = RPScreenRecorder.shared()
    private let encoder = FrameEncoder()
    private let audioEncoder = AudioEncoder()
    private var server: MJPEGServer?
    private var lastFrameTime = CMTime.invalid
    private let frameInterval = CMTime(value: 1, timescale: 12)

    func toggle() {
        isStreaming ? stop() : start()
    }

    func start() {
        guard !isStreaming else { return }
        guard recorder.isAvailable else {
            status = "ReplayKit in-app capture is niet beschikbaar."
            return
        }

        let server = MJPEGServer(port: 8080)
        do {
            try server.start(advertiseBonjour: false)
        } catch {
            status = "Server kon niet starten: \(error.localizedDescription)"
            return
        }

        self.server = server
        recorder.isMicrophoneEnabled = false
        status = "In-app capture starten…"

        recorder.startCapture(handler: { [weak self] sampleBuffer, sampleType, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async {
                    self.status = "Capturefout: \(error.localizedDescription)"
                }
                return
            }
            self.process(sampleBuffer, type: sampleType)
        }, completionHandler: { [weak self] error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let error {
                    self.server?.stop()
                    self.server = nil
                    self.isStreaming = false
                    self.status = "Start mislukt: \(error.localizedDescription)"
                } else {
                    self.isStreaming = true
                    self.status = "Actief – alleen deze app wordt gestreamd."
                }
            }
        })
    }

    func stop() {
        recorder.stopCapture { [weak self] error in
            guard let self else { return }
            self.server?.stop()
            self.server = nil
            self.lastFrameTime = .invalid
            DispatchQueue.main.async {
                self.isStreaming = false
                self.status = error.map { "Stopfout: \($0.localizedDescription)" } ?? "Niet actief"
            }
        }
    }

    private func process(_ sampleBuffer: CMSampleBuffer, type: RPSampleBufferType) {
        if type == .audioApp {
            if let packet = audioEncoder.encode(sampleBuffer) {
                server?.broadcast(audioPacket: packet)
            }
            return
        }
        guard type == .video else { return }

        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if lastFrameTime.isValid,
           CMTimeCompare(CMTimeSubtract(presentationTime, lastFrameTime), frameInterval) < 0 {
            return
        }
        lastFrameTime = presentationTime

        encoder.encode(sampleBuffer) { [weak self] data in
            guard let data else { return }
            self?.server?.broadcast(jpeg: data)
        }
    }
}
