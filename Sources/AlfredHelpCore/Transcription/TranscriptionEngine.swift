import Foundation
import AVFoundation
import CoreMedia
import Speech

/// One recognizer result. Volatile events arrive within a few hundred
/// milliseconds and get replaced; final events are stable and are what the rest
/// of the pipeline reasons about.
public struct TranscriptEvent: Sendable {
    public let source: AudioSourceKind
    public let text: String
    public let isFinal: Bool
    public let startSeconds: Double
    public let endSeconds: Double
    public let confidence: Double?
    /// Monotonic timestamp of when this event reached us – the basis for the
    /// latency numbers shown in the UI.
    public let capturedAt: Double

    public init(
        source: AudioSourceKind,
        text: String,
        isFinal: Bool,
        startSeconds: Double,
        endSeconds: Double,
        confidence: Double?,
        capturedAt: Double = Clock.now()
    ) {
        self.source = source
        self.text = text
        self.isFinal = isFinal
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
        self.confidence = confidence
        self.capturedAt = capturedAt
    }
}

/// Tuning knobs for the silence gate that keeps the recognizer idle while
/// nobody is speaking.
public struct SilenceGateOptions: Sendable {
    /// Linear amplitude below which audio counts as silence (≈ −55 dBFS).
    public var threshold: Float = 0.0018
    /// How long to keep feeding after the last speech-like chunk.
    public var holdSeconds: Double = 1.5
    /// How much audio to keep in reserve so the first syllable is never cut.
    public var prerollSeconds: Double = 0.5
    public var enabled: Bool = true

    public init() {}
}

/// Drives one `SpeechAnalyzer` for a single audio source.
///
/// Split per source on purpose: two independent analyzers keep the two
/// speakers cleanly separated and let each side run in its own language.
public final class SourceTranscriber: @unchecked Sendable {

    public let source: AudioSourceKind
    private let gateOptions: SilenceGateOptions
    private let queue: DispatchQueue

    private let lock = NSLock()
    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var resampler: StreamingResampler?
    private var analyzerFormat: AVAudioFormat?
    private var captureFormat: AVAudioFormat?
    private var handler: (@Sendable (TranscriptEvent) -> Void)?
    private var failureHandler: (@Sendable (Error) -> Void)?

    // Silence gate state (only touched on `queue`).
    private var framePosition: Int64 = 0
    private var lastSpeechPosition: Int64 = .min
    private var preroll: [(position: Int64, buffer: AVAudioPCMBuffer)] = []
    private var prerollFrames: Int = 0
    private var isGateOpen = false

    public private(set) var locale: Locale

    public init(source: AudioSourceKind, locale: Locale, gate: SilenceGateOptions = SilenceGateOptions()) {
        self.source = source
        self.locale = locale
        self.gateOptions = gate
        self.queue = DispatchQueue(label: "de.alfredhelp.transcribe.\(source.rawValue)", qos: .userInitiated)
    }

    /// Boots the analyzer. Throws if the locale has no on-device model.
    public func start(
        onEvent: @escaping @Sendable (TranscriptEvent) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) async throws {
        guard SpeechTranscriber.isAvailable else { throw SpeechAssetError.transcriberUnavailable }

        let module = SpeechAssets.makeTranscriber(locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw SpeechAssetError.unsupportedLocale(locale.identifier)
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(
            bufferingPolicy: .bufferingNewest(256)
        )

        let analyzer = SpeechAnalyzer(
            modules: [module],
            options: SpeechAnalyzer.Options(priority: .userInitiated, modelRetention: .processLifetime)
        )
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: stream)

        let sourceKind = source
        let task = Task.detached(priority: .userInitiated) {
            do {
                for try await result in module.results {
                    let text = String(result.text.characters)
                    guard !text.isEmpty else { continue }
                    onEvent(TranscriptEvent(
                        source: sourceKind,
                        text: text,
                        isFinal: result.isFinal,
                        startSeconds: result.range.start.seconds.isFinite ? result.range.start.seconds : 0,
                        endSeconds: result.range.end.seconds.isFinite ? result.range.end.seconds : 0,
                        confidence: Self.averageConfidence(of: result.text)
                    ))
                }
            } catch is CancellationError {
                // Normal shutdown.
            } catch {
                Log.speech.error("Result stream ended: \(String(describing: error), privacy: .public)")
                onFailure(error)
            }
        }

        lock.withLock {
            self.analyzer = analyzer
            self.transcriber = module
            self.continuation = continuation
            self.resultsTask = task
            self.analyzerFormat = format
            self.handler = onEvent
            self.failureHandler = onFailure
        }

        Log.speech.info("Analyzer for \(sourceKind.rawValue, privacy: .public) ready (\(format.sampleRate, privacy: .public) Hz)")
    }

