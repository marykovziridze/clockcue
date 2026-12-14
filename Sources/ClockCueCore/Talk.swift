import Foundation

/// One talk: a folder holding talk.md and its slide pictures.
public struct Talk: Equatable, Sendable {
    public var title: String
    public var slides: [Slide]
    public init(title: String, slides: [Slide]) { self.title = title; self.slides = slides }
    /// No slide has a picture: a speech for a demo or a talk without a deck, where each part is a step.
    public var isSpeech: Bool { !slides.isEmpty && slides.allSatisfy { $0.image == nil } }
}

public struct Slide: Equatable, Sendable {
    public var title: String
    public var time: String
    public var image: String?
    public var blocks: [Block]
    public init(title: String, time: String = "", image: String? = nil, blocks: [Block] = []) {
        self.title = title; self.time = time; self.image = image; self.blocks = blocks
    }
    public var hasNotes: Bool { blocks.contains { !$0.lines.isEmpty } }
    /// The minute this slide should be finished by, when its time names a range ("5 to 35 min").
    /// "about 25 min" is a rough start, so it gives no end.
    public var endMinute: Int? {
        let n = time.split { !$0.isNumber }.compactMap { Int($0) }
        return n.count == 2 && n[1] > n[0] && !time.contains(":") ? n[1] : nil
    }
}

public struct Block: Equatable, Sendable {
    public var label: String
    public var lines: [Line]
    public init(label: String, lines: [Line]) { self.label = label; self.lines = lines }
}

/// Text may hold **bold**.
public enum Line: Equatable, Sendable {
    case paragraph(String), bullet(String)
    public var text: String { switch self { case .paragraph(let t), .bullet(let t): return t } }
}

/// talk.md:
///   # Talk title
///   ## Slide title
///   time: 0 to 5 min
///   image: slides/1.png
///   ### Say
///   A paragraph.
///   - A bullet
public enum TalkFile {
    public static func parse(_ text: String) -> Talk {
        var talk = Talk(title: "", slides: [])
        var body: [String] = [], header = false
        func close() {
            if !talk.slides.isEmpty { talk.slides[talk.slides.count - 1].blocks = blocks(body, joinLines: true) }
            body = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces), low = l.lowercased()
            if l == "##" || l.hasPrefix("## ") {
                close(); header = true
                talk.slides.append(Slide(title: l.dropFirst(2).trimmingCharacters(in: .whitespaces)))
            } else if talk.slides.isEmpty {
                if l.hasPrefix("# ") { talk.title = String(l.dropFirst(2)) }
            } else if header, low.hasPrefix("time:") {
                talk.slides[talk.slides.count - 1].time = l.dropFirst(5).trimmingCharacters(in: .whitespaces)
            } else if header, low.hasPrefix("image:") {
                talk.slides[talk.slides.count - 1].image = l.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else { header = false; body.append(l) }
        }
        close()
        return talk
    }

    /// Notes as typed: "### Label", "- point", and paragraphs. In a file a paragraph may run over several lines; in
    /// the editor every line stands on its own.
    public static func blocks(_ lines: [String], joinLines: Bool) -> [Block] {
        var out: [Block] = [], paragraph: [String] = []
        func add(_ l: Line) {
            if out.isEmpty { out.append(Block(label: "Say", lines: [])) }
            out[out.count - 1].lines.append(l)
        }
        func flush() { if !paragraph.isEmpty { add(.paragraph(paragraph.joined(separator: " "))) }; paragraph = [] }
        for raw in lines {
            let l = raw.trimmingCharacters(in: .whitespaces)
            let hashes = l.prefix { $0 == "#" }.count
            if l.isEmpty { flush() }
            else if (1...6).contains(hashes), l.dropFirst(hashes).first == " " {
                flush(); out.append(Block(label: l.dropFirst(hashes).trimmingCharacters(in: .whitespaces), lines: []))
            } else if let b = ["- ", "* ", "• ", "– "].first(where: l.hasPrefix) { flush(); add(.bullet(l.dropFirst(b.count).trimmingCharacters(in: .whitespaces))) }
            else { paragraph.append(escaped(l) ? String(l.dropFirst()) : l); if !joinLines { flush() } }
        }
        flush()
        return out
    }
    private static func escaped(_ l: String) -> Bool { l.first == "\\" && l.dropFirst().first.map { "#-*•–".contains($0) } == true && l.dropFirst(2).first.map { $0 == " " || $0 == "#" } == true }
    private static func one(_ s: String) -> String { s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) }

    /// The notes of one slide as text to edit; `blocks` reads them back.
    public static func text(_ blocks: [Block]) -> String {
        var out = ""
        for (n, b) in blocks.enumerated() {
            // What you say needs no heading when it comes first.
            if !(n == 0 && (b.label.isEmpty || b.label == "Say")) { out += "### \(b.label.isEmpty ? "Say" : one(b.label))\n" }
            for (i, l) in b.lines.enumerated() {
                switch l {
                case .bullet(let t): out += "- \(one(t))\n"
                case .paragraph(let t):
                    let t = one(t), clash = ["# ", "- ", "* ", "• ", "– "].contains(where: t.hasPrefix) || t.hasPrefix("##")
                    out += (clash ? "\\" : "") + t + "\n" + (i + 1 < b.lines.count ? "\n" : "")
                }
            }
            out += "\n"
        }
        return out.trimmingCharacters(in: .newlines)
    }

    public static func write(_ talk: Talk) -> String {
        var out = "# \(one(talk.title))\n"
        for s in talk.slides {
            out += "\n## \(one(s.title))\n"
            if !s.time.isEmpty { out += "time: \(one(s.time))\n" }
            if let i = s.image { out += "image: \(i)\n" }
            let t = text(s.blocks)
            // The blank line keeps notes that start with "time:" apart from the lines above.
            if !t.isEmpty { out += "\n\(t)\n" }
        }
        return out
    }
}

