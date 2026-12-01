import AVFoundation
import CoreMedia
import Foundation

@main
struct AudioEncoderSmoke {
    static func main() {
        let header: [UInt8] = [0x54, 0x53, 0x4D, 0x41, 0x44, 0xAC, 0, 0, 2, 0, 0, 0]
        let expected = Data(header + [0xE0, 0x2E, 0x90, 0xE8])  // 12,000 and -6,000
        let bigEndian = encode([0x2E, 0xE0, 0x2E, 0xE0, 0xE8, 0x90, 0xE8, 0x90], bigEndian: true)
        let littleEndian = encode([0xE0, 0x2E, 0xE0, 0x2E, 0x90, 0xE8, 0x90, 0xE8], bigEndian: false)
        let silence = encode([UInt8](repeating: 0, count: 8), bigEndian: true)
        precondition(bigEndian.data == expected && bigEndian.containsSound)
        precondition(littleEndian.data == expected && littleEndian.containsSound)
        precondition(silence.data == Data(header + [0, 0, 0, 0]) && !silence.containsSound)
        print("Big-endian and little-endian stereo PCM and silence verified.")
    }

    private static func encode(_ bytes: [UInt8], bigEndian: Bool) -> AudioEncoder.Packet {
        var stream = AudioStreamBasicDescription(
            mSampleRate: 44_100,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
                | (bigEndian ? kAudioFormatFlagIsBigEndian : 0),
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        precondition(CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &stream,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &format
        ) == noErr)
        var block: CMBlockBuffer?
        precondition(CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: bytes.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: bytes.count,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        ) == noErr)
        bytes.withUnsafeBytes { source in
            precondition(CMBlockBufferReplaceDataBytes(
                with: source.baseAddress!,
                blockBuffer: block!,
                offsetIntoDestination: 0,
                dataLength: source.count
            ) == noErr)
        }
        var sample: CMSampleBuffer?
        precondition(CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block!,
            formatDescription: format!,
            sampleCount: 2,
            presentationTimeStamp: .zero,
            packetDescriptions: nil,
            sampleBufferOut: &sample
        ) == noErr)
        guard let packet = AudioEncoder().encode(sample!) else {
            fatalError("The encoder rejected supported PCM input.")
        }
        return packet
    }
}
