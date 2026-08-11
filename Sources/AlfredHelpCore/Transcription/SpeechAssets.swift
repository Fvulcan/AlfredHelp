import Foundation
import Speech

/// Manages the on-device speech models. Everything here downloads Apple's
/// system speech assets once and then runs offline; no audio ever leaves the
/// Mac.
public enum SpeechAssets {

    public struct LocaleInfo: Sendable, Identifiable, Hashable {
        public let identifier: String
        public let displayName: String
        public let isInstalled: Bool

        public var id: String { identifier }
        public var locale: Locale { Locale(identifier: identifier) }
    }

    public enum AssetState: Sendable, Equatable {
        case unsupported
        case notInstalled
        case downloading(Double)
        case ready
    }

    public static var isAvailable: Bool {
        SpeechTranscriber.isAvailable
    }

    /// All locales the on-device transcriber can handle, marked with whether
    /// their model is already on disk.
    public static func availableLocales() async -> [LocaleInfo] {
        let supported = await SpeechTranscriber.supportedLocales
        let installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
        let uiLocale = Locale.current
        return supported
            .map { locale in
                let identifier = locale.identifier(.bcp47)
                let name = uiLocale.localizedString(forIdentifier: locale.identifier)
                    ?? locale.identifier
                return LocaleInfo(
                    identifier: identifier,
                    displayName: name.prefix(1).uppercased() + name.dropFirst(),
                    isInstalled: installed.contains(locale.identifier)
                        || installed.contains(identifier)
                )
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Resolves a user-picked locale to one the transcriber actually supports
    /// (e.g. `en` → `en-US`).
    public static func resolve(_ locale: Locale) async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            // `volatileResults` gives us words while they are still being spoken;
            // `fastResults` shortens the wait before a hypothesis appears at all.
            reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
    }

    /// Downloads the model for `locale` if needed. `progress` is reported on an
    /// arbitrary thread.
    public static func ensureModel(
        for locale: Locale,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let transcriber = makeTranscriber(locale: locale)
        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .installed:
            _ = try? await AssetInventory.reserve(locale: locale)
            return
        case .unsupported:
            throw SpeechAssetError.unsupportedLocale(locale.identifier)
        case .supported, .downloading:
            break
        @unknown default:
            break
        }

        guard let request = try await AssetInventory.assetInstallationRequest(
            supporting: [transcriber]
        ) else {
            _ = try? await AssetInventory.reserve(locale: locale)
            return
        }

        let observation: NSKeyValueObservation?
        if let progress {
            observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { object, _ in
                progress(object.fractionCompleted)
            }
        } else {
            observation = nil
        }
        defer { observation?.invalidate() }

        try await request.downloadAndInstall()
        _ = try? await AssetInventory.reserve(locale: locale)
    }

    /// Frees a reserved locale slot; the system allows only a handful at a time.
    public static func release(_ locale: Locale) async {
        _ = await AssetInventory.release(reservedLocale: locale)
    }
}

public enum SpeechAssetError: LocalizedError {
    case unsupportedLocale(String)
    case transcriberUnavailable

    public var errorDescription: String? {
        switch self {
        case .unsupportedLocale(let identifier):
            return "Für „\(identifier)“ gibt es keine lokale Spracherkennung auf diesem Mac."
        case .transcriberUnavailable:
            return "Die lokale Spracherkennung ist auf diesem Mac nicht verfügbar."
        }
    }
}
