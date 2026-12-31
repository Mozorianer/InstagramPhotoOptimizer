import AVFoundation
import CoreImage
import Foundation

/// What is needed to decide how a video must be processed.
struct VideoInfo: Sendable {
    /// Upright size.
    var size: CGSize
    var duration: Double
    var fps: Double
    var bitrate: Double
    var codec: FourCharCode
    var isHDR: Bool
    /// False if the player has to stretch the stored picture, e.g. 1440 x 1080 shown as 16:9. Apps often ignore that.
    var hasSquarePixels = true

    static func load(_ url: URL) async -> VideoInfo? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return nil }
        return try? await load(asset, track)
    }

    static func load(_ asset: AVAsset, _ track: AVAssetTrack) async throws -> VideoInfo {
        let (natural, transform, fps, rate, formats) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
        let box = CGRect(origin: .zero, size: natural).applying(transform)
        guard box.width >= 2, box.height >= 2, let format = formats.first else { throw OptimizerError.unreadable }
        let stored = CMVideoFormatDescriptionGetDimensions(format)
        let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        let hdr = [kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG, kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ]
        return VideoInfo(size: CGSize(width: box.width.rounded(), height: box.height.rounded()),
                         duration: try await asset.load(.duration).seconds, fps: Double(fps), bitrate: Double(rate),
                         codec: CMFormatDescriptionGetMediaSubType(format),
                         isHDR: transfer.map { t in hdr.contains { $0 as String == t } } ?? false,
                         hasSquarePixels: CGFloat(stored.width) == natural.width && CGFloat(stored.height) == natural.height)
    }

    /// An upright still at exactly this time.
    static func frame(of url: URL, at seconds: Double, maxPixel: CGFloat) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// Constant frame rate for the output: the source rate, at most 60.
    var frameDuration: CMTime {
        let rates: [(Double, CMTimeValue, CMTimeScale)] = [
            (23.976, 1001, 24000), (24, 1, 24), (25, 1, 25), (29.97, 1001, 30000), (30, 1, 30),
            (50, 1, 50), (59.94, 1001, 60000), (60, 1, 60)]
        if fps >= 60 || fps <= 0 { return CMTime(value: 1, timescale: fps <= 0 ? 30 : 60) }
        let near = rates.min { abs($0.0 - fps) < abs($1.0 - fps) }!
        if abs(near.0 - fps) < 0.6 { return CMTime(value: near.1, timescale: near.2) }
        return CMTime(value: 100, timescale: CMTimeScale((fps * 100).rounded()))
    }
}

extension Optimizer {
    /// Meta's documented maximum; more would only make the platform's own compression start from a larger file.
    static let maxVideoBitrate = 25_000_000.0
    private static let audioBitrate = 192_000.0

    static func videoBitrate(canvas: CGSize, fps: Double, info: VideoInfo, settings: Settings) -> Double {
        var rate = Double(canvas.width * canvas.height) * fps * 0.35
        // Far more bits than the source has cannot add quality.
        if info.bitrate > 0 { rate = min(rate, max(info.bitrate * 2, 5_000_000)) }
        if settings.compact { rate /= 2 }
        if settings.platform != .original { rate = min(rate, maxVideoBitrate) }
        if let bytes = settings.platform.maxVideoBytes, info.duration > 0 {
            rate = min(rate, Double(bytes) * 8 * 0.93 / info.duration - audioBitrate)
        }
        return max(rate, 300_000)
    }

    func optimizeVideo(_ source: URL, settings: Settings, edit: Edit, name: String, in directory: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> OptimizedPhoto {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw OptimizerError.unreadable }
        let info = try await VideoInfo.load(asset, track)
        // iPhones may add a second, spatial track. Only the first one is stereo AAC.
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        let upright = edit.turns % 2 == 0 ? info.size : CGSize(width: info.size.height, height: info.size.width)
        let layout = Layout.make(source: upright, settings: settings, focus: edit.focus, kind: .video)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name).appendingPathExtension("mp4")
        let metadata = await Self.videoMetadata(asset, settings: settings)
        let sourceBytes = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max

        let unlimited = settings.platform == .original
        let codecFits = info.codec == kCMVideoCodecType_H264 || (info.codec == kCMVideoCodecType_HEVC && settings.platform.acceptsHEVC)
        if codecFits, !info.isHDR, info.hasSquarePixels, edit.turns == 0, !settings.compact, layout.canvas == info.size,
           !layout.isCropped, !layout.hasBorder, await Self.isAAC(audio),
           unlimited || (info.bitrate <= Self.maxVideoBitrate && info.fps <= 60.5),
           sourceBytes <= settings.platform.maxVideoBytes ?? .max,
           await Self.copy(track, audio, to: url, metadata: metadata) {
            progress(1)
            return Self.videoResult(url, layout, isCopy: true)
        }

