import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Hardware-accelerated H.264 Annex-B → `CVPixelBuffer` / `CMSampleBuffer` decoder using Apple VideoToolbox.
/// Works natively on Intel `x86_64` (QuickSync) and Apple Silicon with zero FFmpeg dependencies.
public final class H264VideoDecoder: @unchecked Sendable {
    public typealias DecodedFrameHandler = @Sendable (CMSampleBuffer, Int, Int) -> Void

    private let lock = NSLock()
    private var sps: Data?
    private var pps: Data?
    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var onDecodedFrame: DecodedFrameHandler?

    public init() {}

    deinit {
        invalidate()
    }

    public func setFrameHandler(_ handler: DecodedFrameHandler?) {
        lock.withLock { onDecodedFrame = handler }
    }

    public func invalidate() {
        lock.withLock {
            if let session = decompressionSession {
                VTDecompressionSessionWaitForAsynchronousFrames(session)
                VTDecompressionSessionInvalidate(session)
            }
            decompressionSession = nil
            formatDescription = nil
            sps = nil
            pps = nil
        }
    }

    /// Feeds one Annex-B H.264 frame (containing codec config SPS/PPS and/or slice NAL units).
    public func decode(annexBData: Data, ptsUs: Int64) {
        let nalUnits = H264AnnexBParser.extractNALUnits(from: annexBData)
        guard !nalUnits.isEmpty else { return }

        var videoSlices: [Data] = []
        var configUpdated = false

        for nal in nalUnits {
            guard let nalType = H264AnnexBParser.nalUnitType(of: nal) else { continue }
            switch nalType {
            case 7: // SPS
                if lock.withLock({ sps != nal }) {
                    lock.withLock { sps = nal }
                    configUpdated = true
                }
            case 8: // PPS
                if lock.withLock({ pps != nal }) {
                    lock.withLock { pps = nal }
                    configUpdated = true
                }
            case 1, 5: // Non-IDR or IDR video slice
                videoSlices.append(nal)
            default:
                break
            }
        }

        if configUpdated {
            recreateSessionIfReady()
        }

        guard !videoSlices.isEmpty else { return }
        decodeVideoSlices(videoSlices, ptsUs: ptsUs)
    }

    private func recreateSessionIfReady() {
        let pair: (Data, Data)? = lock.withLock {
            guard let sps, let pps else { return nil }
            return (sps, pps)
        }
        guard let (spsData, ppsData) = pair else { return }

        var newFormatDesc: CMVideoFormatDescription?
        let status: OSStatus = spsData.withUnsafeBytes { spsRaw in
            ppsData.withUnsafeBytes { ppsRaw in
                guard let spsPtr = spsRaw.bindMemory(to: UInt8.self).baseAddress,
                      let ppsPtr = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
                    return kCMFormatDescriptionError_InvalidParameter
                }
                let pointers: [UnsafePointer<UInt8>] = [spsPtr, ppsPtr]
                let sizes: [Int] = [spsData.count, ppsData.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &newFormatDesc
                )
            }
        }

        guard status == noErr, let formatDesc = newFormatDesc else {
            NexLinkLogger.transport.error("Failed to create H.264 CMVideoFormatDescription (status \(status)).")
            return
        }

        let destinationAttributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]

        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: nil,
            imageBufferAttributes: destinationAttributes as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &newSession
        )

        guard createStatus == noErr, let session = newSession else {
            NexLinkLogger.transport.error("Failed to create VTDecompressionSession (status \(createStatus)).")
            return
        }

        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)

        lock.withLock {
            if let old = decompressionSession {
                VTDecompressionSessionInvalidate(old)
            }
            formatDescription = formatDesc
            decompressionSession = session
        }
    }

    private func decodeVideoSlices(_ slices: [Data], ptsUs: Int64) {
        let (session, formatDesc): (VTDecompressionSession?, CMVideoFormatDescription?) = lock.withLock {
            (decompressionSession, formatDescription)
        }
        guard let session, let formatDesc else { return }

        // Convert Annex-B NAL units into 4-byte big-endian length-prefixed AVCC buffer.
        var avccData = Data()
        for nal in slices {
            var lengthBE = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &lengthBE) { avccData.append(contentsOf: $0) }
            avccData.append(nal)
        }

        var blockBuffer: CMBlockBuffer?
        let blockLength = avccData.count
        let createBlockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: blockLength,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: blockLength,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createBlockStatus == noErr, let blockBuffer else { return }

        let replaceStatus = avccData.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: blockLength
            )
        }
        guard replaceStatus == noErr else { return }

        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: ptsUs, timescale: 1_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = blockLength
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return }

        var flagsOut: VTDecodeInfoFlags = []
        VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression],
            infoFlagsOut: &flagsOut
        ) { [weak self] status, _, imageBuffer, pts, _ in
            guard status == noErr, let imageBuffer, let self else { return }
            self.emitDecodedPixelBuffer(imageBuffer, pts: pts)
        }
    }

    private func emitDecodedPixelBuffer(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let handler = lock.withLock { onDecodedFrame }
        guard let handler else { return }

        var videoInfo: CMVideoFormatDescription?
        let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &videoInfo
        )
        guard descStatus == noErr, let videoInfo else { return }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var outSample: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: videoInfo,
            sampleTiming: &timing,
            sampleBufferOut: &outSample
        )
        guard sampleStatus == noErr, let outSample else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(outSample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        handler(outSample, width, height)
    }
}
