import AppKit
import PDFKit

/// A written speech, cut into the part for each slide.
enum Notes {
    struct Part: Equatable { var number: Int?; var title = ""; var time = ""; var lines: [String] = [] }
    struct Speech: Equatable { var title = ""; var parts: [Part]; /// False when nothing in the text says where a slide starts.
        var split: Bool }

    static func text(of file: URL) throws -> String {
        let name = file.lastPathComponent
        switch file.pathExtension.lowercased() {
        case "pdf":
            guard let s = PDFDocument(url: file)?.string else { throw IngestError("\(name) could not be opened.") }
            return unwrapped(s)
        case "docx", "doc", "rtf", "odt":
            guard let a = try? NSAttributedString(url: file, options: [:], documentAttributes: nil) else { throw IngestError("\(name) could not be opened.") }
            return plain(a)
        default:
            var used = String.Encoding.utf8
            guard let s = (try? String(contentsOf: file, encoding: .utf8)) ?? (try? String(contentsOf: file, usedEncoding: &used)) else { throw IngestError("\(name) could not be read as text.") }
            return s
        }
    }

    /// A PDF ends every printed line. A line that reaches the right edge runs on into the next one.
    static func unwrapped(_ s: String) -> String {
        let lines = s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let edge = Double(lines.map(\.count).max() ?? 0) * 0.8
        var out: [String] = [], open = false
        for l in lines {
            let fresh = l.isEmpty || l.firstMatch(of: #/^(#|[-•–*]\s|\d{1,3}[.):]\s|(?i:slide|page|dia|folie|slayt|sayfa|pagina)\s*\d)/#) != nil
            if open, !fresh { out[out.count - 1] += " " + l } else { out.append(l) }
            open = l.count >= 40 && Double(l.count) >= edge
        }
        return out.joined(separator: "\n")
    }

    /// Word text with its bold kept as **bold** and its list marks as "- ".
    static func plain(_ a: NSAttributedString) -> String {
        var out: [String] = []
        let s = a.string as NSString
        s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: [.byParagraphs]) { text, r, _, _ in
            let text = text ?? ""
            let mark = text.range(of: #"^\s*([•◦▪⁃\-–·]|\d+[.)])\t+"#, options: .regularExpression)
            let skip = mark.map { text[$0].utf16.count } ?? 0
            let numbered = mark.map { text[$0].contains { $0.isNumber } } ?? false
            var body = "", bold = 0
            a.enumerateAttribute(.font, in: NSRange(location: r.location + skip, length: r.length - skip)) { f, part, _ in
                let t = s.substring(with: part).replacingOccurrences(of: "\u{2028}", with: " ")
                let core = t.trimmingCharacters(in: .whitespaces)
                if (f as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) == true, !core.isEmpty {
                    bold += core.count
                    body += t.replacingOccurrences(of: core, with: "**\(core)**")
                } else { body += t }
            }
            // A line that is bold from end to end is a heading, not emphasis.
            let whole = body.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            if bold > 0, bold >= whole.count - 1 { body = whole }
            let lead = mark == nil ? "" : numbered ? text[mark!].trimmingCharacters(in: .whitespaces) + " " : "- "
            out.append(lead + body.trimmingCharacters(in: .whitespaces))
        }
        return out.joined(separator: "\n")
    }

    static func read(_ text: String) -> Speech {
        let lines = text.replacingOccurrences(of: "\u{feff}", with: "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let marks: [(Int, Part)] = starts(lines)
        guard !marks.isEmpty else {
            let p = Part(number: 1, lines: lines)
            return Speech(parts: lines.contains { !$0.isEmpty } ? [p] : [], split: false)
        }
        var out = Speech(parts: [], split: true)
        for (n, m) in marks.enumerated() {
            var p = m.1
            var body = Array(lines[(m.0 + 1)..<(n + 1 < marks.count ? marks[n + 1].0 : lines.count)])
            while body.first?.isEmpty == true { body.removeFirst() }
            // Blank lines and a dividing line before the next slide belong to neither.
            while let l = body.last, l.isEmpty || l.wholeMatch(of: #/[-*_=]{3,}/#) != nil { body.removeLast() }
            if let f = body.first, f.lowercased().hasPrefix("time:") { p.time = f.dropFirst(5).trimmingCharacters(in: .whitespaces); body.removeFirst() }
            p.lines = body.map(label)
            out.parts.append(p)
        }
        // Words above the first slide: one short line is the document's title, anything more is kept with slide one.
        let before = lines[..<max(marks[0].0, 0)].filter { !$0.isEmpty }
        if before.count == 1, before[0].count <= 90 { out.title = before[0].trimmingCharacters(in: CharacterSet(charactersIn: "#* ")) }
        else if !before.isEmpty { out.parts[0].lines = before.map(label) + [""] + out.parts[0].lines }
        return out
    }

    /// "Say:" on its own line or in front of the words becomes a heading.
    private static func label(_ l: String) -> String {
        guard let m = l.firstMatch(of: #/^\**(?i:(say|then say|ask|answer|keep in mind|remember|reminder|note))\s*(?::\**|\**:|\**$)\s*(.*)$/#) else { return l }
        let name = m.1.prefix(1).uppercased() + m.1.dropFirst().lowercased()
        return "### \(name)" + (m.2.isEmpty ? "" : "\n\(m.2)")
    }

    private static func part(_ number: Int?, _ rest: String) -> Part {
        var t = rest.trimmingCharacters(in: CharacterSet(charactersIn: "#* :-–—|")), time = ""
        if let m = t.firstMatch(of: #/\s*[(\[]([^()\[\]]*\bmin[^()\[\]]*)[)\]]$/#) { time = String(m.1); t.removeSubrange(m.range) }
        return Part(number: number, title: t, time: time)
    }

    /// Where each slide's part starts. The clearest kind of mark in the text wins; kinds are never mixed.
    private static func starts(_ lines: [String]) -> [(Int, Part)] {
        func all(_ f: (String) -> Part?) -> [(Int, Part)] { lines.enumerated().compactMap { i, l in f(l).map { (i, $0) } } }
        // "Slide 3", "## Slide 3: The price", "Dia 3 - ..."
        let named = all { l in
            guard l.count <= 100, let m = l.firstMatch(of: #/^[#*\s]*(?i:slide|page|dia|folie|slayt|sayfa|pagina)\s*#?\s*(\d{1,3})\s*\**\s*(?:$|[:.)|\-–—(\[](.*)$)/#) else { return nil }
            let open = l.contains("(") && m.2?.contains("(") != true && m.2?.contains(")") == true
            return part(Int(m.1), (open ? "(" : "") + (m.2.map(String.init) ?? ""))
        }
        if !named.isEmpty { return named }
        for mark in ["## ", "# "] {
            let h = all { $0.hasPrefix(mark) ? part(nil, String($0.dropFirst(mark.count))) : nil }
            if h.count > 1 || (h.count == 1 && mark == "## ") { return h }
        }
        // "1. Welcome" counting up from one, each with words of its own underneath. A plain numbered list has none.
        var next = 1
        let counted = all { l in
            guard l.count <= 90, let m = l.firstMatch(of: #/^\**(\d{1,3})[.):]\s+(\S.*)$/#), Int(m.1) == next else { return nil }
            next += 1
            return part(next - 1, String(m.2))
        }
        if counted.count > 1, zip(counted, counted.dropFirst().map(\.0) + [lines.count]).allSatisfy({ c, end in lines[(c.0 + 1)..<end].contains { !$0.isEmpty } }) { return counted }
        // A line of dashes between slides.
        let cuts = lines.indices.filter { lines[$0].wholeMatch(of: #/[-*_=]{3,}/#) != nil }
        if !cuts.isEmpty { return [(-1, Part())] + cuts.filter { c in lines[(c + 1)...].contains { !$0.isEmpty } }.map { ($0, Part()) } }
        return []
    }

    static func blocks(_ p: Part) -> [Block] { TalkFile.blocks(p.lines.flatMap { $0.components(separatedBy: "\n") }, joinLines: false) }
}
