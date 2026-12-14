import AppKit
import SwiftUI
import Carbon.HIToolbox

/// The notes window: on top of everything, on every desktop and over full-screen apps, left out of screen capture,
/// and never taking the keyboard from what is being presented.
final class NotesPanel: NSPanel {
    /// Small enough to leave the desktop free; dragging an edge makes it bigger and is remembered.
    static let compact = NSSize(width: 360, height: 150)
    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.compact), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        leaveOutOfCapture()
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        hidesOnDeactivate = false; isReleasedWhenClosed = false; isExcludedFromWindowsMenu = true
        minSize = NSSize(width: 330, height: 110)
        title = "ClockCue"
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Right under the camera, so reading looks like looking at people, unless a place was saved that is still on a screen.
    func place() {
        if setFrameUsingName("compact"), NSScreen.screens.contains(where: { $0.visibleFrame.intersection(frame).width > 120 && $0.visibleFrame.intersection(frame).height > 60 }) {
            setFrameAutosaveName("compact"); return
        }
        if let s = NSScreen.main?.visibleFrame {
            setFrame(NSRect(x: s.midX - Self.compact.width / 2, y: s.maxY - Self.compact.height - 2, width: Self.compact.width, height: Self.compact.height), display: false)
        }
        setFrameAutosaveName("compact")
    }
}

/// Clicks and pointing work at once, though the window is never the active one.
final class FirstClickHost<V: View>: NSHostingView<V> {
    var pointed: (Bool) -> Void = { _ in }
    private var area: NSTrackingArea?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard area == nil else { return }
        area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area!)
    }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); if e.trackingArea === area { pointed(true) } }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); if e.trackingArea === area { pointed(false) } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Shortcuts that work while another app is in front. They need no permission.
@MainActor
final class Shortcuts {
    static let keys: [(name: String, code: Int)] = [("next", kVK_RightArrow), ("previous", kVK_LeftArrow), ("down", kVK_DownArrow), ("up", kVK_UpArrow), ("show", kVK_ANSI_N)]
    private var refs: [EventHotKeyRef?] = []
    private static var act: ((Int) -> Void)?

    /// Returns the names of shortcuts another app already holds.
    func start(_ act: @escaping (Int) -> Void) -> [String] {
        Self.act = act
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
            var id = EventHotKeyID()
            GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = Int(id.id)
            MainActor.assumeIsolated { Shortcuts.act?(n) }
            return noErr
        }, 1, &spec, nil, nil)
        return Self.keys.enumerated().compactMap { i, k in
            var ref: EventHotKeyRef?
            let s = RegisterEventHotKey(UInt32(k.code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x434C4B4E, id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
            return s == noErr ? nil : k.name
        }
    }
}
