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

    /// The row of buttons is showing: a drag there belongs to the buttons and the slider.
    var controlsShown: () -> Bool = { false }
    /// Where the pointer is on the screen. Tests put their own here.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    static let edge = 6.0, corner = 18.0, controls = 30.0
    private struct Grab { let from: NSPoint, frame: NSRect, x: Int, y: Int, fixed: Bool; var moving = false }
    private var grab: Grab?

    /// Which sides a press at this point takes hold of: -1 left or bottom, 1 right or top, 0 none.
    static func sides(_ p: NSPoint, in s: NSSize) -> (x: Int, y: Int) {
        func side(_ v: Double, _ length: Double, _ reach: Double) -> Int { v < reach ? -1 : v > length - reach ? 1 : 0 }
        let wide = (side(p.x, s.width, corner), side(p.y, s.height, corner))
        if wide.0 != 0 && wide.1 != 0 { return wide }
        return (side(p.x, s.width, edge), side(p.y, s.height, edge))
    }

    /// Drag anywhere to move, an edge or corner to resize. Handled here, before the views, so it works over the notes too
    /// and while another app is active. A press without a drag still reaches the buttons.
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            let p = e.locationInWindow, s = Self.sides(p, in: frame.size)
            grab = Grab(from: pointer(), frame: frame, x: s.x, y: s.y, fixed: controlsShown() && p.y < Self.controls)
            if s.x == 0 && s.y == 0 { super.sendEvent(e) }
        case .leftMouseDragged:
            guard var g = grab else { return super.sendEvent(e) }
            let now = pointer(), dx = now.x - g.from.x, dy = now.y - g.from.y
            if g.x != 0 || g.y != 0 { setFrame(resized(g.frame, g.x, g.y, dx, dy), display: true); return }
            if g.fixed { return super.sendEvent(e) }
            if !g.moving {
                guard hypot(dx, dy) > 3 else { return }
                g.moving = true; grab = g
            }
            setFrameOrigin(NSPoint(x: g.frame.minX + dx, y: g.frame.minY + dy))
        case .leftMouseUp:
            let g = grab; grab = nil
            guard let g, g.moving || g.x != 0 || g.y != 0 else { return super.sendEvent(e) }
            saveFrame(usingName: "compact")
            // Let go far outside, so a button the drag started on is released without being pressed.
            if g.moving, let away = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -9999, y: -9999), modifierFlags: [], timestamp: e.timestamp,
                                                       windowNumber: windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: 1, pressure: 0) { super.sendEvent(away) }
        default: super.sendEvent(e)
        }
    }
    /// The side across from the one being dragged stays where it is, also at the smallest size.
    private func resized(_ f: NSRect, _ x: Int, _ y: Int, _ dx: Double, _ dy: Double) -> NSRect {
        let w = max(minSize.width, f.width + Double(x) * dx), h = max(minSize.height, f.height + Double(y) * dy)
        return NSRect(x: x < 0 ? f.maxX - w : f.minX, y: y < 0 ? f.maxY - h : f.minY, width: w, height: h)
    }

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
