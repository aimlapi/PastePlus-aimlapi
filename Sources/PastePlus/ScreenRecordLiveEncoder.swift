import AVFoundation
import PastePlusCore
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// Streams H.264 frames to a temp file as they arrive (constant memory).
/// Append is non-blocking for the capture sample queue (async onto an internal serial queue).
final class ScreenRecordLiveEncoder: @unchecked Sendable {
    struct Output: Sendable {
        let url: URL
        let duration: TimeInterval
        /// Session-elapsed time of the first written frame (video time zero).
        let startOffset: TimeInterval
    }

    private struct RetainedPixelBuffer: @unchecked Sendable {
        let value: CVPixelBuffer
    }

    private struct RetainedWriter: @unchecked Sendable {
        let value: AVAssetWriter
    }

    private struct RetainedSampleBuffer: @unchecked Sendable {
        let value: CMSampleBuffer
    }

    /// Sound sources that can be written next to the video, each as its own AAC track.
    enum AudioSource: Hashable, Sendable {
        case system
        case microphone

        var channelCount: Int {
            switch self {
            case .system: return 2
            case .microphone: return 1
            }
        }

        var bitrate: Int {
            switch self {
            case .system: return 160_000
            case .microphone: return 96_000
            }
        }
    }

    static let audioSampleRate: Double = 48_000

    enum EncoderError: LocalizedError {
        case notStarted
        case writerFailed(String)
        case noFramesWritten

        var errorDescription: String? {
            switch self {
            case .notStarted: return L("编码器未启动。", "Encoder has not started.")
            case let .writerFailed(message): return message
            case .noFramesWritten: return L("没有写入任何视频帧。", "No video frames were written.")
            }
        }
    }

