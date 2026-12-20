import Foundation
import AVFoundation
import CoreGraphics

enum VideoExporter {
    static func export(source: URL, ratio: FrameRatio, mode: CaptureMode, codec: VideoCodec) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let bounds = CGRect(origin: .zero, size: natural).applying(transform).standardized
        let sourceFPS = try await track.load(.nominalFrameRate)
        let sourceFormats = try await track.load(.formatDescriptions)
        let codecType = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let matchesCodec = sourceFormats.contains { CMFormatDescriptionGetMediaSubType($0) == codecType }
        guard abs(bounds.width - CGFloat(mode.resolution.height)) < 1,
              abs(bounds.height - CGFloat(mode.resolution.width)) < 1,
              abs(Double(sourceFPS) - Double(mode.fps)) < 1,
              matchesCodec, duration.isNumeric, CMTimeGetSeconds(duration) > 0 else { throw ExportError.validation }
        let sourceHasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        // Keep the maximum original pixels that fit the requested ratio. Never enlarge.
        let width = min(bounds.width, bounds.height * ratio.value)
        let height = width / ratio.value
        let outWidth = floor(width / 2) * 2
        let outHeight = floor(height / 2) * 2
        guard outWidth >= 2, outHeight >= 2 else { throw ExportError.badSize }
        let target = CGSize(width: outWidth, height: outHeight)
        // Source capture already contains audio, orientation and the selected codec.
        if abs(bounds.width - target.width) < 1, abs(bounds.height - target.height) < 1 {
            return source
        }
        // Normalize the preferred orientation, then shift to a centered crop.
        let offsetX = -bounds.minX - (bounds.width - target.width) / 2
        let offsetY = -bounds.minY - (bounds.height - target.height) / 2
        let adjusted = transform.concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(adjusted, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = target
        composition.frameDuration = CMTime(value: 1, timescale: Int32(mode.fps))
        composition.instructions = [instruction]
        let preset = codec == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let exporter = AVAssetExportSession(asset: asset, presetName: preset),
              exporter.supportedFileTypes.contains(.mov) else { throw ExportError.unsupportedExport }
        exporter.videoComposition = composition
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        exporter.shouldOptimizeForNetworkUse = false
        var validated = false
        defer { if !validated { try? FileManager.default.removeItem(at: destination) } }
        try await exporter.export(to: destination, as: .mov)
        // Never silently return an incorrectly sized or frame-rate-converted movie.
        let delivered = AVURLAsset(url: destination)
        guard let result = try await delivered.loadTracks(withMediaType: .video).first else { throw ExportError.noVideo }
        let actualSize = try await result.load(.naturalSize)
        let actualTransform = try await result.load(.preferredTransform)
        let actualBounds = CGRect(origin: .zero, size: actualSize).applying(actualTransform).standardized
        let actualFPS = try await result.load(.nominalFrameRate)
        let resultFormats = try await result.load(.formatDescriptions)
        let resultHasAudio = !(try await delivered.loadTracks(withMediaType: .audio)).isEmpty
        let resultDuration = try await delivered.load(.duration)
        guard resultFormats.contains(where: { CMFormatDescriptionGetMediaSubType($0) == codecType }),
              sourceHasAudio == resultHasAudio,
              abs(CMTimeGetSeconds(resultDuration) - CMTimeGetSeconds(duration)) <= max(0.15, 2.0 / Double(mode.fps)),
              abs(actualBounds.width - target.width) < 1,
              abs(actualBounds.height - target.height) < 1,
              abs(Double(actualFPS) - Double(mode.fps)) < 1 else {
            try? FileManager.default.removeItem(at: destination)
            throw ExportError.validation
        }
        validated = true
        return destination
    }
}

enum ExportError: LocalizedError {
    case noVideo, badSize, unsupportedExport, validation
    var errorDescription: String? {
        switch self {
        case .noVideo: "No video track was found."
        case .badSize: "Invalid video dimensions."
        case .unsupportedExport: "This device cannot export the requested video codec."
        case .validation: "The video dimensions, frame rate, codec, audio or duration did not match the requested output."
        }
    }
}
