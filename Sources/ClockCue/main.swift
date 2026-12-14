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
            add: { [weak self] f in self?.openLibrary(); self?.shelf.add(f) }, hide: { [weak self] in self?.panel.orderOut(nil); self?.model.pointed = false }, quit: { NSApp.terminate(nil) }))
        host.pointed = { [weak self] in self?.model.pointed = $0 }
        panel.contentView = host
        panel.place()
        // The menu bar is part of a shared screen, so the icon says nothing and opens no menu: it shows or hides the notes.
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
    static let glyph: NSImage = {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let c = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 2.5, width: 13, height: 13)); c.lineWidth = 1.5; c.stroke()
            let h = NSBezierPath(); h.move(to: NSPoint(x: 9, y: 12.5)); h.line(to: NSPoint(x: 9, y: 9)); h.line(to: NSPoint(x: 11.5, y: 7.5))
            h.lineWidth = 1.5; h.lineCapStyle = .round; h.stroke()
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
