import Foundation

/// A page made to read a speech from: one card per slide, with its picture and notes.
enum SpeechPage {
    struct Page: Decodable { var title: String; var slides: [Found] }
    struct Found: Decodable { var title: String; var time: String; var image: String; var blocks: [FoundBlock] }
    struct FoundBlock: Decodable { var label: String; var lines: [FoundLine] }
    struct FoundLine: Decodable { var bullet: Bool; var text: String }

    @MainActor static func read(_ page: OfflinePage, base: URL) async throws -> Source {
        let found = try await page.json(script, as: Page.self)
        return Source(title: found.title, slides: found.slides.map { s in
            Source.Item(slide: Slide(title: s.title, time: s.time, blocks: s.blocks.map { b in
                Block(label: b.label, lines: b.lines.map { $0.bullet ? .bullet($0.text) : .paragraph($0.text) })
            }), picture: picture(s.image, base: base))
        })
    }

    static func picture(_ src: String, base: URL) -> Picture? {
        if src.hasPrefix("data:image/"), let comma = src.firstIndex(of: ",") {
            let ext = src.dropFirst(11).prefix { $0.isLetter || $0.isNumber }
            guard src[..<comma].hasSuffix(";base64"), let d = Data(base64Encoded: String(src[src.index(after: comma)...])) else { return nil }
            return Picture(data: d, ext: ext == "jpeg" ? "jpg" : String(ext))
        }
        guard let u = URL(string: src), u.isFileURL else { return nil }
        let f = u.standardizedFileURL.resolvingSymlinksInPath()
        let ext = f.pathExtension.lowercased()
        guard f.path.hasPrefix(base.standardizedFileURL.resolvingSymlinksInPath().path + "/"), ["png", "jpg", "jpeg", "webp", "gif", "heic", "avif"].contains(ext),
              let d = try? Data(contentsOf: f) else { return nil }
        return Picture(data: d, ext: ext)
    }

    /// Cards are the innermost elements that repeat and hold a heading with text to say.
    static let script = #"""
    (() => {
      const clean = s => s.replace(/\s+/g, ' ').trim();
      const text = el => {
        let out = '';
        const walk = n => {
          if (n.nodeType === 3) { out += n.data.replace(/([\\*_`\[\]])/g, '\\$1'); return; }
          if (n.nodeType !== 1 || ['SCRIPT', 'STYLE', 'BUTTON', 'UL', 'OL'].includes(n.tagName)) return;
          if (n.tagName === 'BR') { out += ' '; return; }
          const bold = (n.tagName === 'B' || n.tagName === 'STRONG') && clean(n.textContent);
          if (bold) out += '**' + clean(n.textContent).replace(/([\\*_`\[\]])/g, '\\$1') + '**';
          else n.childNodes.forEach(walk);
        };
        el.childNodes.forEach(walk);
        return clean(out);
      };
      let cards = [];
      for (const q of ['.card', '.slide', 'section', 'article']) {
        const f = [...document.querySelectorAll(q)].filter(e => e.querySelector('h1,h2,h3,h4') && e.querySelector('p,li') && !e.querySelector(q));
        if (f.length > cards.length) cards = f;
      }
      const slides = cards.map((c, i) => {
        const h = c.querySelector('h1,h2,h3,h4'), img = c.querySelector('img');
        const t = c.querySelector('.time,time,[class*=time],[class*=duration]');
        const blocks = [];
        let cur = null;
        const open = l => { cur = { label: l, lines: [] }; blocks.push(cur); };
        const add = (b, s) => { if (s) { if (!cur) open('Say'); cur.lines.push({ bullet: b, text: s }); } };
        const visit = e => {
          if (e === h || e === t || ['SCRIPT', 'STYLE', 'BUTTON', 'NAV', 'IMG', 'SVG'].includes(e.tagName.toUpperCase())) return;
          if (e.matches('.lab,.label,h2,h3,h4,h5,h6')) { open(clean(e.textContent)); return; }
          if (e.tagName === 'P') { add(false, text(e)); return; }
          if (e.tagName === 'LI') { add(true, text(e)); e.querySelectorAll('li').forEach(x => add(true, text(x))); return; }
          // A labelled block may hold bare text beside its label: "<div><span class=lab>Answer</span>B is right</div>"
          const lab = [...e.children].find(x => x.matches('.lab,.label'));
          if (lab && !e.querySelector('p,li')) {
            open(clean(lab.textContent));
            const copy = e.cloneNode(true);
            copy.querySelectorAll('.lab,.label').forEach(x => x.remove());
            add(false, text(copy));
            return;
          }
          [...e.children].forEach(visit);
        };
        [...c.children].forEach(visit);
        return { title: clean(h.textContent) || 'Slide ' + (i + 1), time: t ? clean(t.textContent) : '', image: img ? (img.currentSrc || img.src) : '',
                 blocks: blocks.filter(b => b.lines.length) };
      });
      return JSON.stringify({ title: clean(document.title), slides });
    })()
    """#
}
