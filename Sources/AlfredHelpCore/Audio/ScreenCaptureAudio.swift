import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

/// Captures everything the Mac plays back through ScreenCaptureKit.
///
/// ## Why this and not the Core Audio process tap
///
/// The process tap is leaner on paper, but it depends on an aggregate device
/// that binds the current output device. Measured on this machine
/// (`--audio-diagnose`, eight configurations, reproducible across runs): every
/// aggregate containing the USB output device refuses to start, and every
/// tap-only aggregate starts but delivers pure silence. ScreenCaptureKit taps
/// the system mix itself — it never touches the output device, so a USB DAC, a
/// DisplayPort monitor or a virtual driver like "Microsoft Teams Audio" makes no
/// difference to it.
///
/// The video side is reduced to the bare minimum the API allows (2×2 pixels at
/// one frame every two seconds) and those frames are never read.
public final class ScreenCaptureAudio: NSObject, AudioCapturing, @unchecked Sendable {

    public let source: AudioSourceKind = .system

    private let sampleQueue = DispatchQueue(label: "de.alfredhelp.sck.samples", qos: .userInitiated)
    private let lock = NSLock()
    private var stream: SCStream?
    private var handler: (@Sendable (AudioChunk) -> Void)?
    private var monoFormat: AVAudioFormat?
    private var deliveredFrames = 0
    private var callbackCount = 0
    private var lastFrameAt: Double = 0
    private var bufferReports: [String] = []
    /// Ungesperrter Schnellpfad: nach den ersten drei Berichten nie wieder true.
    private var reportsRemaining = true

    /// The rate we ask ScreenCaptureKit for. It honours 48 kHz on every Mac.
    private let sampleRate = 48_000

    public var onStatusChange: (@Sendable (String) -> Void)?

    public override init() {
        super.init()
    }

    public var captureFormat: AVAudioFormat? {
        lock.withLock { monoFormat }
    }

    public struct Diagnostics: Sendable {
        public var callbacks: Int
        public var deliveredFrames: Int
        public var sampleRate: Double
        public var isStreaming: Bool
        /// Rohbeschreibung der ersten Pufferlisten – zeigt, ob die Daten
        /// tatsächlich Nullen sind oder nur falsch gelesen werden.
        public var bufferReports: [String]
    }

    public var diagnostics: Diagnostics {
        lock.withLock {
            Diagnostics(
                callbacks: callbackCount,
                deliveredFrames: deliveredFrames,
                sampleRate: monoFormat?.sampleRate ?? 0,
                isStreaming: stream != nil,
                bufferReports: bufferReports
            )
        }
    }

    /// Whether macOS has granted screen recording access. ScreenCaptureKit
    /// reports this by refusing to hand out shareable content.
    public static func hasPermission() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true
            )
            return true
        } catch {
            return false
        }
    }

    /// Triggers the macOS permission prompt if access was never decided.
    /// Returns whether access is granted afterwards.
    @discardableResult
    public static func requestPermission() async -> Bool {
        // `CGRequestScreenCaptureAccess` is the only call that puts the prompt on
        // screen; SCShareableContent alone just fails.
        let granted = CGRequestScreenCaptureAccess()
        if granted { return true }
        return await hasPermission()
    }

    // MARK: - AudioCapturing

    public func start(onChunk: @escaping @Sendable (AudioChunk) -> Void) throws {
        lock.withLock {
            handler = onChunk
            deliveredFrames = 0
            callbackCount = 0
        }
        // SCStream setup is async; the protocol is not. Kick it off and report
        // problems through `onStatusChange`.
        Task { [weak self] in
            do {
                try await self?.startStream()
            } catch {
                self?.onStatusChange?(Self.describe(error))
                Log.audio.error("SCStream start failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func startStream() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false
        )
        guard let display = content.displays.first else {
            throw AudioCaptureError.microphoneUnavailable("kein Bildschirm gefunden")
        }

        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.sampleRate = sampleRate
        configuration.channelCount = 2
        // Never record our own output – the assistant must not hear itself.
        configuration.excludesCurrentProcessAudio = true
        // The video path cannot be switched off, so make it as cheap as the API
        // allows. These frames are never read.
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 2, timescale: 1)
        configuration.queueDepth = 3
        configuration.showsCursor = false

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let newStream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        // Ein Stream ohne abgenommenen Bildschirm-Output liefert auf manchen
        // macOS-Versionen keinen Ton. Die Frames werden verworfen, sie sind hier
        // nur der Preis dafür, dass die Audiospur überhaupt läuft.
        try newStream.addStreamOutput(
            self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "de.alfredhelp.sck.screen")
        )
        try await newStream.startCapture()

        let mono = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        )
        lock.withLock {
            stream = newStream
            monoFormat = mono
            lastFrameAt = Clock.now()
        }
        Log.audio.info("SCStream capturing system audio at \(self.sampleRate, privacy: .public) Hz")
    }

    public func stop() {
        let current = lock.withLock { () -> SCStream? in
            let value = stream
            stream = nil
            handler = nil
            monoFormat = nil
            return value
        }
        guard let current else { return }
        Task {
            try? await current.stopCapture()
        }
    }

    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain {
            switch nsError.code {
            case -3801: // userDeclined
                return "Kein Zugriff auf den Systemton. Bitte „AlfredHelp“ in den "
                    + "Systemeinstellungen unter „Datenschutz & Sicherheit › "
                    + "Bildschirm- & Systemaudioaufnahme“ aktivieren."
            default:
                return "Systemton konnte nicht erfasst werden (Fehler \(nsError.code))."
            }
        }
        return error.localizedDescription
    }
}

