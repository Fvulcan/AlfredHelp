import AppKit
import SwiftUI

/// A floating panel that stays above the meeting window without ever taking
/// focus away from it.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayWindowController {

    private let panel: OverlayPanel
    private let model: AppModel
    private static let frameKey = "io.github.fvulcan.alfredhelp.overlay.frame"

    init(model: AppModel) {
        self.model = model

        panel = OverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 460),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "AlfredHelp"
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .managed]
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // Die beiden Spalten verlangen zusammen 540 Punkte – ein kleineres
        // Fenster zwingt SwiftUI zum Beschneiden der Panes.
        panel.minSize = NSSize(width: 560, height: 280)

        let hosting = NSHostingView(rootView: OverlayView(model: model))
        hosting.sizingOptions = []
        panel.contentView = hosting

        if let saved = UserDefaults.standard.string(forKey: Self.frameKey) {
            panel.setFrame(NSRectFromString(saved), display: false)
        } else {
            positionAtBottomRight()
        }
        applyPreferences()
    }

    func show() {
        panel.orderFrontRegardless()
        applyPreferences()
    }

    func hide() {
        saveFrame()
        panel.orderOut(nil)
    }

    /// Applies the settings that affect the window itself rather than its
    /// contents.
    func applyPreferences() {
        panel.alphaValue = CGFloat(model.settings.overlayOpacity)
        // Keeping the assistant out of screen shares is the whole point of a
        // panel like this during a Teams or Zoom call.
        panel.sharingType = model.settings.overlayHiddenFromScreenSharing ? .none : .readOnly
    }

    private func positionAtBottomRight() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: visible.maxX - size.width - 24,
            y: visible.minY + 24
        ))
    }

    private func saveFrame() {
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: Self.frameKey)
    }
}
