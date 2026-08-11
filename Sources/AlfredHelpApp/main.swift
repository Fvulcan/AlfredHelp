import SwiftUI
import AppKit
import AlfredHelpCore

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu-bar app: no Dock icon, no window stealing focus from the call.
        NSApp.setActivationPolicy(.accessory)

        guard let model else { return }
        HotKeyCenter.shared.install(
            toggleSession: { model.toggleSession() },
            toggleOverlay: { model.toggleOverlay() },
            answerNow: { model.answerNow() }
        )
        Task { await model.bootstrap() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard let model else { return }
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            await model.stop()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 2)
    }
}

struct AlfredHelpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(model: model)
        } label: {
            Image(systemName: model.sessionState.isRunning
                  ? "waveform.badge.mic"
                  : "waveform")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.menu)
        .onChange(of: model.sessionState.isRunning, initial: true) { _, _ in
            delegate.model = model
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

// SwiftUI's `@main` attribute is unavailable in a file named `main.swift`,
// so the app is started explicitly.
if let index = CommandLine.arguments.firstIndex(of: "--audio-watch") {
    let seconds = Int(CommandLine.arguments[safe: index + 1] ?? "") ?? 10
    let renderSilence = CommandLine.arguments.contains("--render-silence")
    let status = await AudioDiagnose.watch(seconds: seconds, renderSilence: renderSilence)
    exit(status)
} else if let index = CommandLine.arguments.firstIndex(of: "--recognition-latency") {
    let path = CommandLine.arguments[safe: index + 1] ?? ""
    let language = CommandLine.arguments[safe: index + 2] ?? "de-DE"
    RecognitionLatencyProbe.run(
        url: URL(fileURLWithPath: path), locale: Locale(identifier: language)
    )
} else if let index = CommandLine.arguments.firstIndex(of: "--transcribe-test") {
    let seconds = Int(CommandLine.arguments[safe: index + 1] ?? "") ?? 20
    let language = CommandLine.arguments[safe: index + 2] ?? "de-DE"
    TranscribeProbe.run(seconds: seconds, locale: Locale(identifier: language))
} else if CommandLine.arguments.contains("--capture-probe") {
    CaptureProbe.run(useScreenCapture: !CommandLine.arguments.contains("--tap"))
} else if CommandLine.arguments.contains("--privacy-check") {
    exit(await PrivacyProbe.run())
} else if CommandLine.arguments.contains("--audio-devices") {
    exit(AudioDiagnose.devices())
} else if CommandLine.arguments.contains("--audio-diagnose") {
    let status = await AudioDiagnose.run()
    exit(status)
} else if CommandLine.arguments.contains("--selftest") {
    let status = await SelfTest.run()
    exit(status)
} else {
    AlfredHelpApp.main()
}