    /// Capture is sRGB. Untagged (or Rec.709-tagged) video makes QuickTime/Safari apply the
    /// 709 transfer curve, which lifts mid-tones and looks washed out, so tag the sRGB curve.
    /// macOS 14 lacks that tag and keeps the 709 fallback.
    static var colorProperties: [String: Any] {
        var properties: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]
        if #available(macOS 15.0, *) {
            properties[AVVideoTransferFunctionKey] = AVVideoTransferFunction_IEC_sRGB
        }
        return properties
    }

    private static let deviceRGBColorSpace = CGColorSpaceCreateDeviceRGB()

    private let queue = DispatchQueue(label: "local.pasteplus.screenrecord.live-encoder")
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInputs: [AudioSource: AVAssetWriterInput] = [:]
    private var outputURL: URL?
    private var width = 0
    private var height = 0
    private var started = false
    private var finished = false
    private var t0: TimeInterval?
    private var lastPTS: CMTime = .zero
    private var framesWritten = 0
    private let appendGate = BoundedWorkGate(capacity: 2)

    func start(
        width: Int,
        height: Int,
        fps: Int,
        bitrate: Int,
        fileURL: URL,
        audioSources: Set<AudioSource> = []
    ) throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            let w = max(2, width - width % 2)
            let h = max(2, height - height % 2)
            self.width = w
            self.height = h
            self.outputURL = fileURL
            self.t0 = nil
            self.lastPTS = .zero
            self.finished = false
            self.framesWritten = 0

            let writer = try AVAssetWriter(outputURL: fileURL, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: w,
                AVVideoHeightKey: h,
                AVVideoColorPropertiesKey: Self.colorProperties,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: max(bitrate, 1_000_000),
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoMaxKeyFrameIntervalKey: max(fps, 1),
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            // Real-time: drop rather than block the capture pipeline.
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                    kCVPixelBufferWidthKey as String: w,
                    kCVPixelBufferHeightKey as String: h,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
                ]
            )
            guard writer.canAdd(input) else {
                throw EncoderError.writerFailed(L("无法创建视频写入器。", "Could not create video writer."))
            }
            writer.add(input)
            var audioInputs: [AudioSource: AVAssetWriterInput] = [:]
            for source in audioSources {
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: Self.audioSampleRate,
                    AVNumberOfChannelsKey: source.channelCount,
                    AVEncoderBitRateKey: source.bitrate
                ])
                audioInput.expectsMediaDataInRealTime = true
                guard writer.canAdd(audioInput) else {
                    throw EncoderError.writerFailed(L("无法创建音频写入器。", "Could not create audio writer."))
                }
                writer.add(audioInput)
                audioInputs[source] = audioInput
            }
            guard writer.startWriting() else {
                throw EncoderError.writerFailed(writer.error?.localizedDescription ?? L("开始写入失败。", "Failed to start writing."))
            }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.audioInputs = audioInputs
            self.started = true
            self.appendGate.open()
        }
    }

    /// Reserves one of the two raw-image slots before the caller performs an expensive composite.
    func reserveImageAppend() -> Bool {
        appendGate.tryAcquire()
    }

    func releaseReservedImageAppend() {
        appendGate.release()
    }

    func appendReserved(image: CGImage, elapsed: TimeInterval) {
        queue.async { [self] in
            defer { appendGate.release() }
            guard self.started, !self.finished,
                  let input = self.input,
                  let adaptor = self.adaptor,
                  let writer = self.writer,
                  writer.status == .writing,
                  input.isReadyForMoreMediaData else {
                return
            }
            guard let buffer = Self.makePixelBuffer(
                from: image,
                width: self.width,
                height: self.height,
                pool: adaptor.pixelBufferPool
            ) else {
                return
            }
            self.appendReadyPixelBuffer(
                buffer,
                elapsed: elapsed,
                adaptor: adaptor,
                writer: writer
            )
        }
    }

    /// Fast path for an uncomposited ScreenCaptureKit BGRA buffer. The buffer is retained by the
    /// bounded queue until AVAssetWriter consumes it, avoiding CGImage round-trips.
    func append(pixelBuffer: CVPixelBuffer, elapsed: TimeInterval) {
        guard appendGate.tryAcquire() else { return }
        let retained = RetainedPixelBuffer(value: pixelBuffer)
        queue.async { [self] in
            defer { appendGate.release() }
            let pixelBuffer = retained.value
            guard self.started, !self.finished,
                  let input = self.input,
                  let adaptor = self.adaptor,
                  let writer = self.writer,
                  writer.status == .writing,
                  input.isReadyForMoreMediaData,
                  CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetWidth(pixelBuffer) == self.width,
                  CVPixelBufferGetHeight(pixelBuffer) == self.height else {
                return
            }
            self.appendReadyPixelBuffer(
                pixelBuffer,
                elapsed: elapsed,
                adaptor: adaptor,
                writer: writer
            )
        }
    }

    /// 有点击或按键叠加时的 MP4 路径：把采集缓冲整块拷进编码池的缓冲，再直接在上面绘制叠加层。
    /// 比先转成 CGImage、合成、再画回像素缓冲少两次整帧格式转换和一次整帧分配。
    func append(
        pixelBuffer: CVPixelBuffer,
        elapsed: TimeInterval,
        drawOverlay: @escaping @Sendable (CGContext, Int, Int) -> Void
    ) {
        guard appendGate.tryAcquire() else { return }
        let retained = RetainedPixelBuffer(value: pixelBuffer)
        queue.async { [self] in
            defer { appendGate.release() }
            let source = retained.value
            guard self.started, !self.finished,
                  let input = self.input,
                  let adaptor = self.adaptor,
                  let writer = self.writer,
                  writer.status == .writing,
                  input.isReadyForMoreMediaData,
                  CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferGetWidth(source) == self.width,
                  CVPixelBufferGetHeight(source) == self.height,
                  let buffer = Self.makeOverlaidPixelBuffer(
                    from: source,
                    width: self.width,
                    height: self.height,
                    pool: adaptor.pixelBufferPool,
                    drawOverlay: drawOverlay
                  ) else {
                return
            }
            self.appendReadyPixelBuffer(
                buffer,
                elapsed: elapsed,
                adaptor: adaptor,
                writer: writer
            )
        }
    }

    /// Appends captured sound on the video timeline. `hostTime` is when the buffer was captured
    /// on the host clock (same base as `ProcessInfo.systemUptime`) and `sessionStartUptime` is
    /// the uptime that video `elapsed` values are measured from. Sound captured before the first
    /// video frame is dropped so both tracks start at zero.
    func appendAudio(
        _ sampleBuffer: CMSampleBuffer,
        source: AudioSource,
        hostTime: CMTime,
        sessionStartUptime: TimeInterval
    ) {
        let retained = RetainedSampleBuffer(value: sampleBuffer)
        queue.async { [self] in
            guard self.started, !self.finished,
                  let t0 = self.t0,
                  let input = self.audioInputs[source],
                  let writer = self.writer,
                  writer.status == .writing,
                  input.isReadyForMoreMediaData else {
                return
            }
            let videoZero = CMTime(seconds: sessionStartUptime + t0, preferredTimescale: 1_000_000_000)
            let time = CMTimeSubtract(hostTime, videoZero)
            guard time.isNumeric, time >= .zero,
                  let retimed = Self.retimed(retained.value, startingAt: time) else {
                return
            }
            input.append(retimed)
        }
    }

    /// Copies the buffer with its first sample at `time`, keeping per-sample durations.
    private static func retimed(_ sampleBuffer: CMSampleBuffer, startingAt time: CMTime) -> CMSampleBuffer? {
        let shift = CMTimeSubtract(time, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count
        ) == noErr, count > 0 else {
            return nil
        }
        var timing = [CMSampleTimingInfo](repeating: .invalid, count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(
            sampleBuffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count
        ) == noErr else {
            return nil
        }
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeAdd(timing[index].presentationTimeStamp, shift)
            timing[index].decodeTimeStamp = .invalid
        }
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timing,
            sampleBufferOut: &copy
        ) == noErr else {
            return nil
        }
        return copy
    }

    private func appendReadyPixelBuffer(
        _ buffer: CVPixelBuffer,
        elapsed: TimeInterval,
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        writer: AVAssetWriter
    ) {
        if t0 == nil {
            t0 = elapsed
        }
        let seconds = max(0, elapsed - (t0 ?? elapsed))
        var time = CMTime(seconds: seconds, preferredTimescale: 600)
        if time <= lastPTS {
            time = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 600))
        }
        if adaptor.append(buffer, withPresentationTime: time) {
            lastPTS = time
            framesWritten += 1
        } else if writer.status == .failed {
            finished = true
        }
    }

    func finish() async throws -> Output {
        appendGate.close()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Output, Error>) in
            queue.async {
                guard self.started, !self.finished, let writer = self.writer, let input = self.input,
                      let url = self.outputURL else {
                    continuation.resume(throwing: EncoderError.notStarted)
                    return
                }
                if self.framesWritten == 0 {
                    self.finished = true
                    self.started = false
                    input.markAsFinished()
                    self.audioInputs.values.forEach { $0.markAsFinished() }
                    writer.cancelWriting()
                    self.writer = nil
                    self.input = nil
                    self.adaptor = nil
                    self.audioInputs = [:]
                    self.outputURL = nil
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(throwing: EncoderError.noFramesWritten)
                    return
                }
                self.finished = true
                self.started = false
                input.markAsFinished()
                self.audioInputs.values.forEach { $0.markAsFinished() }
                self.audioInputs = [:]
                let duration = max(0, CMTimeGetSeconds(self.lastPTS))
                let startOffset = self.t0 ?? 0
                let retainedWriter = RetainedWriter(value: writer)
                self.writer = nil
                self.input = nil
                self.adaptor = nil
                self.outputURL = nil
                writer.finishWriting {
                    let writer = retainedWriter.value
                    if writer.status == .completed {
                        continuation.resume(returning: Output(url: url, duration: duration, startOffset: startOffset))
                    } else {
                        continuation.resume(
                            throwing: EncoderError.writerFailed(
                                writer.error?.localizedDescription ?? L("完成写入失败。", "Failed to finish writing.")
                            )
                        )
                    }
                }
            }
        }
    }

    func cancel() {
        appendGate.close()
        queue.async { [self] in
            self.finished = true
            self.started = false
            self.input?.markAsFinished()
            self.audioInputs.values.forEach { $0.markAsFinished() }
            self.writer?.cancelWriting()
            self.writer = nil
            self.input = nil
            self.adaptor = nil
            self.audioInputs = [:]
            if let url = self.outputURL {
                try? FileManager.default.removeItem(at: url)
            }
            self.outputURL = nil
            self.framesWritten = 0
        }
    }

    private static func makeOverlaidPixelBuffer(
        from source: CVPixelBuffer,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?,
        drawOverlay: (CGContext, Int, Int) -> Void
    ) -> CVPixelBuffer? {
        guard let buffer = makeEmptyPixelBuffer(width: width, height: height, pool: pool) else {
            return nil
        }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let sourceBase = CVPixelBufferGetBaseAddress(source),
              let destinationBase = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }
        let sourceRowBytes = CVPixelBufferGetBytesPerRow(source)
        let destinationRowBytes = CVPixelBufferGetBytesPerRow(buffer)
        if sourceRowBytes == destinationRowBytes {
            memcpy(destinationBase, sourceBase, sourceRowBytes * height)
        } else {
            let rowBytes = min(sourceRowBytes, destinationRowBytes, width * 4)
            for row in 0..<height {
                memcpy(
                    destinationBase.advanced(by: row * destinationRowBytes),
                    sourceBase.advanced(by: row * sourceRowBytes),
                    rowBytes
                )
            }
        }
        guard let context = CGContext(
            data: destinationBase,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: destinationRowBytes,
            space: deviceRGBColorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }
        drawOverlay(context, width, height)
        context.flush()
        return buffer
    }

    private static func makeEmptyPixelBuffer(
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        }
        if buffer == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &buffer
            )
        }
        return buffer
    }

    private static func makePixelBuffer(
        from image: CGImage,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        guard let buffer = makeEmptyPixelBuffer(width: width, height: height, pool: pool) else {
            return nil
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: deviceRGBColorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}
