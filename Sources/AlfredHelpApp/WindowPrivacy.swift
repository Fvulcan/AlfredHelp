import AppKit

/// Hält **jedes** Fenster der App aus Bildschirmaufnahmen heraus, solange die
/// Einstellung aktiv ist.
///
/// Es genügt nicht, das Overlay zu schützen: wer während eines Calls die
/// Einstellungen oder das Einrichtungsfenster öffnet, hätte sie sonst mitten in
/// der Bildschirmfreigabe stehen. Und neue Fenster entstehen zur Laufzeit, also
/// reicht ein einmaliges Setzen beim Start nicht.
///
/// `NSWindow.sharingType = .none` ist der von macOS vorgesehene Weg. Er wirkt
/// gegen ScreenCaptureKit – die Schnittstelle, die Teams, Zoom, Discord und
/// `screencapture` heute benutzen. Auf dem Bildschirm bleibt das Fenster für den
/// Nutzer selbst vollständig sichtbar.
@MainActor
enum WindowPrivacy {

    private static var isHidden = true
    private static var observer: NSObjectProtocol?

    /// Übernimmt die Einstellung und hält sie ab jetzt auch für später
    /// erzeugte Fenster durch.
    static func apply(hidden: Bool) {
        isHidden = hidden
        enforce()

        guard observer == nil else { return }
        // `didUpdate` feuert, wenn AppKit Fenster durchreicht – der einzige
        // Zeitpunkt, zu dem ein neu erzeugtes Fenster garantiert existiert.
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didUpdateNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { enforce() }
        }
    }

    /// Setzt den Zustand auf allen aktuellen Fenstern. Billig genug, um bei
    /// jedem Durchlauf zu laufen: gesetzt wird nur, was abweicht.
    private static func enforce() {
        let wanted: NSWindow.SharingType = isHidden ? .none : .readOnly
        for window in NSApplication.shared.windows where window.sharingType != wanted {
            window.sharingType = wanted
        }
    }

    /// Prüft, ob gerade wirklich jedes Fenster geschützt ist.
    /// Grundlage für den Selbsttest – eine Zusicherung ohne Nachweis ist wertlos.
    static var allWindowsProtected: Bool {
        NSApplication.shared.windows.allSatisfy { $0.sharingType == .none }
    }

    static var windowCount: Int { NSApplication.shared.windows.count }
}
