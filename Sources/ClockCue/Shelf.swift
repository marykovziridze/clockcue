import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ClockCueCore

/// All talks, and the one being looked at.
@MainActor @Observable
final class Shelf {
    struct Entry: Identifiable { var folder: URL, talk: Talk, added: Date; var id: URL { folder } }
    var entries: [Entry] = []
    var selected: URL? { didSet { showHiding = false } }
    /// The right side shows the hiding check in place of a talk.
    var showHiding = false
    let hiding: HidingLog
    var search = ""
    var progress: String?
    var message: String?
    var failed = false
    let root: URL
    var present: (URL) -> Void = { _ in }
    var changed: () -> Void = {}
    var removed: (URL) -> Void = { _ in }

    init(root: URL = Library.root, hiding: HidingLog? = nil) { self.root = root; self.hiding = hiding ?? HidingLog(); refresh(); selected = entries.first?.folder }

    var shown: [Entry] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? entries : entries.filter { e in
            e.talk.title.localizedStandardContains(q) || e.talk.slides.contains { s in s.title.localizedStandardContains(q) || s.blocks.contains { $0.lines.contains { $0.text.localizedStandardContains(q) } } }
        }
    }
    var current: Entry? { entries.first { $0.folder == selected } }

    func refresh() {
        entries = Library.folders(in: root).compactMap { f in
            guard let t = Library.load(f) else { return nil }
            let d = (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            return Entry(folder: f, talk: t, added: d ?? .distantPast)
        }.sorted { $0.added > $1.added }
        if current == nil { selected = entries.first?.folder }
    }
    func say(_ m: String?, failed: Bool = false) { message = m; self.failed = failed }

    func add(_ files: [URL]) {
        guard progress == nil, !files.isEmpty else { return }
        say(nil); search = ""
        progress = "Reading \(files[0].lastPathComponent)"
        Task {
            defer { progress = nil }
            do {
                if files.count == 1, files[0].pathExtension.lowercased() == "zip" {
                    let back = try Library.restore(files[0], into: root)
                    refresh(); selected = back.first
                    say(back.count == 1 ? "1 talk added." : "\(back.count) talks added.")
                } else {
                    let r = try await Ingest.run(files, into: root) { progress = $0 }
                    refresh(); selected = r.folder; say(r.remark)
                }
            } catch { say(error.localizedDescription, failed: true) }
        }
    }

    /// Every change is saved at once.
    func edit(_ folder: URL, _ change: (inout Talk) -> Void) {
        guard let i = entries.firstIndex(where: { $0.folder == folder }) else { return }
        var t = entries[i].talk
        change(&t)
        guard t != entries[i].talk else { return }
        do { try Library.save(t, to: folder); entries[i].talk = t; changed() }
        catch { say("Not saved: \(error.localizedDescription)", failed: true) }
    }
    func trash(_ folder: URL) {
        do {
            let title = entries.first { $0.folder == folder }?.talk.title ?? ""
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
            removed(folder); refresh(); say("\"\(title)\" is in the Trash.")
        } catch { say(error.localizedDescription, failed: true) }
    }
    func pick() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
        if p.runModal() == .OK { add(p.urls) }
    }
    func export() {
        let p = NSSavePanel(); p.allowedContentTypes = [.zip]; p.nameFieldStringValue = "ClockCue talks.zip"
        p.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard p.runModal() == .OK, let u = p.url else { return }
        do { try Library.export(to: u, from: root); say("Exported to \(u.lastPathComponent).") } catch { say(error.localizedDescription, failed: true) }
    }
}