    /// Forces the recognizer to finish everything it has heard so far.
    ///
    /// Left alone, `SpeechAnalyzer` finalises a segment when it feels ready –
    /// measured on this machine that is 4 to 7 seconds after the speaker
    /// stopped, and often not until the *next* utterance arrives. Since the
    /// pipeline only answers finalised text, a question would sit unanswered
    /// until someone asked the next one. Calling this the moment the volatile
    /// hypothesis stops changing turns that wait into a fraction of a second.
    public func finalizeNow() async {
        let analyzer = lock.withLock { self.analyzer }
        guard let analyzer else { return }
        do {
            try await analyzer.finalize(through: nil)
        } catch {
            Log.speech.error("Forced finalize failed: \(String(describing: error), privacy: .public)")
        }
    }

    public func stop() async {
        let (analyzer, continuation, task) = lock.withLock {
            let values = (self.analyzer, self.continuation, self.resultsTask)
            self.analyzer = nil
            self.transcriber = nil
            self.continuation = nil
            self.resultsTask = nil
            self.resampler = nil
            self.captureFormat = nil
            self.handler = nil
            return values
        }

        continuation?.finish()
        if let analyzer {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        task?.cancel()

        queue.sync {
            framePosition = 0
            lastSpeechPosition = .min
            preroll.removeAll()
            prerollFrames = 0
            isGateOpen = false
        }
    }

    /// Pushes captured audio. Safe to call from the audio thread; the actual
    /// work hops onto this transcriber's serial queue.
    public func feed(_ chunk: AudioChunk) {
        queue.async { [weak self] in
            self?.process(chunk)
        }
    }

    private func process(_ chunk: AudioChunk) {
        lock.lock()
        let continuation = self.continuation
        let analyzerFormat = self.analyzerFormat
        var resampler = self.resampler
        let knownCaptureFormat = self.captureFormat
        lock.unlock()

        guard let continuation, let analyzerFormat else { return }

        let incomingFormat = chunk.buffer.format
        if resampler == nil || knownCaptureFormat != incomingFormat {
            guard let fresh = StreamingResampler(from: incomingFormat, to: analyzerFormat) else {
                Log.speech.error("No resampler from \(incomingFormat, privacy: .public)")
                return
            }
            resampler = fresh
            lock.lock()
            self.resampler = fresh
            self.captureFormat = incomingFormat
            lock.unlock()
        }
        guard let resampler, let converted = resampler.convert(chunk.buffer) else { return }

        let frames = Int64(converted.frameLength)
        let position = framePosition
        framePosition += frames

        guard gateOptions.enabled else {
            emit(converted, at: position, rate: analyzerFormat.sampleRate, into: continuation)
            return
        }

        let rate = analyzerFormat.sampleRate
        if chunk.peak >= gateOptions.threshold {
            lastSpeechPosition = position + frames
        }
        let holdFrames = Int64(gateOptions.holdSeconds * rate)
        let shouldBeOpen = lastSpeechPosition != .min && position <= lastSpeechPosition + holdFrames

        if shouldBeOpen {
            if !isGateOpen {
                // Speech just started: replay the pre-roll so no syllable is lost.
                for entry in preroll {
                    emit(entry.buffer, at: entry.position, rate: rate, into: continuation)
                }
                preroll.removeAll()
                prerollFrames = 0
                isGateOpen = true
            }
            emit(converted, at: position, rate: rate, into: continuation)
        } else {
            isGateOpen = false
            preroll.append((position, converted))
            prerollFrames += Int(frames)
            let maxPreroll = Int(gateOptions.prerollSeconds * rate)
            while prerollFrames > maxPreroll, let first = preroll.first {
                prerollFrames -= Int(first.buffer.frameLength)
                preroll.removeFirst()
            }
        }
    }

    private func emit(
        _ buffer: AVAudioPCMBuffer,
        at position: Int64,
        rate: Double,
        into continuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        let time = CMTime(value: position, timescale: CMTimeScale(rate.rounded()))
        continuation.yield(AnalyzerInput(buffer: buffer, bufferStartTime: time))
    }

    private static func averageConfidence(of text: AttributedString) -> Double? {
        var total = 0.0
        var count = 0
        for run in text.runs {
            if let value = run.transcriptionConfidence {
                total += value
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return total / Double(count)
    }
}
