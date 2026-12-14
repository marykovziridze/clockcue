import AppKit
import SwiftUI
import ClockCueCore

/// `ClockCue --check <folder>`: tests the real window and draws it into pictures without ever putting it on screen.
@MainActor
enum Check {
    static var ok = true
    static func expect(_ what: String, _ pass: Bool) { print(pass ? "ok   " : "FAIL ", what); if !pass { ok = false } }

    static func run(into dir: URL) async -> Bool {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = UserDefaults(suiteName: "clockcue-check")!
        store.removePersistentDomain(forName: "clockcue-check")
        let m = Model(store: store)

        let p = NotesPanel()
        let host = FirstClickHost(rootView: NotesView(model: m))
        p.contentView = host
        expect("window is left out of capture", p.sharingType == .none)
        expect("window never takes the keyboard", !p.canBecomeKey && !p.canBecomeMain && p.styleMask.contains(.nonactivatingPanel))
        expect("window floats over full-screen apps", p.level == .statusBar && p.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        host.pointed = { m.pointed = $0 }
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame compact")
        p.place(); p.layoutIfNeeded(); try? await Task.sleep(for: .milliseconds(300))
        let screen = NSScreen.main!.frame, share = p.frame.width * p.frame.height / (screen.width * screen.height) * 100
        expect("window is compact: \(Int(p.frame.width)) x \(Int(p.frame.height)), \(String(format: "%.1f", share))% of the screen", p.frame.size == NotesPanel.compact && share < 4)
        expect("window sits centred at the top", abs(p.frame.midX - screen.midX) < 1 && NSScreen.main!.visibleFrame.maxY - p.frame.maxY < 4)
        expect("pointing is noticed while another app is active", host.trackingAreas.contains { $0.options.contains([.activeAlways, .mouseEnteredAndExited]) && $0.owner === host })
        expect("window was not shown", !p.isVisible)
        let keys = Shortcuts(), taken = keys.start { _ in }
        expect("all five shortcuts are free \(taken)", taken.isEmpty)

        guard m.count > 1 else { print("no talk to draw"); return false }
        m.go(-1); expect("stops at the first slide", m.index == 0)
        m.go(99); expect("stops at the last slide", m.index == m.count - 1)
        m.go(-99)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        m.toggleTimer(at: t0); m.toggleTimer(at: t0 + 60); m.toggleTimer(at: t0 + 500)
        expect("a pause does not count", m.elapsed(at: t0 + 530) == 90)
        m.startedAt = nil; m.banked = 0

        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            m.paper = 0.88
            let c = NotesPanel.compact
            for i in 0..<m.count { m.index = i; await draw("slide\(i + 1)-\(tag)", m, dark, c.width, c.height, dir) }
            m.index = 1
            m.pointed = true; await draw("pointed-\(tag)", m, dark, c.width, c.height, dir); await draw("smallest-\(tag)", m, dark, 330, 110, dir); m.pointed = false
            m.paper = Model.paperRange.lowerBound; await draw("clearest-\(tag)", m, dark, c.width, c.height, dir); m.paper = 0.88
            m.startedAt = t0; await draw("late-\(tag)", m, dark, c.width, c.height, dir, now: t0 + 36 * 60); m.startedAt = nil
            m.textSize = 22; await draw("large-\(tag)", m, dark, 640, 300, dir); m.textSize = 15
            let empty = Model(store: store, root: dir.appendingPathComponent("none"))
            await draw("empty-\(tag)", empty, dark, c.width, c.height, dir)
        }
        await desktop(m, dir)
        await library(m, dir)
        await speech(store, dir)
        // Scrolling by shortcut, measured on the real scroll view.
        m.index = 1
        let w = window(AnyView(NotesView(model: m)), NotesPanel.compact.width, NotesPanel.compact.height)
        try? await Task.sleep(for: .milliseconds(300))
        func find(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(find).first }
        if let s = find(w.contentView!) {
            let a = s.contentView.bounds.minY
            m.scroll(1); try? await Task.sleep(for: .milliseconds(700)); let b = s.contentView.bounds.minY
            m.scroll(1); try? await Task.sleep(for: .milliseconds(700)); let b2 = s.contentView.bounds.minY
            for _ in 0..<4 { m.scroll(-1); try? await Task.sleep(for: .milliseconds(500)) }
            let c = s.contentView.bounds.minY
            expect("notes scroll down and back up (\(Int(a)) \(Int(b)) \(Int(b2)) \(Int(c)))", b > a && b2 >= b && abs(c - a) < 1)
            m.scroll(1); try? await Task.sleep(for: .milliseconds(500)); m.go(1); try? await Task.sleep(for: .milliseconds(500))
            expect("a new slide starts at the top", abs((find(w.contentView!)?.contentView.bounds.minY ?? -99) - a) < 1)
        } else { expect("notes can scroll", false) }
        return ok
    }

