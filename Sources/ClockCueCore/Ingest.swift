import Foundation

/// Dropped files in, a talk out.
@MainActor
public enum Ingest {
    public struct Result { public var folder: URL; /// Something to look at, in plain words.
        public var remark: String? }

    private enum Kind { case deck(Source), speech(Source), written(Notes.Speech, title: String, pictures: Int) }

    public static func run(_ files: [URL], into root: URL = Library.root, progress: (String) -> Void = { _ in }) async throws -> Result {
        guard (1...2).contains(files.count) else { throw IngestError("Drop one deck and one speech at a time.") }
        var deck: Source?, notes: Source?, written: Notes.Speech?, title = "", remarks: [String] = []
        // A PDF beside a deck is the speech, so web pages are read first and upright PDF pages last.
        let upright = Set(files.filter { $0.pathExtension.lowercased() == "pdf" && Deck.isWritten($0) })
        func order(_ f: URL) -> Int { isPage(f) ? 0 : upright.contains(f) ? 2 : 1 }
        let alone = files.count == 1
        for f in files.sorted(by: { order($0) < order($1) }) {
            progress("Reading \(f.lastPathComponent)")
            switch try await read(f, isSpeech: deck != nil || alone && upright.contains(f), progress: progress) {
            case .deck(let s):
                if deck != nil { throw IngestError("Both files look like a deck. Drop the deck together with the speech.") }
                deck = s
            case .speech(let s):
                if notes != nil || written != nil { throw IngestError("Both files look like a speech. Drop the speech together with the deck.") }
                notes = s
            case .written(let w, let t, let left):
                if notes != nil || written != nil { throw IngestError("Both files look like a speech. Drop the speech together with the deck.") }
                written = w; title = w.title.isEmpty ? t : w.title
                if left > 0 { remarks.append(left == 1 ? "The picture on the page was left out." : "The \(left) pictures on the page were left out.") }
            }
        }
        let names = files.map { $0.deletingPathExtension().lastPathComponent }
        let items: [Source.Item]
        if let w = written { items = join(deck?.slides ?? [], w.parts.map { p in (p.number, Slide(title: p.title, time: p.time, blocks: Notes.blocks(p))) }) }
        else if let n = notes, let d = deck { items = join(d.slides, n.slides.map { (nil, $0.slide) }) }
        else { items = notes?.slides ?? deck?.slides ?? [] }
        guard !items.isEmpty else { throw IngestError("No slides or notes found in \(files.map(\.lastPathComponent).joined(separator: " and ")).") }
        let name = [deck?.title, notes?.title, title, names[0]].compactMap { $0 }.first { !$0.isEmpty } ?? "Talk"
        let folder = try Library.create(Talk(title: name, slides: items.map(\.slide)), pictures: items.map(\.picture), in: root)
        if let w = written, !w.split {
            if items.count > 1 { remarks.append("The speech doesn't say where each slide starts, so all of it is on slide 1. Put \"Slide 2\" and so on above each part and drop it again, or move the text here.") }
            else if deck == nil { remarks.append("This speech has no headings, so it is one long text to scroll. For steps, put a heading above each part and drop it again.") }
        }
        return Result(folder: folder, remark: remarks.isEmpty ? nil : remarks.joined(separator: " "))
    }

    private static func isPage(_ f: URL) -> Bool { ["html", "htm"].contains(f.pathExtension.lowercased()) }

    private static func read(_ f: URL, isSpeech: Bool, progress: (String) -> Void) async throws -> Kind {
        switch f.pathExtension.lowercased() {
        case "html", "htm":
            let page = try await OfflinePage.open(f)
            if try await page.web.evaluateJavaScript(Deck.isDeck) as? Bool == true { return .deck(try await Deck.html(page, name: f.lastPathComponent, progress: progress)) }
            if let s = try await SpeechPage.cards(page, base: f.deletingLastPathComponent()) { return .speech(s) }
            let w = try await SpeechPage.words(page)
            var speech = Notes.read(w.lines.joined(separator: "\n"))
            // The page has a title of its own, so a line above the first step is something to say.
            if !speech.title.isEmpty { speech.parts[0].lines.insert(contentsOf: [speech.title, ""], at: 0); speech.title = "" }
            guard !speech.parts.isEmpty else { throw IngestError("No words found in \(f.lastPathComponent).") }
            return .written(speech, title: w.title, pictures: w.pictures)
        case "pdf" where !isSpeech: return .deck(try Deck.pdf(f))
        case "pdf", "docx", "doc", "rtf", "odt", "txt", "md", "markdown", "text":
            return .written(Notes.read(try Notes.text(of: f)), title: f.deletingPathExtension().lastPathComponent, pictures: 0)
        case "ppt", "pptx", "key": throw IngestError("Save \(f.lastPathComponent) as PDF first, then drop the PDF.")
        case "pages": throw IngestError("Export \(f.lastPathComponent) to Word first, then drop that.")
        default: throw IngestError("ClockCue can't read \(f.lastPathComponent). Use HTML or PDF for the deck, and Word, text or Markdown for the speech.")
        }
    }

    /// Puts each part of the speech with its slide: by its number when it has one, else in order. Slides without
    /// notes and notes without a slide both stay visible as gaps; nothing is dropped or guessed.
    nonisolated static func join(_ deck: [Source.Item], _ parts: [(Int?, Slide)]) -> [Source.Item] {
        var out = deck, next = 0, beyond: [Int: Int] = [:]
        for (number, part) in parts {
            var i = number.map { $0 - 1 } ?? next
            if i < 0 { i = next }
            if i >= deck.count {
                if let seen = beyond[i] { i = seen }
                else { out.append(.init(slide: Slide(title: ""), picture: nil)); beyond[i] = out.count - 1; i = out.count - 1 }
            }
            next = max(next, number ?? (i + 1))
            if number == nil { next = i + 1 }
            if out[i].slide.title.isEmpty { out[i].slide.title = part.title }
            if out[i].slide.time.isEmpty { out[i].slide.time = part.time }
            // Notes written inside the deck give way to the speech.
            let fresh = deck.indices.contains(i) && out[i].slide.blocks == deck[i].slide.blocks
            out[i].slide.blocks = fresh ? part.blocks : out[i].slide.blocks + part.blocks
        }
        return out
    }
}

public extension Talk {
    /// Makes room at slide `i`: its notes and all later ones move one slide on.
    mutating func pushNotes(from i: Int) {
        guard slides.indices.contains(i) else { return }
        if slides[slides.count - 1].hasNotes { slides.append(Slide(title: "")) }
        for k in stride(from: slides.count - 1, to: i, by: -1) { slides[k].blocks = slides[k - 1].blocks; slides[k].time = slides[k - 1].time }
        slides[i].blocks = []; slides[i].time = ""
    }
    /// Closes a gap: when the slide before `i` has no notes, these and all later ones move one slide back.
    func canPullNotes(to i: Int) -> Bool { i > 0 && i < slides.count && !slides[i - 1].hasNotes && slides[i].hasNotes }
    mutating func pullNotes(from i: Int) {
        guard canPullNotes(to: i) else { return }
        for k in (i - 1)..<(slides.count - 1) { slides[k].blocks = slides[k + 1].blocks; slides[k].time = slides[k + 1].time }
        slides[slides.count - 1].blocks = []; slides[slides.count - 1].time = ""
        if let l = slides.last, l.image == nil, l.title.isEmpty { slides.removeLast() }
    }
}
