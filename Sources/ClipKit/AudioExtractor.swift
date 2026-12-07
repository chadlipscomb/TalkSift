import AVFoundation
import Foundation

public enum AudioExtractorError: LocalizedError {
    case noAudio
    case readFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noAudio: return "This file has no audio track."
        case .readFailed(let why): return "Could not read the audio: \(why)"
        }
    }
}

/// Decodes a media file's audio to the 16 kHz mono Float32 samples the speech
/// models take. Multiple audio tracks are mixed down.
public enum AudioExtractor {
    public static let sampleRate = 16_000

    public static func samples(
        from asset: AVAsset, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [Float] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw AudioExtractorError.noAudio }
        let duration = try await asset.load(.duration).seconds

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        guard reader.canAdd(output) else { throw AudioExtractorError.readFailed("unsupported audio format") }
        reader.add(output)
        guard reader.startReading() else {
            throw AudioExtractorError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }

        var samples: [Float] = []
        if duration.isFinite, duration > 0 {
            samples.reserveCapacity(Int(duration * Double(sampleRate)) + sampleRate)
        }
        var lastReported = 0.0

        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0 else { continue }
            let count = length / MemoryLayout<Float>.size
            let base = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            let status = samples.withUnsafeMutableBytes { raw -> OSStatus in
                let dest = raw.baseAddress!.advanced(by: base * MemoryLayout<Float>.size)
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: dest)
            }
            guard status == kCMBlockBufferNoErr else {
                throw AudioExtractorError.readFailed("buffer copy failed (\(status))")
            }
            if duration > 0 {
                let fraction = min(1, Double(samples.count) / (duration * Double(sampleRate)))
                if fraction - lastReported >= 0.01 {
                    lastReported = fraction
                    progress(fraction)
                }
            }
        }

        if reader.status == .failed {
            throw AudioExtractorError.readFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        progress(1)
        return samples
    }
}