struct LibraryView: View {
    @Bindable var shelf: Shelf
    @Environment(\.colorScheme) private var scheme
    @Local private var dropping = false
    private var ink: Ink { .of(scheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                list.frame(width: 270)
                ink.line.frame(width: 1)
                Group {
                    if shelf.showHiding { HidingView(log: shelf.hiding, ink: ink) }
                    else if let e = shelf.current { TalkDetail(shelf: shelf, entry: e, ink: ink).id(e.folder) } else { empty }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let t = shelf.progress ?? shelf.message {
                ink.line.frame(height: 1)
                HStack(spacing: 8) {
                    Text(t).font(.system(size: 13, weight: .medium)).foregroundStyle(shelf.failed && shelf.progress == nil ? ink.red : ink.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if shelf.progress == nil { Button("Close") { shelf.say(nil) }.buttonStyle(Press(ink: ink)) }
                }
                .padding(.horizontal, 16).padding(.vertical, 8).accessibilityElement(children: .combine)
            }
        }
        .background(ink.paper)
        .overlay { if dropping { Rectangle().strokeBorder(ink.ink, lineWidth: 3) } }
        .dropDestination(for: URL.self) { files, _ in shelf.add(files); return true } isTargeted: { dropping = $0 }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text("Drop a speech here, with its deck if you have one").font(.system(size: 20, weight: .bold)).foregroundStyle(ink.ink)
            Text("Speech: Word, PDF, HTML, text or Markdown. Deck: HTML or PDF.").font(.system(size: 14)).foregroundStyle(ink.grey)
        }
        .multilineTextAlignment(.center).padding(24)
    }

    private var list: some View {
        VStack(spacing: 0) {
            TextField("Search", text: $shelf.search).textFieldStyle(.plain).font(.system(size: 14)).autocorrectionDisabled()
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(ink.ink.opacity(0.06))).padding(12)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(shelf.shown) { e in
                        Button { shelf.selected = e.folder } label: { row(e) }.buttonStyle(.plain)
                            .accessibilityAddTraits(e.folder == shelf.selected && !shelf.showHiding ? .isSelected : [])
                    }
                    if shelf.shown.isEmpty, !shelf.entries.isEmpty {
                        Text("Nothing found.").font(.system(size: 13)).foregroundStyle(ink.grey).padding(12)
                    }
                }
                .padding(.horizontal, 8)
            }
            ink.line.frame(height: 1)
            HStack {
                Button("Add talk") { shelf.pick() }.disabled(shelf.progress != nil)
                Spacer()
                Button("Check hiding") { shelf.showHiding = true }
                Spacer()
                Button("Export all") { shelf.export() }.disabled(shelf.entries.isEmpty).opacity(shelf.entries.isEmpty ? 0.4 : 1)
            }
            .buttonStyle(Press(ink: ink)).padding(.horizontal, 10).frame(height: 44)
            ink.line.frame(height: 1)
            // The only Quit on screen: the app has no Dock icon and its menu bar icon opens no menu.
            HStack {
                Button("Quit ClockCue") { NSApp.terminate(nil) }
                Spacer()
            }
            .buttonStyle(Press(ink: ink)).padding(.horizontal, 10).frame(height: 36)
        }
    }

    private func row(_ e: Shelf.Entry) -> some View {
        HStack(spacing: 10) {
            Cover(image: Pictures.of(e.talk.slides.first { $0.image != nil }?.image, in: e.folder), steps: e.talk.isSpeech ? e.talk.slides.count : 0, ink: ink).frame(width: 72, height: 41)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.talk.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.ink).lineLimit(2)
                Text(e.added.formatted(.dateTime.day().month().year())).font(.system(size: 12)).foregroundStyle(ink.grey)
            }
            Spacer(minLength: 0)
        }
        .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(ink.ink.opacity(e.folder == shelf.selected && !shelf.showHiding ? 0.10 : 0)))
        .contentShape(Rectangle())
    }
}

struct Cover: View {
    let image: NSImage?, steps: Int, ink: Ink
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(ink.ink.opacity(0.06))
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
            else if steps > 0 { Dial(count: steps, index: 0, ink: ink).frame(width: 26, height: 26) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ink.line))
    }
}

