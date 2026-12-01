import AVFoundation
import CoreMedia
import Foundation

/// Converts ReplayKit linear PCM into a small, self-describing mono Int16 packet.
/// Packet layout: "TSMA" + UInt32 LE sampleRate + UInt32 LE frameCount + Int16 LE samples.
final class AudioEncoder {
    func encode(_ sampleBuffer: CMSampleBuffer) -> Data? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM else {
            return nil
        }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        let channelCount = max(1, Int(description.mChannelsPerFrame))
        guard frameCount > 0 else { return nil }

        let list = AudioBufferList.allocate(maximumBuffers: channelCount)
        defer { free(list.unsafeMutablePointer) }
        var retainedBlockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: list.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: channelCount),
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &retainedBlockBuffer
        )
        guard status == noErr else { return nil }
        defer { withExtendedLifetime(retainedBlockBuffer) {} }

        let nonInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let isFloat = description.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isSignedInteger = description.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
        var mono = [Int16](repeating: 0, count: frameCount)

        if isFloat && description.mBitsPerChannel == 32 {
            for frame in 0..<frameCount {
                var sum: Float = 0
                for channel in 0..<channelCount {
                    let bufferIndex = nonInterleaved ? channel : 0
                    guard bufferIndex < list.count,
                          let data = list[bufferIndex].mData else { return nil }
                    let values = data.assumingMemoryBound(to: Float.self)
                    sum += values[nonInterleaved ? frame : frame * channelCount + channel]
                }
                let normalized = max(-1, min(1, sum / Float(channelCount)))
                mono[frame] = Int16(normalized * Float(Int16.max))
            }
        } else if isSignedInteger && description.mBitsPerChannel == 16 {
            for frame in 0..<frameCount {
                var sum = 0
                for channel in 0..<channelCount {
                    let bufferIndex = nonInterleaved ? channel : 0
                    guard bufferIndex < list.count,
                          let data = list[bufferIndex].mData else { return nil }
                    let values = data.assumingMemoryBound(to: Int16.self)
                    sum += Int(values[nonInterleaved ? frame : frame * channelCount + channel])
                }
                mono[frame] = Int16(clamping: sum / channelCount)
            }
        } else {
            return nil
        }

        var packet = Data("TSMA".utf8)
        var sampleRate = UInt32(description.mSampleRate.rounded()).littleEndian
        var samples = UInt32(frameCount).littleEndian
        withUnsafeBytes(of: &sampleRate) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &samples) { packet.append(contentsOf: $0) }
        mono.withUnsafeBytes { packet.append(contentsOf: $0) }
        return packet
    }
}

