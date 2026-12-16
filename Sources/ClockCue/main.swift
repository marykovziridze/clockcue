import AppKit
import SwiftUI
import ClockCueCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()
    let shelf = Shelf()
    lazy var library = LibraryWindow.make(shelf)
    var before: NSRunningApplication?
    let panel = NotesPanel()
    let shortcuts = Shortcuts()
    var item: NSStatusItem?
    var watch: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let host = FirstClickHost(rootView: NotesView(model: model, library: { [weak self] in self?.openLibrary() },
            add: { [weak self] f in self?.openLibrary(); self?.shelf.add(f) }, hide: { [weak self] in self?.panel.orderOut(nil); self?.model.pointed = false }))
        host.pointed = { [weak self] in self?.model.pointed = $0 }
        panel.contentView = host
        panel.controlsShown = { [weak self] in self.map { $0.model.pointed || $0.model.slide == nil } ?? false }
        panel.place()
        // The menu bar is part of a shared screen, so the icon doesn't name the app and opens no menu: it shows or hides the notes.
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        i.button?.image = Self.glyph; i.button?.target = self; i.button?.action = #selector(toggle)
        i.button?.setAccessibilityLabel("Show or hide notes")
        item = i
        let taken = shortcuts.start { [weak self] n in self?.pressed(n) }
        if !taken.isEmpty { model.message = "Another app uses these shortcuts: \(taken.joined(separator: ", "))." }
        watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.model.reloadIfChanged() } }
        NSApp.mainMenu = LibraryWindow.menu()
        shelf.present = { [weak self] in self?.present($0) }
        shelf.hiding.check = { [weak self] in guard let self else { return (.unsure, nil) }; return await Hider.run(self.panel) }
        shelf.changed = { [weak self] in self?.model.reloadIfChanged() }
        shelf.removed = { [weak self] f in self?.model.close(f); self?.model.refresh() }
        openLibrary()
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { openLibrary(); return false }
    func openLibrary() {
        if let f = NSWorkspace.shared.frontmostApplication, f != .current { before = f }
        shelf.refresh()
        library.makeKeyAndOrderFront(nil); NSApp.activate()
    }
    /// The Library steps aside, the notes come up, and the app you were in gets the keyboard back.
    func present(_ f: URL) {
        model.refresh(); model.open(f)
        library.orderOut(nil); panel.orderFrontRegardless(); before?.activate()
    }
    @objc func toggle() { if panel.isVisible { panel.orderOut(nil) } else { panel.orderFrontRegardless() } }
    func pressed(_ n: Int) {
        switch n {
        case 0: model.go(1)
        case 1: model.go(-1)
        case 2: model.scroll(1)
        case 3: model.scroll(-1)
        default: toggle()
        }
    }
    /// The app icon's outline, a square with one sharp corner, and clock hands. ClockOffice's family, with a shape of its own.
    static let glyph: NSImage = {
        let i = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            NSColor.black.setStroke()
            let a = 2.75, b = 17.25, r = 4.75, p = NSBezierPath()
            p.move(to: NSPoint(x: a, y: a)); p.line(to: NSPoint(x: b - r, y: a))
            p.appendArc(withCenter: NSPoint(x: b - r, y: a + r), radius: r, startAngle: 270, endAngle: 0)
            p.appendArc(withCenter: NSPoint(x: b - r, y: b - r), radius: r, startAngle: 0, endAngle: 90)
            p.appendArc(withCenter: NSPoint(x: a + r, y: b - r), radius: r, startAngle: 90, endAngle: 180)
            p.close()
            p.move(to: NSPoint(x: 10, y: 14)); p.line(to: NSPoint(x: 10, y: 10)); p.line(to: NSPoint(x: 12.9, y: 8.3))
            p.lineWidth = 1.5; p.lineCapStyle = .round; p.lineJoinStyle = .miter; p.stroke()
            return true
        }
        i.isTemplate = true
        return i
    }()
}

let args = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate: AppDelegate?
if args.count >= 3, args[1] == "--import" {
    delegate = nil
    Task { @MainActor in
        do {
            let r = try await Ingest.run(args.dropFirst(2).map { URL(fileURLWithPath: $0) })
            print(r.folder.path); if let m = r.remark { print(m) }
            exit(0)
        } catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
    }
} else if args.count >= 3, args[1] == "--look" {
    delegate = nil
    Task { @MainActor in print(await Looker.run(args[2]).rawValue); exit(0) }
} else if args.count >= 3, args[1] == "--check" {
    delegate = nil
    Task { @MainActor in exit(await Check.run(into: URL(fileURLWithPath: args[2])) ? 0 : 1) }
} else if args.count >= 3, args[1] == "--demo" {
    delegate = nil
    Task { @MainActor in exit(await Demo.run(into: URL(fileURLWithPath: args[2])) ? 0 : 1) }
} else {
    delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
}
app.run()