/// Every slide beside what you say on it.
struct TalkDetail: View {
    let shelf: Shelf, entry: Shelf.Entry, ink: Ink
    private var speech: Bool { entry.talk.isSpeech }
    private var missing: Int { entry.talk.slides.filter { !$0.hasNotes }.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Title", text: Binding(get: { entry.talk.title }, set: { v in shelf.edit(entry.folder) { $0.title = v } }))
                        .textFieldStyle(.plain).font(.system(size: 20, weight: .bold)).foregroundStyle(ink.ink).autocorrectionDisabled()
                    if missing > 0 {
                        Text(missing == 1 ? "1 \(speech ? "step" : "slide") has no notes" : "\(missing) \(speech ? "steps" : "slides") have no notes").font(.system(size: 13, weight: .medium)).foregroundStyle(ink.red)
                    }
                }
                Button("Delete") { shelf.trash(entry.folder) }.buttonStyle(Press(ink: ink))
                Button { shelf.present(entry.folder) } label: {
                    Text("Present").font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.paper).padding(.horizontal, 18).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 8).fill(ink.ink)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20).frame(height: 68)
            ink.line.frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(entry.talk.slides.enumerated()), id: \.offset) { i, s in
                        if speech { step(i, s) } else { slide(i, s) }
                        ink.line.frame(height: 1)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    /// A part of a speech without slides: its name, which is what you see while you say it, and the words.
    private func step(_ i: Int, _ s: Slide) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(i + 1)").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(ink.ink).frame(width: 22, alignment: .trailing)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    TextField("Name this step", text: Binding(get: { s.title }, set: { v in edit(i) { $0.title = v } })).font(.system(size: 15, weight: .bold))
                    time(i, s).multilineTextAlignment(.trailing).frame(width: 120)
                }
                .textFieldStyle(.plain).autocorrectionDisabled().foregroundStyle(ink.ink)
                words(i, s)
            }
        }
        .padding(.vertical, 18)
    }

    private func time(_ i: Int, _ s: Slide) -> some View {
        TextField("Time", text: Binding(get: { s.time }, set: { v in edit(i) { $0.time = v } })).textFieldStyle(.plain).font(.system(size: 13)).autocorrectionDisabled()
    }

    private func words(_ i: Int, _ s: Slide) -> some View {
        ZStack(alignment: .topLeading) {
            NotesEditor(text: TalkFile.text(s.blocks), ink: ink) { t in edit(i) { $0.blocks = TalkFile.blocks(t.components(separatedBy: .newlines), joinLines: false) } }
                .frame(maxWidth: .infinity, alignment: .leading)
            if !s.hasNotes { Text("No notes").font(.system(size: 15, weight: .medium)).foregroundStyle(ink.red).allowsHitTesting(false) }
        }
    }

    private func slide(_ i: Int, _ s: Slide) -> some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                if let p = Pictures.of(s.image, in: entry.folder) {
                    Image(nsImage: p).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ink.line)).accessibilityLabel("Slide \(i + 1)")
                } else {
                    Text("No slide for these notes").font(.system(size: 13, weight: .medium)).foregroundStyle(ink.red)
                        .frame(maxWidth: .infinity).frame(height: 124).background(RoundedRectangle(cornerRadius: 6).strokeBorder(ink.line))
                }
                HStack(spacing: 6) {
                    Text("\(i + 1)").font(.system(size: 14, weight: .bold)).monospacedDigit()
                    time(i, s)
                }
                .foregroundStyle(ink.ink)
            }
            .frame(width: 220)
            VStack(alignment: .leading, spacing: 6) {
                words(i, s).frame(minHeight: 104, alignment: .top)
                HStack(spacing: 4) {
                    // Both move this slide's notes and every later one, so a gap closes or opens in one step.
                    Button("Move notes up") { shelf.edit(entry.folder) { $0.pullNotes(from: i) } }
                        .disabled(!entry.talk.canPullNotes(to: i)).opacity(entry.talk.canPullNotes(to: i) ? 1 : 0.35)
                    Button("Move notes down") { shelf.edit(entry.folder) { $0.pushNotes(from: i) } }
                        .disabled(!s.hasNotes).opacity(s.hasNotes ? 1 : 0.35)
                }
                .buttonStyle(Press(ink: ink)).padding(.leading, -6)
            }
        }
        .padding(.vertical, 18)
    }
    private func edit(_ i: Int, _ change: (inout Slide) -> Void) { shelf.edit(entry.folder) { if $0.slides.indices.contains(i) { change(&$0.slides[i]) } } }
}

/// A plain text box that grows with its words. It shows no menus, spelling bubbles or suggestions: macOS puts those
/// in windows of their own, and they would be seen in a screen share.
struct NotesEditor: NSViewRepresentable {
    let text: String, ink: Ink, changed: (String) -> Void

