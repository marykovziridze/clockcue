import AppKit
import PDFKit

/// What a file gave: slides with their picture, their notes, or both.
struct Source {
    struct Item { var slide: Slide; var picture: Picture? }
    var title: String
    var slides: [Item]
}

/// Turns a deck into one picture per slide.
enum Deck {
    /// Upright pages with words on them are a written speech; slides lie flat.
    static func isWritten(_ file: URL) -> Bool {
        guard let doc = PDFDocument(url: file), let p = doc.page(at: 0) else { return false }
        let r = p.bounds(for: .cropBox), upright = p.rotation % 180 == 0 ? r.height > r.width : r.width > r.height
        return upright && doc.string?.contains { $0.isLetter } == true
    }

    static func pdf(_ file: URL) throws -> Source {
        guard let doc = PDFDocument(url: file), !doc.isLocked, doc.pageCount > 0 else { throw IngestError("\(file.lastPathComponent) could not be opened.") }
        let items = try (0..<doc.pageCount).map { i -> Source.Item in
            guard let page = doc.page(at: i) else { throw IngestError("Page \(i + 1) of the PDF could not be read.") }
            let r = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
            let w = turned ? r.height : r.width, h = turned ? r.width : r.height
            let t = page.thumbnail(of: NSSize(width: 1280, height: 1280 * h / max(w, 1)), for: .cropBox)
            guard let d = t.tiffRepresentation, let png = NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:]) else { throw IngestError("Page \(i + 1) of the PDF could not be drawn.") }
            let first = (page.string ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.count > 2 } ?? ""
            return .init(slide: Slide(title: String(first.prefix(80))), picture: Picture(data: png, ext: "png"))
        }
        return Source(title: (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? "", slides: items)
    }

    private struct Outline: Decodable { var title: String; var slides: [One]; struct One: Decodable { var title: String; var notes: String } }

    /// Pages through an HTML deck the way a person would, and checks after each step that the right slide is showing.
    @MainActor static func html(_ page: OfflinePage, name: String, progress: (String) -> Void) async throws -> Source {
        let outline = try await page.json(setup, as: Outline.self)
        guard !outline.slides.isEmpty else { throw IngestError("No slides found in \(name). Save the deck as PDF and drop that instead.") }
        var items: [Source.Item] = []
        for (i, s) in outline.slides.enumerated() {
            progress("Taking slide pictures: \(i + 1) of \(outline.slides.count)")
            guard try await show(i, on: page) else {
                throw IngestError("Could not turn to slide \(i + 1) of \(name). Save the deck as PDF and drop that instead.")
            }
            try await Task.sleep(for: .milliseconds(900))
            items.append(.init(slide: Slide(title: s.title, blocks: TalkFile.blocks(s.notes.components(separatedBy: .newlines), joinLines: false)), picture: Picture(data: try await page.picture(), ext: "png")))
        }
        return Source(title: outline.title, slides: items)
    }

    @MainActor private static func show(_ i: Int, on page: OfflinePage) async throws -> Bool {
        func shown(after ms: Int) async throws -> Bool {
            try await Task.sleep(for: .milliseconds(ms))
            return try await page.web.evaluateJavaScript("clockcue.shown(\(i))") as? Bool ?? false
        }
        if try await shown(after: 0) { return true }
        // Slides that build up in steps take several presses.
        for _ in 0..<(i == 0 ? 0 : 15) {
            _ = try await page.web.evaluateJavaScript("clockcue.next()")
            if try await shown(after: 150) { return true }
            if try await page.web.evaluateJavaScript("clockcue.past(\(i))") as? Bool ?? false { break }
        }
        _ = try await page.web.evaluateJavaScript("location.hash = '#\(i + 1)'; 1")
        if try await shown(after: 300) { return true }
        _ = try await page.web.evaluateJavaScript("clockcue.scroll(\(i))")
        return try await shown(after: 300)
    }

    static let setup = #"""
    (() => {
      const clean = s => (s || '').replace(/\s+/g, ' ').trim();
      let slides = [];
      for (const q of ['.slide', '[data-slide]', '.reveal .slides section', 'section', 'article']) {
        slides = [...document.querySelectorAll(q)].filter(e => !e.querySelector(q));
        if (slides.length > 1) break;
      }
      const at = () => {
        const votes = {};
        for (const x of [.2, .5, .8]) for (const y of [.25, .5, .75]) {
          const e = document.elementFromPoint(innerWidth * x, innerHeight * y);
          const k = slides.findIndex(s => s.contains(e));
          if (k >= 0) votes[k] = (votes[k] || 0) + 1;
        }
        const best = Object.entries(votes).sort((a, b) => b[1] - a[1])[0];
        return best && best[1] >= 5 ? +best[0] : -1;
      };
      window.clockcue = {
        shown: i => at() === i,
        past: i => at() > i,
        next: () => { const o = { key: 'ArrowRight', code: 'ArrowRight', keyCode: 39, which: 39, bubbles: true, cancelable: true };
          document.body.dispatchEvent(new KeyboardEvent('keydown', o)); document.body.dispatchEvent(new KeyboardEvent('keyup', o)); return 1; },
        scroll: i => { slides[i].scrollIntoView({ block: 'start', inline: 'start', behavior: 'instant' }); return 1; }
      };
      return JSON.stringify({ title: clean(document.title), slides: slides.map(s => {
        const n = s.querySelector('aside.notes, .speaker-notes');
        return { title: clean(s.dataset.title) || clean(s.querySelector('h1,h2,h3')?.textContent), notes: n ? n.textContent.split('\n').map(clean).join('\n') : (s.dataset.notes || '') };
      }) });
    })()
    """#
    /// A deck fills the screen with one slide at a time; a speech page carries words to say.
    static let isDeck = #"""
    (() => {
      if (document.querySelector('.say, .speech, .script, .teleprompter')) return false;
      if (document.querySelectorAll('.slide, [data-slide], .reveal .slides section').length) return true;
      const s = [...document.querySelectorAll('section, article')].filter(e => !e.querySelector('section, article') && e.offsetHeight);
      // Long text in tall sections is something to read out, not a slide.
      if (s.some(e => e.innerText.split(/\s+/).length > 200)) return false;
      return s.length > 0 && s.filter(e => e.offsetHeight >= innerHeight * .8).length * 2 > s.length;
    })()
    """#
}
