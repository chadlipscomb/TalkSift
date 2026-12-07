import FluidAudio
import Foundation

/// On-device transcription (Parakeet) and speaker diarization (pyannote + VBx),
/// both through FluidAudio's Core ML models. Models download on first use and
/// are cached under ~/Library/Application Support/FluidAudio.
public enum SpeechEngine {
    public enum Phase: Sendable {
        /// Getting models ready. `downloading` is true only while files are
        /// actually being fetched, which happens once. Fraction is 0...1.
        case preparingModels(Double, downloading: Bool)
        case working(Double)
    }

    public static func transcribe(
        samples: [Float], progress: @escaping @Sendable (Phase) -> Void = { _ in }
    ) async throws -> [Word] {
        let models = try await AsrModels.downloadAndLoad(
            version: .v3,
            progressHandler: { p in
                var downloading = false
                if case .downloading = p.phase { downloading = true }
                progress(.preparingModels(p.fractionCompleted, downloading: downloading))
            })
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        await asr.setWindowHandler { window in
            guard window.windowCount > 0 else { return }
            progress(.working(Double(window.index + 1) / Double(window.windowCount)))
        }
        progress(.working(0))
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(samples, decoderState: &state)
        await asr.cleanup()
        progress(.working(1))

        return buildWordTimings(from: result.tokenTimings ?? []).map {
            Word(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
    }

    public static func diarize(
        samples: [Float], progress: @escaping @Sendable (Phase) -> Void = { _ in }
    ) async throws -> [SpeakerSegment] {
        let diarizer = OfflineDiarizerManager(config: .default)
        progress(.preparingModels(0, downloading: false))
        try await diarizer.prepareModels()
        progress(.working(0))
        let result = try await diarizer.process(
            audio: samples,
            progressCallback: { done, total in
                guard total > 0 else { return }
                // Segmentation is the reported part; clustering follows it.
                progress(.working(0.9 * Double(done) / Double(total)))
            })
        progress(.working(1))
        return result.segments.map {
            SpeakerSegment(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds))
        }
    }
}