    final class Box: NSTextView {
        override func menu(for event: NSEvent) -> NSMenu? { nil }
        var ink: Ink = .light
        /// Headings and bold look like themselves; the marks that make them (### and **) fade back.
        func dress() {
            guard let t = textStorage else { return }
            let all = NSRange(location: 0, length: t.length), s = t.string, faded = NSColor(ink.tick)
            t.beginEditing()
            t.setAttributes([.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(ink.ink)], range: all)
            func each(_ pattern: String, _ f: (NSTextCheckingResult) -> Void) {
                try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines).enumerateMatches(in: s, range: all) { m, _, _ in m.map(f) }
            }
            each(#"^(#{1,6} )(.*)$"#) { m in
                t.addAttribute(.font, value: NSFont.systemFont(ofSize: 15, weight: .bold), range: m.range(at: 2))
                t.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
            }
            each(#"(\*\*)([^*\n]+)(\*\*)"#) { m in
                t.addAttribute(.font, value: NSFont.systemFont(ofSize: 15, weight: .bold), range: m.range(at: 2))
                for n in [1, 3] { t.addAttribute(.foregroundColor, value: faded, range: m.range(at: n)) }
            }
            t.endEditing()
            typingAttributes = [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(ink.ink)]
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var changed: (String) -> Void = { _ in }
        func textDidChange(_ n: Notification) {
            guard let v = n.object as? Box else { return }
            if !v.hasMarkedText() { v.dress() }
            v.invalidateIntrinsicContentSize()
            changed(v.string)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> Box {
        let v = Box(usingTextLayoutManager: false)
        v.delegate = context.coordinator
        v.isRichText = false; v.allowsUndo = true; v.drawsBackground = false
        v.font = .systemFont(ofSize: 15); v.textContainerInset = .zero; v.textContainer?.lineFragmentPadding = 0
        v.isContinuousSpellCheckingEnabled = false; v.isGrammarCheckingEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false
        v.isAutomaticTextCompletionEnabled = false; v.inlinePredictionType = .no; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticDataDetectionEnabled = false; v.isAutomaticLinkDetectionEnabled = false; v.writingToolsBehavior = .none
        v.isVerticallyResizable = true; v.isHorizontallyResizable = false; v.textContainer?.widthTracksTextView = true
        v.unregisterDraggedTypes()
        v.setAccessibilityLabel("Notes")
        return v
    }
    func updateNSView(_ v: Box, context: Context) {
        context.coordinator.changed = changed
        v.ink = ink; v.insertionPointColor = NSColor(ink.ink)
        // Leave the typing alone as long as it means the same as what is saved.
        if TalkFile.text(TalkFile.blocks(v.string.components(separatedBy: .newlines), joinLines: false)) != text {
            v.string = text; v.undoManager?.removeAllActions(withTarget: v)
        }
        if !v.hasMarkedText() { v.dress() }
    }
    func sizeThatFits(_ p: ProposedViewSize, nsView v: Box, context: Context) -> CGSize? {
        let w = p.width.map { $0.isFinite ? max($0, 50) : 600 } ?? 600
        guard let c = v.textContainer, let m = v.layoutManager else { return nil }
        c.size = NSSize(width: w, height: .greatestFiniteMagnitude)
        m.ensureLayout(for: c)
        return CGSize(width: w, height: max(ceil(m.usedRect(for: c).height), 20))
    }
}

/// The Library is a normal window, but like the notes it is left out of screen capture.
@MainActor
enum LibraryWindow {
    static func make(_ shelf: Shelf) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "ClockCue"; w.leaveOutOfCapture(); w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 760, height: 440)
        let h = NSHostingView(rootView: LibraryView(shelf: shelf)); h.sizingOptions = []
        w.contentView = h
        w.center(); w.setFrameAutosaveName("library")
        return w
    }
    /// Without this menu, copy, paste and undo have no keys. An app without a Dock icon never shows it.
    static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let top = NSMenuItem(), m = NSMenu(title: title)
            for i in items { m.addItem(withTitle: i.0, action: i.1, keyEquivalent: i.2) }
            top.submenu = m; bar.addItem(top)
        }
        add("ClockCue", [("Quit", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select all", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}