        var rate = Self.videoBitrate(canvas: layout.canvas, fps: 1 / info.frameDuration.seconds, info: info, settings: settings)
        for attempt in 0..<3 {
            try await encode(asset, track, audio, info: info, layout: layout, settings: settings, edit: edit, rate: rate,
                             metadata: metadata, to: url, progress: progress)
            let result = Self.videoResult(url, layout, isCopy: false)
            guard let limit = settings.platform.maxVideoBytes, result.bytes > limit, attempt < 2 else { return result }
            rate *= 0.8 * Double(limit) / Double(result.bytes)
        }
        throw OptimizerError.renderFailed
    }

    private static func videoResult(_ url: URL, _ layout: Layout, isCopy: Bool) -> OptimizedPhoto {
        // A fresh URL, because resource values are cached.
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return OptimizedPhoto(url: url, width: Int(layout.canvas.width), height: Int(layout.canvas.height),
                              bytes: bytes, isCopy: isCopy)
    }

    // MARK: Without encoding

    private static func isAAC(_ audio: AVAssetTrack?) async -> Bool {
        guard let audio else { return true }
        guard let format = try? await audio.load(.formatDescriptions).first else { return false }
        return CMFormatDescriptionGetMediaSubType(format) == kAudioFormatMPEG4AAC
    }

    /// Repackages the original streams without any quality loss.
    private static func copy(_ video: AVAssetTrack, _ audio: AVAssetTrack?, to url: URL, metadata: [AVMetadataItem]) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        let composition = AVMutableComposition()
        do {
            for track in [video, audio].compactMap({ $0 }) {
                guard let target = composition.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { return false }
                let (range, transform) = try await track.load(.timeRange, .preferredTransform)
                try target.insertTimeRange(range, of: track, at: range.start)
                target.preferredTransform = transform
            }
        } catch { return false }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { return false }
        session.outputURL = url
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.metadata = metadata
        await session.export()
        return session.status == .completed
    }

    // MARK: Encoding

    /// AVFoundation's reader and writer may be used from the queues below; they are only not marked for it.
    private struct Unchecked<T>: @unchecked Sendable { let value: T }

    private func encode(_ asset: AVAsset, _ track: AVAssetTrack, _ audio: AVAssetTrack?, info: VideoInfo, layout: Layout,
                        settings: Settings, edit: Edit, rate: Double, metadata: [AVMetadataItem], to url: URL,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let context = context
        // Same drawing code as for photos, applied to every frame.
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            // Frames arrive as stored. Videos with non-square pixels must first get the shape they are shown in.
            var frame = request.sourceImage
            let shape = CGAffineTransform(scaleX: info.size.width / frame.extent.width, y: info.size.height / frame.extent.height)
            if abs(shape.a - 1) > 0.001 || abs(shape.d - 1) > 0.001 { frame = frame.transformed(by: shape) }
            let image = Self.compose(Self.turned(frame, edit.turns), layout: layout, settings: settings)
            request.finish(with: image, context: context)
        }
        composition.renderSize = layout.canvas
        composition.frameDuration = info.frameDuration
        // HDR is converted to standard range; most apps would otherwise show it washed out.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw OptimizerError.renderFailed }
        reader.add(videoOutput)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        writer.metadata = metadata
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(layout.canvas.width),
            AVVideoHeightKey: Int(layout.canvas.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(rate),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalDurationKey: 2,
                AVVideoExpectedSourceFrameRateKey: Int((1 / info.frameDuration.seconds).rounded())]])
        videoInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(videoInput) else { throw OptimizerError.renderFailed }
        writer.add(videoInput)

        var pumps: [Unchecked<(AVAssetReaderOutput, AVAssetWriterInput)>] = [Unchecked(value: (videoOutput, videoInput))]
        if let audio {
            let format = try await audio.load(.formatDescriptions).first
            let sourceChannels = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 2
            let channels = min(2, max(1, Int(sourceChannels)))
            let output = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels])
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: Int(Self.audioBitrate) / (3 - channels)])
            input.expectsMediaDataInRealTime = false
            if reader.canAdd(output), writer.canAdd(input) {
                reader.add(output)
                writer.add(input)
                pumps.append(Unchecked(value: (output, input)))
            }
        }

        guard reader.startReading() else { throw reader.error ?? OptimizerError.renderFailed }
        guard writer.startWriting() else { throw writer.error ?? OptimizerError.renderFailed }
        writer.startSession(atSourceTime: .zero)

        let shared = Unchecked(value: reader)
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for (index, pump) in pumps.enumerated() {
                    group.addTask { await Self.move(pump, duration: info.duration, progress: index == 0 ? progress : nil) }
                }
            }
        } onCancel: { shared.value.cancelReading() }

        guard !Task.isCancelled, reader.status == .completed, writer.status == .writing else {
            let error: Error = Task.isCancelled ? CancellationError() : reader.error ?? writer.error ?? OptimizerError.renderFailed
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? OptimizerError.renderFailed }
    }

    private static func move(_ pump: Unchecked<(AVAssetReaderOutput, AVAssetWriterInput)>, duration: Double,
                             progress: (@Sendable (Double) -> Void)?) async {
        let queue = DispatchQueue(label: "video-pump")
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var reported = 0.0
            pump.value.1.requestMediaDataWhenReady(on: queue) {
                let (output, input) = pump.value
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                    guard let progress, duration > 0 else { continue }
                    let value = min(1, CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration)
                    if value - reported >= 0.01 {
                        reported = value
                        progress(value)
                    }
                }
            }
        }
    }

    // MARK: Metadata

    /// Allow-list with the same switches as for photos.
    private static func videoMetadata(_ asset: AVAsset, settings: Settings) async -> [AVMetadataItem] {
        var wanted: [AVMetadataIdentifier] = []
        if settings.keepCameraInfo { wanted += [.commonIdentifierCreationDate, .commonIdentifierMake, .commonIdentifierModel] }
        if settings.keepLocation { wanted += [.commonIdentifierLocation] }
        guard !wanted.isEmpty, let common = try? await asset.load(.commonMetadata) else { return [] }
        var result: [AVMetadataItem] = []
        for identifier in wanted {
            guard let item = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: identifier).first,
                  let value = try? await item.load(.stringValue) else { continue }
            let copy = AVMutableMetadataItem()
            copy.identifier = identifier
            copy.value = value as NSString
            copy.extendedLanguageTag = "und"
            result.append(copy)
        }
        return result
    }
}