    /// The Library with the real talks, then with a copy that has a gap, then empty.
    static func library(_ m: Model, _ dir: URL) async {
        let scratch = dir.appendingPathComponent("shelf"); try? FileManager.default.removeItem(at: scratch)
        try? FileManager.default.copyItem(at: m.root, to: scratch)
        let s = Shelf(root: scratch)
        let w = LibraryWindow.make(s)
        expect("Library is left out of capture and not shown", w.sharingType == .none && !w.isVisible)
        func shot(_ name: String, _ dark: Bool, _ shelf: Shelf, _ width: Double = 1000, _ height: Double = 680) async {
            let win = window(AnyView(LibraryView(shelf: shelf).environment(\.colorScheme, dark ? .dark : .light)), width, height), host = win.contentView!
            try? await Task.sleep(for: .milliseconds(400))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
        }
        await shot("library-light", false, s); await shot("library-dark", true, s); await shot("library-small", false, s, 760, 440)
        guard let f = s.selected, let full = s.current?.talk else { expect("a talk is selected", false); return }
        s.edit(f) { $0.pushNotes(from: 1) }
        expect("a change is on disk at once", Library.load(f) == s.current?.talk && s.current?.talk != full)
        s.say("The speech doesn't say where each slide starts, so all of it is on slide 1.")
        await shot("library-gap", false, s)
        s.edit(f) { $0.pullNotes(from: 2) }
        expect("closing the gap gives the same talk back", s.current?.talk == full)

        // Typing in the real text box, by the same route as the keyboard.
        s.say(nil)
        let win = window(AnyView(LibraryView(shelf: s)), 1000, 680)
        try? await Task.sleep(for: .milliseconds(400))
        func boxes(_ v: NSView) -> [NotesEditor.Box] { (v as? NotesEditor.Box).map { [$0] } ?? v.subviews.flatMap(boxes) }
        if let b = boxes(win.contentView!).first {
            let tall = b.frame.height
            b.setSelectedRange(NSRange(location: (b.string as NSString).length, length: 0))
            b.insertText("\n### Ask\n- Typed **here**?\n- ", replacementRange: b.selectedRange())
            try? await Task.sleep(for: .milliseconds(300))
            let typed = Library.load(f)?.slides[0].blocks.last
            expect("typed notes are saved", typed?.lines.contains(.bullet("Typed **here**?")) == true)
            expect("an unfinished line stays in the box", b.string.hasSuffix("- "))
            expect("the box grows with the text", b.frame.height > tall)
            expect("no pop-up menu in the box", b.menu(for: NSEvent()) == nil)
        } else { expect("text box found", false) }
        s.search = "typed"; expect("search looks inside notes", s.shown.contains { $0.folder == f })
        s.search = "zzqx"; expect("search can find nothing", s.shown.isEmpty); s.search = ""

        let none = Shelf(root: dir.appendingPathComponent("none"))
        await shot("library-empty", false, none)
        none.say("Save talk.pptx as PDF first, then drop the PDF.", failed: true); await shot("library-error", true, none)
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A speech without slides: named steps, and one long text.
    static func speech(_ store: UserDefaults, _ dir: URL) async {
        let root = dir.appendingPathComponent("speech"); try? FileManager.default.removeItem(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let text = "# Feeding time\n\n## Open the cupboard (0 to 1 min)\nGood evening. This is the cupboard, and it is closed. Watch what happens when I sit in front of it and say nothing at all.\n\n## Look at the bowl\nNow I look at the bowl, then at you, then at the bowl again.\nAsk:\n- Do you see the **bottom** of it?\n\n## Walk away\nAnd when it is full, I leave."
        var made: [URL] = []
        for (name, t) in [("steps.md", text), ("long.txt", "Good evening.\n\nThis is the cupboard, and it is closed. Watch what happens when I sit in front of it and say nothing at all.\n\nNow I look at the bowl, then at you.")] {
            let f = dir.appendingPathComponent(name); try? t.write(to: f, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: f) }
            if let r = try? await Ingest.run([f], into: root) { made.append(r.folder) }
        }
        guard made.count == 2 else { expect("speeches without slides are read", false); return }
        let m = Model(store: store, root: root), c = NotesPanel.compact
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            m.open(made[0]); await draw("speech-1-\(tag)", m, dark, c.width, c.height, dir)
            m.go(1); await draw("speech-2-\(tag)", m, dark, c.width, c.height, dir)
            m.pointed = true; await draw("speech-smallest-\(tag)", m, dark, 330, 110, dir); m.pointed = false
            m.open(made[1]); await draw("speech-long-\(tag)", m, dark, c.width, c.height, dir)
        }
        m.open(made[0]); m.go(2)
        expect("a speech without slides has steps to turn", m.talk?.isSpeech == true && m.index == 2 && m.slide?.title == "Walk away")
        let s = Shelf(root: root); s.selected = made[0]
        for dark in [false, true] {
            let win = window(AnyView(LibraryView(shelf: s).environment(\.colorScheme, dark ? .dark : .light)), 1000, 680), host = win.contentView!
            try? await Task.sleep(for: .milliseconds(400))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("library-speech-\(dark ? "dark" : "light").png"))
        }
    }

    /// The notes at true scale on this Mac's screen, with the current slide presented full screen behind them.
    static func desktop(_ m: Model, _ dir: URL) async {
        guard let f = m.folder, let n = m.slide?.image, let u = Library.image(n, in: f), let i = NSImage(contentsOf: u), let s = NSScreen.main else { return }
        let w = s.frame.width, h = s.frame.height, c = NotesPanel.compact
        let v = ZStack(alignment: .top) {
            Color.black
            Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(width: w, height: h)
            NotesView(model: m).frame(width: c.width, height: c.height).padding(.top, s.frame.maxY - s.visibleFrame.maxY + 2)
        }.environment(\.colorScheme, .light)
        let win = window(AnyView(v), w, h), host = win.contentView!
        try? await Task.sleep(for: .milliseconds(400))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("desktop.png"))
    }

    static func window(_ v: AnyView, _ w: Double, _ h: Double) -> NSWindow {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = NSHostingView(rootView: v.frame(width: w, height: h)); win.layoutIfNeeded()
        return win
    }

    /// Draws the notes over a busy page, half white and half black, so the see-through paper is judged at its worst.
    static func draw(_ name: String, _ m: Model, _ dark: Bool, _ w: Double, _ h: Double, _ dir: URL, now: Date? = nil) async {
        let back = HStack(spacing: 0) {
            ForEach(0..<2) { n in
                Text(String(repeating: "Page behind the notes. ", count: 200)).font(.system(size: 14))
                    .foregroundStyle(n == 0 ? .black : .white).frame(width: (w + 40) / 2, height: h + 40).background(n == 0 ? .white : .black).clipped()
            }
        }
        let v = ZStack { back; NotesView(model: m, now: now).frame(width: w, height: h) }.environment(\.colorScheme, dark ? .dark : .light)
        let win = window(AnyView(v), w + 40, h + 40), host = win.contentView!
        try? await Task.sleep(for: .milliseconds(250))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { expect("draw \(name)", false); return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