/// Where talks live: this Mac only, never a synced or shared folder.
public enum Library {
    public static var root: URL {
        if let p = ProcessInfo.processInfo.environment["CLOCKCUE_HOME"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ClockCue/Talks")
    }
    public static func folders(in root: URL = root) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return all.map(same)
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("talk.md").path) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    /// One spelling per folder, so that a new talk is found again in the list.
    private static func same(_ f: URL) -> URL { URL(fileURLWithPath: f.standardizedFileURL.path, isDirectory: true) }
    public static func load(_ folder: URL) -> Talk? {
        guard let t = try? String(contentsOf: folder.appendingPathComponent("talk.md"), encoding: .utf8) else { return nil }
        var talk = TalkFile.parse(t)
        if talk.title.isEmpty { talk.title = folder.lastPathComponent }
        return talk
    }
    /// A slide picture, only from inside the talk's own folder.
    public static func image(_ name: String, in folder: URL) -> URL? {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let u = folder.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        return u.path.hasPrefix(base) ? u : nil
    }
    public static func slug(_ title: String) -> String {
        let s = title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let joined = String(s).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "talk" : String(joined.prefix(60))
    }

    /// Saves a new talk. Nothing is ever overwritten, and a talk is complete on disk or not there at all.
    public static func create(_ talk: Talk, pictures: [Picture?], in root: URL = root) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let draft = root.appendingPathComponent(".new-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: draft) }
        try fm.createDirectory(at: draft.appendingPathComponent("slides"), withIntermediateDirectories: true)
        var talk = talk
        for i in talk.slides.indices {
            talk.slides[i].image = nil
            if pictures.indices.contains(i), let p = pictures[i] {
                let name = "slides/\(i + 1).\(p.ext)"
                try p.data.write(to: draft.appendingPathComponent(name))
                talk.slides[i].image = name
            }
        }
        try save(talk, to: draft)
        let name = slug(talk.title)
        var folder = root.appendingPathComponent(name), n = 2
        while fm.fileExists(atPath: folder.path) { folder = root.appendingPathComponent("\(name)-\(n)"); n += 1 }
        try fm.moveItem(at: draft, to: folder)
        return same(folder)
    }
    public static func save(_ talk: Talk, to folder: URL) throws {
        try TalkFile.write(talk).write(to: folder.appendingPathComponent("talk.md"), atomically: true, encoding: .utf8)
    }

    /// Every talk in one zip, to keep somewhere safe. Dropping the zip on the Library brings them back.
    public static func export(to zip: URL, from root: URL = root) throws {
        guard !folders(in: root).isEmpty else { throw IngestError("There are no talks to export yet.") }
        let part = zip.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: part) }
        try ditto(["-c", "-k", root.path, part.path])
        if FileManager.default.fileExists(atPath: zip.path) { _ = try FileManager.default.replaceItemAt(zip, withItemAt: part) }
        else { try FileManager.default.moveItem(at: part, to: zip) }
    }
    /// Adds the talks in an exported zip. Only talks and their own pictures are taken from it.
    public static func restore(_ zip: URL, into root: URL = root) throws -> [URL] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("clockcue-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try ditto(["-x", "-k", zip.path, tmp.path])
        let found = folders(in: tmp)
        guard !found.isEmpty else { throw IngestError("\(zip.lastPathComponent) holds no ClockCue talks.") }
        return try found.compactMap { f in
            guard let t = load(f) else { return nil }
            return try create(t, pictures: t.slides.map { s in
                guard let n = s.image, let u = image(n, in: f), let d = try? Data(contentsOf: u) else { return nil }
                return Picture(data: d, ext: u.pathExtension.lowercased())
            }, in: root)
        }
    }
    private static func ditto(_ args: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = args
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw IngestError("The zip could not be read or written.") }
    }
}

public struct Picture: Sendable {
    public var data: Data, ext: String
    public init(data: Data, ext: String) { self.data = data; self.ext = ext }
}
