import AVFoundation
import CoreMedia
import Foundation

/// Converts ReplayKit linear PCM into a self-describing mono Int16 packet.
final class AudioEncoder {
    struct Packet {
        let data: Data
        let containsSound: Bool
    }

    private enum SampleFormat {
        case int16, int32, float32

        init?(_ description: AudioStreamBasicDescription) {
            let flags = description.mFormatFlags
            let isFloat = flags & kAudioFormatFlagIsFloat != 0
            let isSigned = flags & kAudioFormatFlagIsSignedInteger != 0
            switch (description.mBitsPerChannel, isFloat, isSigned) {
            case (32, true, _): self = .float32
            case (32, false, true): self = .int32
            case (16, false, true): self = .int16
            default: return nil
            }
        }

        var byteCount: Int { self == .int16 ? 2 : 4 }

        func read(from buffer: UnsafeRawPointer, at offset: Int, bigEndian: Bool) -> Float {
            switch self {
            case .int16:
                let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
                let bits = bigEndian ? UInt16(bigEndian: raw) : UInt16(littleEndian: raw)
                return Float(Int16(bitPattern: bits)) / 32_768
            case .int32, .float32:
                let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                let bits = bigEndian ? UInt32(bigEndian: raw) : UInt32(littleEndian: raw)
                if self == .float32 {
                    let sample = Float(bitPattern: bits)
                    return sample.isFinite ? sample : 0
                }
                return Float(Int32(bitPattern: bits)) / 2_147_483_648
            }
        }
    }

    func encode(_ sampleBuffer: CMSampleBuffer) -> Packet? {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let format = SampleFormat(description) else { return nil }

        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        let channelCount = Int(description.mChannelsPerFrame)
        let bytesPerFrame = Int(description.mBytesPerFrame)
        let rate = description.mSampleRate.rounded()
        let planar = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let bigEndian = description.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
        guard (1...262_144).contains(frameCount),
              (1...32).contains(channelCount),
              (8_000...192_000).contains(rate),
              bytesPerFrame == format.byteCount * (planar ? 1 : channelCount) else { return nil }

        let bufferSize = frameCount * bytesPerFrame

        func encodeBuffers(_ buffers: [UnsafeRawPointer]) -> Packet {
            var samples = [Int16](repeating: 0, count: frameCount)
            var containsSound = false
            for frame in 0..<frameCount {
                let frameOffset = frame * bytesPerFrame
                var sum: Float = 0
                for channel in 0..<channelCount {
                    let buffer = buffers[planar ? channel : 0]
                    let offset = frameOffset + (planar ? 0 : channel * format.byteCount)
                    let sample = format.read(from: buffer, at: offset, bigEndian: bigEndian)
                    sum += min(1, max(-1, sample))
                }
                let mixedSample = Int16(clamping: Int(sum / Float(channelCount) * 32_768))
                containsSound = containsSound || mixedSample != 0
                samples[frame] = mixedSample.littleEndian
            }

            var packet = Data("TSMA".utf8)
            var sampleRate = UInt32(rate).littleEndian
            var count = UInt32(frameCount).littleEndian
            withUnsafeBytes(of: &sampleRate) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &count) { packet.append(contentsOf: $0) }
            samples.withUnsafeBytes { packet.append(contentsOf: $0) }
            return Packet(data: packet, containsSound: containsSound)
        }

        // ReplayKit's interleaved app audio is commonly stored in a CMBlockBuffer.
        if !planar, let block = CMSampleBufferGetDataBuffer(sampleBuffer),
           CMBlockBufferGetDataLength(block) >= bufferSize {
            var samples = Data(count: bufferSize)
            let copied = samples.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bufferSize, destination: bytes.baseAddress!)
            }
            if copied == noErr {
                return samples.withUnsafeBytes { encodeBuffers([$0.baseAddress!]) }
            }
        }

        let bufferCount = planar ? channelCount : 1
        let list = AudioBufferList.allocate(maximumBuffers: bufferCount)
        defer { free(list.unsafeMutablePointer) }
        var retainedBlockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: list.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: bufferCount),
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: UInt32(kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment),
            blockBufferOut: &retainedBlockBuffer
        )
        guard status == noErr, list.count == bufferCount else { return nil }
        return withExtendedLifetime(retainedBlockBuffer) {
            var buffers: [UnsafeRawPointer] = []
            for buffer in list {
                guard let data = buffer.mData, Int(buffer.mDataByteSize) >= bufferSize else { return nil }
                buffers.append(UnsafeRawPointer(data))
            }
            return encodeBuffers(buffers)
        }
    }
}