// MARK: - Sample handling

extension ScreenCaptureAudio: SCStreamOutput {

    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .audio, CMSampleBufferDataIsReady(sampleBuffer) else { return }

        let (format, callback) = lock.withLock { () -> (AVAudioFormat?, (@Sendable (AudioChunk) -> Void)?) in
            callbackCount += 1
            return (monoFormat, handler)
        }
        guard let format, let callback else { return }

        // ScreenCaptureKit hands over deinterleaved float32, one buffer per channel.
        let mixed: AVAudioPCMBuffer?? = try? sampleBuffer.withAudioBufferList(
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            body: { list, _ -> AVAudioPCMBuffer? in
                mixdown(list, into: format)
            }
        )
        guard let output = mixed ?? nil else { return }

        lock.withLock {
            deliveredFrames += Int(output.frameLength)
            lastFrameAt = Clock.now()
        }

        let time = AVAudioTime(
            sampleTime: AVAudioFramePosition(
                CMSampleBufferGetPresentationTimeStamp(sampleBuffer).value
            ),
            atRate: format.sampleRate
        )
        callback(AudioChunk(source: .system, buffer: output, time: time, peak: output.peakAmplitude))
    }

    private func mixdown(
        _ list: UnsafeMutableAudioBufferListPointer,
        into format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        // Die ersten Pufferlisten roh protokollieren. Der Zustand kommt aus
        // demselben Lock-Zugriff wie die Zähler – bei 50 Callbacks pro Sekunde
        // lohnt es nicht, zweimal zu sperren.
        if reportsRemaining {
            var description = "Puffer: \(list.count)"
            var rawPeak: Float = 0
            for (index, buffer) in list.enumerated() {
                description += " | [\(index)] ch=\(buffer.mNumberChannels) bytes=\(buffer.mDataByteSize)"
                if let raw = buffer.mData {
                    let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    let samples = raw.assumingMemoryBound(to: Float.self)
                    for i in 0..<count { rawPeak = max(rawPeak, abs(samples[i])) }
                } else {
                    description += " (mData=nil)"
                }
            }
            description += " | Rohspitze=\(String(format: "%.5f", rawPeak))"
            lock.withLock {
                bufferReports.append(description)
                if bufferReports.count >= 3 { reportsRemaining = false }
            }
        }

        guard let first = list.first, first.mDataByteSize > 0 else { return nil }
        let frameCount = AVAudioFrameCount(Int(first.mDataByteSize) / MemoryLayout<Float>.size)
        guard frameCount > 0,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let destination = output.floatChannelData?[0] else { return nil }
        output.frameLength = frameCount

        for index in 0..<Int(frameCount) { destination[index] = 0 }
        var channels = 0
        for buffer in list {
            guard let raw = buffer.mData else { continue }
            let samples = raw.assumingMemoryBound(to: Float.self)
            let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let usable = min(available, Int(frameCount))
            for index in 0..<usable { destination[index] += samples[index] }
            channels += 1
        }
        if channels > 1 {
            let scale = 1 / Float(channels)
            for index in 0..<Int(frameCount) { destination[index] *= scale }
        }
        return output
    }
}

// MARK: - Stream lifecycle

extension ScreenCaptureAudio: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.audio.error("SCStream stopped: \(String(describing: error), privacy: .public)")
        lock.withLock { self.stream = nil }
        onStatusChange?(Self.describe(error))
    }
}
