import Foundation
import CoreGraphics
import AVFoundation
import Security

/// Everything the app needs to know and do about the system audio permission.
///
/// macOS never reports "denied" for system audio capture. It hands out
/// perfectly formed buffers full of zeros instead. So the only trustworthy
/// check is to actually listen for a moment and look at the samples.
public enum SystemAudioPermission {

    public enum State: Sendable, Equatable {
        /// Never asked. The prompt still has to be shown.
        case undetermined
        /// Granted and verified with real, non-silent samples.
        case working(peak: Float)
        /// Capture runs but only produces silence – either not authorised or
        /// nothing was playing during the check.
        case silent
        case denied
    }

    /// The running binary's code directory hash.
    ///
    /// TCC keys an ad-hoc signed app on exactly this value, so it changes with
    /// every rebuild — and with it, every permission the user granted. Storing
    /// it lets the app say "you have to grant this again" instead of silently
    /// recording nothing but zeros.
    public static var codeHash: String {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return "" }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return "" }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: 0), &information
        ) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let hash = dictionary[kSecCodeInfoUnique as String] as? Data else { return "" }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    /// True when the app is only ad-hoc signed, i.e. its identity — and every
    /// permission tied to it — changes on the next build.
    public static var isAdHocSigned: Bool {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return false }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode, SecCSFlags(rawValue: 2), &information
        ) == errSecSuccess,
              let dictionary = information as? [String: Any] else { return false }
        let flags = dictionary[kSecCodeInfoFlags as String] as? UInt32 ?? 0
        return flags & 0x2 != 0   // kSecCodeSignatureAdhoc
    }

    /// Whether macOS has already recorded a decision for this app.
    ///
    /// Gilt nur für die Bildschirmaufnahme. Der Core-Audio-Tap hängt an der
    /// Kategorie *Audioaufnahme*, für die es keine Vorabfrage gibt – dort ist
    /// der Versuch selbst die einzige Auskunft (siehe `canCapture`).
    public static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Puts the macOS permission dialog on screen. Only works from a running
    /// GUI application; returns immediately.
    @discardableResult
    public static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// Opens the exact settings pane where the user can grant access.
    /// Welcher Bereich das ist, hängt am Verfahren – der Tap steht unter
    /// *Audioaufnahme*, nicht unter *Bildschirmaufnahme*.
    public static func openSettings(
        backend: AppSettings.SystemAudioBackend = .screenCapture
    ) {
        let anchor = backend == .processTap ? "Privacy_Microphone" : "Privacy_ScreenCapture"
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        )!
        NSWorkspaceOpen(url)
    }

    /// Kann die App den Systemton gerade wirklich aufnehmen?
    ///
    /// Das ist die einzige Prüfung, die beim Programmstart zählt – und sie
    /// fragt bewusst **nicht** nach einem Pegel. Ob gerade jemand spricht, hat
    /// mit der Berechtigung nichts zu tun; wer den Nutzer nur deshalb erneut
    /// nach einer Freigabe fragt, die längst erteilt ist, nervt ihn bei jedem
    /// Start.
    ///
    /// Prüft stattdessen zwei Dinge, die beide nur bei erteilter Freigabe
    /// zutreffen: der Stream startet ohne Fehler, und es kommen Puffer an.
    /// Ohne Freigabe wirft ScreenCaptureKit `-3801`.
    /// `backend` muss dasselbe sein, das die Sitzung später benutzt. Sonst
    /// prüft die App eine andere Berechtigung, als sie braucht.
    public static func canCapture(
        backend: AppSettings.SystemAudioBackend = .screenCapture,
        timeout: Double = 3
    ) async -> Bool {
        // Die Vorabfrage gibt es nur für die Bildschirmaufnahme. Beim Tap wäre
        // sie schlicht die falsche Frage, also wird direkt gemessen.
        if backend == .screenCapture, !isGranted { return false }

        let capture = backend.makeCapture()
        let failed = FlagBox()
        capture.onStatusChange = { _ in failed.set() }

        do {
            try capture.start { _ in }
        } catch {
            return false
        }
        defer { capture.stop() }

        let deadline = Clock.now() + timeout
        while Clock.now() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            if failed.value { return false }
            if capture.deliveredFrameCount > 0 { return true }
        }
        return false
    }

    private final class FlagBox: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var value: Bool { lock.withLock { flag } }
        func set() { lock.withLock { flag = true } }
    }

    /// Listens for `seconds` and reports what actually arrived.
    /// `requireSound` decides whether pure silence counts as failure.
    public static func verify(
        backend: AppSettings.SystemAudioBackend = .screenCapture,
        seconds: Double = 4
    ) async -> (frames: Int, peak: Float) {
        let capture = backend.makeCapture()
        let box = Box()
        do {
            try capture.start { chunk in
                box.record(frames: Int(chunk.buffer.frameLength), peak: chunk.peak)
            }
        } catch {
            return (0, 0)
        }
        // Stop early once real sound has been seen.
        let steps = Int(seconds * 4)
        for _ in 0..<max(1, steps) {
            try? await Task.sleep(for: .milliseconds(250))
            if box.snapshot().peak > 0.002 { break }
        }
        capture.stop()
        return box.snapshot()
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var frames = 0
        private var peak: Float = 0

        func record(frames count: Int, peak value: Float) {
            lock.withLock {
                frames += count
                peak = max(peak, value)
            }
        }

        func snapshot() -> (frames: Int, peak: Float) {
            lock.withLock { (frames, peak) }
        }
    }
}

/// Small shim so this file does not have to import AppKit.
private func NSWorkspaceOpen(_ url: URL) {
    guard let workspaceClass = NSClassFromString("NSWorkspace") as? NSObject.Type else { return }
    let shared = workspaceClass.value(forKey: "sharedWorkspace") as? NSObject
    _ = shared?.perform(NSSelectorFromString("openURL:"), with: url)
}
