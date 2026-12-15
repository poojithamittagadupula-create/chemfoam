import Foundation
import VideoToolbox
import CoreMedia

/// Converts a capture timestamp on the host clock (what ScreenCaptureKit uses) to wall-clock
/// microseconds since 1970, so viewers can measure true capture → display latency.
func wallClockMicros(forHostTime pts: CMTime) -> UInt64 {
    let now = Date().timeIntervalSince1970
    guard pts.isValid else { return UInt64(now * 1_000_000) }
    let age = CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), pts))
    return UInt64((now - max(0, age)) * 1_000_000)
}

/// Hardware H.264 encoder (VideoToolbox) producing Annex B access units for WebCodecs in the browser.
/// All encode calls must come from a single serial queue (the capture queue).
final class H264Encoder {
    /// (annexBData, isKeyframe, timestampMicros)
    var onEncoded: ((Data, Bool, UInt64) -> Void)?

    private var session: VTCompressionSession?
    private var width: Int32 = 0
    private var height: Int32 = 0
    private let lock = NSLock()
    private var forceKeyframe = true
    private var bitrate: Int = 6_000_000
    private var bitrateDirty = false

    func requestKeyframe() {
        lock.lock(); forceKeyframe = true; lock.unlock()
    }

    func setBitrate(_ bps: Int) {
        lock.lock(); bitrate = max(500_000, min(bps, 20_000_000)); bitrateDirty = true; lock.unlock()
    }

    private func createSession(width: Int32, height: Int32) -> Bool {
        invalidate()
        var newSession: VTCompressionSession?

        // Prefer Apple's low-latency rate control (designed for real-time screen sharing / video calls)
        let lowLatencySpec = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: kCFBooleanTrue] as CFDictionary
        var status = VTCompressionSessionCreate(allocator: nil, width: width, height: height, codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: lowLatencySpec, imageBufferAttributes: nil,
                                                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &newSession)
        var lowLatency = true
        if status != noErr {
            lowLatency = false
            status = VTCompressionSessionCreate(allocator: nil, width: width, height: height, codecType: kCMVideoCodecType_H264,
                                                encoderSpecification: nil, imageBufferAttributes: nil,
                                                compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
                                                compressionSessionOut: &newSession)
        }
        guard status == noErr, let s = newSession else {
            print("❌ [H264] Could not create encoder session (status \(status))")
            return false
        }

        lock.lock(); let bps = bitrate; bitrateDirty = false; lock.unlock()

        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        if VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_ConstrainedHigh_AutoLevel) != noErr {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bps as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 60 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: 600 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 10 as CFNumber)
        // Emit every frame the moment it is encoded (no look-ahead / internal frame queue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxFrameDelayCount, value: 0 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        VTCompressionSessionPrepareToEncodeFrames(s)

        session = s
        self.width = width
        self.height = height
        print("[H264] Hardware encoder ready \(width)x\(height) @ \(bps / 1000) kbps (low-latency mode: \(lowLatency))")
        return true
    }

    func invalidate() {
        if let s = session {
            VTCompressionSessionInvalidate(s)
            session = nil
        }
    }

    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let w = Int32(CVPixelBufferGetWidth(pixelBuffer))
        let h = Int32(CVPixelBufferGetHeight(pixelBuffer))
        if session == nil || w != width || h != height {
            guard createSession(width: w, height: h) else { return }
            requestKeyframe()
        }
        guard let s = session else { return }

        lock.lock()
        let key = forceKeyframe
        forceKeyframe = false
        let newBitrate: Int? = bitrateDirty ? bitrate : nil
        bitrateDirty = false
        lock.unlock()

        if let bps = newBitrate {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bps as CFNumber)
        }

        let frameProps: CFDictionary? = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(s, imageBuffer: pixelBuffer, presentationTimeStamp: pts, duration: .invalid,
                                                     frameProperties: frameProps, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard status == noErr, let sample = sample else { return }
            self?.emit(sample)
        }
        if status != noErr {
            print("[H264] Encode error \(status); recreating session")
            invalidate()
        }
    }

    private func emit(_ sample: CMSampleBuffer) {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        let isKey = !notSync
        let startCode: [UInt8] = [0, 0, 0, 1]
        var out = Data()

        // Keyframes carry SPS/PPS in-band so a viewer can start decoding from any keyframe
        if isKey, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            for i in 0..<count {
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                                                                      parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                      nalUnitHeaderLengthOut: nil) == noErr, let ptr = ptr {
                    out.append(contentsOf: startCode)
                    out.append(ptr, count: size)
                }
            }
        }

        // Convert AVCC (4-byte length-prefixed NAL units) to Annex B (start codes)
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let length = CMBlockBufferGetDataLength(block)
        var avcc = [UInt8](repeating: 0, count: length)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &avcc) == noErr else { return }
        var offset = 0
        while offset + 4 <= length {
            let nalLength = Int(avcc[offset]) << 24 | Int(avcc[offset + 1]) << 16 | Int(avcc[offset + 2]) << 8 | Int(avcc[offset + 3])
            offset += 4
            guard nalLength > 0, offset + nalLength <= length else { break }
            out.append(contentsOf: startCode)
            out.append(contentsOf: avcc[offset..<(offset + nalLength)])
            offset += nalLength
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let micros = wallClockMicros(forHostTime: pts)
        onEncoded?(out, isKey, micros)
    }
}
