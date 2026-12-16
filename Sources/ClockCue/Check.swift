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
        var hidden = 0, opened = 0
        let host = FirstClickHost(rootView: NotesView(model: m, library: { opened += 1 }, hide: { hidden += 1 }))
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
        dragging(p, m)
        // Buttons answer only in an open window, so it opens far outside every screen.
        let home = p.frame
        p.setFrameOrigin(NSPoint(x: -9000, y: -9000)); p.orderFrontRegardless(); m.go(-99); m.pointed = true
        try? await Task.sleep(for: .milliseconds(400))
        func click(_ at: NSPoint) async {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                p.sendEvent(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        let open = p.frame
        await click(NSPoint(x: 64, y: 15)); expect("a click on the arrow turns the slide", m.index == 1 || m.count < 2)
        for x in [88.0, 100, 112] { await click(NSPoint(x: x, y: 15)) }
        expect("a miss beside the arrows opens nothing", opened == 0 && hidden == 0)
        await click(NSPoint(x: 282, y: 15)); expect("a click on Library opens it", opened == 1)
        await click(NSPoint(x: 322, y: 15)); expect("a click on Hide hides the window and does not resize it", hidden == 1 && p.frame == open)
        p.orderOut(nil); m.pointed = false; m.go(-99); p.setFrame(home, display: false)
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame compact")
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
        await hiding(p, dir)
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

    /// Presses, drags and lets go on the real window, which stays off screen.
    static func dragging(_ p: NotesPanel, _ m: Model) {
        p.controlsShown = { m.pointed }
        let home = p.frame, t0 = m.startedAt
        func drag(_ at: NSPoint, _ dx: Double, _ dy: Double) -> NSRect {
            p.setFrame(home, display: true)
            let start = NSPoint(x: home.minX + at.x, y: home.minY + at.y)
            func send(_ t: NSEvent.EventType, _ k: Double) {
                p.pointer = { NSPoint(x: start.x + dx * k, y: start.y + dy * k) }
                p.sendEvent(NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            send(.leftMouseDown, 0); send(.leftMouseDragged, 0.5); send(.leftMouseDragged, 1); send(.leftMouseUp, 1)
            return p.frame
        }
        let w = home.width, h = home.height, moved = home.offsetBy(dx: 80, dy: -60)
        expect("dragging the notes moves the window", drag(NSPoint(x: w * 0.7, y: h / 2), 80, -60) == moved)
        expect("dragging the slide picture moves the window", drag(NSPoint(x: 40, y: h - 30), 80, -60) == moved)
        expect("a tiny slip does not move it", drag(NSPoint(x: w * 0.7, y: h / 2), 2, 1) == home)
        expect("the bottom right corner resizes", drag(NSPoint(x: w - 8, y: 8), 100, -50) == NSRect(x: home.minX, y: home.minY - 50, width: w + 100, height: h + 50))
        expect("the left edge resizes", drag(NSPoint(x: 2, y: h / 2), -40, 0) == NSRect(x: home.minX - 40, y: home.minY, width: w + 40, height: h))
        let small = drag(NSPoint(x: 2, y: h / 2), 900, 0)
        expect("it stops at the smallest size, the other side in place", small.width == p.minSize.width && small.maxX == home.maxX)
        m.pointed = true
        expect("dragging the slider leaves the window alone", drag(NSPoint(x: w * 0.7, y: 15), 30, 0) == home)
        m.pointed = false
        expect("dragging never starts the timer", m.startedAt == t0)
        p.setFrame(home, display: true); p.pointer = { NSEvent.mouseLocation }
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame compact")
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

    /// The hiding check, judged on made-up screens drawn from its real test windows: every way to fail has to be caught.
    static func hiding(_ notes: NotesPanel, _ dir: URL) async {
        let s = NSScreen.main!, q = Hider.squares(on: s.visibleFrame, avoiding: notes.frame), right = NSRect(x: q.midX, y: q.minY, width: q.width / 2, height: q.height)
        let plate = Hider.window(.plate, q, columns: 2, level: 1), probe = Hider.window(.hidden, right, level: 2), under = Hider.window(.plate, notes.frame, level: 0)
        expect("the test window hides by the same setting as the notes", probe.sharingType == notes.sharingType && probe.sharingType == .none && plate.sharingType != .none && under.sharingType != .none)
        expect("test windows were not shown", ![plate, probe, under].contains { $0.isVisible })
        expect("the squares stay clear of the notes", !q.intersects(notes.frame) && s.frame.contains(q) && !Hider.squares(on: s.visibleFrame, avoiding: q).intersects(q))
        let cover = Hider.window(.hidden, notes.frame, level: 0), scene = Hider.scene(display: 0, screen: s.frame, squares: q, notes: notes.frame)

        struct Fault { var probe = 0.0, notes = 0.0, plate = true, box = false, from = 0, to = 99 }
        func picture(_ f: Fault, _ n: Int, _ k: Double) -> CGContext {
            let w = Int(s.frame.width * k), h = Int(s.frame.height * k)
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.scaleBy(x: k, y: k)
            // A striped desktop that keeps moving.
            for x in stride(from: 0.0, to: s.frame.width, by: 30) { c.setFillColor(gray: Int(x / 30 + Double(n)) % 3 == 0 ? 0.2 : 0.8, alpha: 1); c.fill(CGRect(x: x, y: 0, width: 30, height: s.frame.height)) }
            func put(_ w: NSPanel, _ a: Double) {
                guard a > 0, let v = w.contentView as? MarkView else { return }
                v.inverted = n % 2 == 1
                let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
                c.saveGState(); c.setAlpha(a); c.draw(rep.cgImage!, in: w.frame.offsetBy(dx: -s.frame.minX, dy: -s.frame.minY)); c.restoreGState()
            }
            let on = (f.from...f.to).contains(n)
            put(under, 1); if f.plate || !on { put(plate, 1) }
            if on { put(probe, f.probe); put(cover, f.notes); if f.box { c.setFillColor(gray: 0, alpha: 1); c.fill(right) } }
            return c
        }
        func verdict(_ f: Fault, frames: Int = 14, scale k: Double = 1) -> Hiding.Verdict {
            var j = Hiding.Judge(scene)
            for n in 0..<frames { let c = picture(f, n, k); j.add(.init(base: UnsafeRawPointer(c.data!), width: c.width, height: c.height, rowBytes: c.bytesPerRow)) }
            return j.verdict
        }
        for k in [1.0, 2.0, 0.75] { expect("hidden is seen as hidden at scale \(k)", verdict(Fault(), scale: k) == .hidden) }
        expect("a visible test window is caught", verdict(Fault(probe: 1)) == .visible)
        expect("a visible notes window is caught", verdict(Fault(notes: 1)) == .visible)
        expect("a faint trace of the notes is caught", verdict(Fault(notes: 0.2)) == .visible)
        expect("notes that flash up in one picture are caught", verdict(Fault(notes: 1, from: 6, to: 6)) == .visible)
        expect("a blank box is not called hidden", verdict(Fault(box: true)) == .blank)
        expect("no normal square means no answer", verdict(Fault(plate: false)) == .unsure)
        expect("losing the normal square halfway means no answer", verdict(Fault(plate: false, from: 9, to: 13)) == .unsure)
        expect("too few pictures mean no answer", verdict(Fault(), frames: 4) == .unsure)
        let png = NSBitmapImageRep(cgImage: picture(Fault(probe: 1), 0, 1).makeImage()!)
        try? png.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("hiding-made-up-screen.png"))

        // The record of calls, with apps that are made up.
        let name = "clockcue-check-hiding", d = UserDefaults(suiteName: name)!; d.removePersistentDomain(forName: name)
        defer { d.removePersistentDomain(forName: name) }
        let log = HidingLog(store: d, macOS: "27.2", clockcue: "1"), teams = HidingLog.App(id: "t", name: "Teams", product: "Teams", version: "1"), zoom = HidingLog.App(id: "z", name: "Zoom", product: "Zoom", version: "7")
        let meet = HidingLog.App(id: "s", name: "Google Meet in Safari", product: "Safari", version: "27"), new = HidingLog.App(id: "c", name: "Google Meet in Chrome", product: "Chrome", version: "9")
        log.record(teams, hidden: true); log.record(zoom, hidden: false); log.record(meet, hidden: true)
        expect("confirmed calls are remembered", HidingLog(store: d, macOS: "27.2", clockcue: "1").calls == log.calls && log.calls.count == 3)
        func settle(_ l: HidingLog) async { l.run(); for _ in 0..<40 where l.running { try? await Task.sleep(for: .milliseconds(25)) } }
        log.check = { (.hidden, nil) }; await settle(log); expect("a good check is kept", log.last?.verdict == .hidden && log.problem == nil)
        let shelf = Shelf(root: dir.appendingPathComponent("none"), hiding: log); shelf.showHiding = true
        func shot(_ n: String, _ dark: Bool, _ width: Double = 1000, _ height: Double = 680) async {
            let win = window(AnyView(LibraryView(shelf: shelf).environment(\.colorScheme, dark ? .dark : .light)), width, height), host = win.contentView!
            try? await Task.sleep(for: .milliseconds(200))
            log.apps = [teams, zoom, HidingLog.App(id: "s", name: meet.name, product: "Safari", version: "28"), new]
            try? await Task.sleep(for: .milliseconds(300))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(n + ".png"))
        }
        await shot("hiding-light", false); await shot("hiding-dark", true); await shot("hiding-small", false, 760, 440)
        log.last = .init(verdict: .visible, date: Date(), macOS: "27.2", clockcue: "1"); await shot("hiding-visible", false)
        log.check = { (.permission, nil) }; await settle(log)
        expect("a failed check wipes the old answer", log.last == nil && log.problem != nil && HidingLog(store: d, macOS: "27.2", clockcue: "1").last == nil)
        await shot("hiding-permission", false)
        shelf.selected = shelf.selected; expect("picking a talk leaves the hiding page", !shelf.showHiding)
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
