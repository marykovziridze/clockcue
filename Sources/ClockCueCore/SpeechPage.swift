import Foundation

/// A page made to read a speech from: one card per slide with its picture and notes, or just a text under headings.
enum SpeechPage {
    struct Page: Decodable { var title: String; var slides: [Found]; var whole: Bool }
    struct Words: Decodable { var title: String; var lines: [String]; var pictures: Int }
    struct Found: Decodable { var title: String; var time: String; var image: String; var blocks: [FoundBlock] }
    struct FoundBlock: Decodable { var label: String; var lines: [FoundLine] }
    struct FoundLine: Decodable { var bullet: Bool; var text: String }

    /// Nil when the page is not built from cards, or when cards without pictures would leave part of the words behind.
    @MainActor static func cards(_ page: OfflinePage, base: URL) async throws -> Source? {
        let found = try await page.json(script, as: Page.self)
        guard !found.slides.isEmpty, found.whole || found.slides.contains(where: { !$0.image.isEmpty }) else { return nil }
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
      const count = s => (s.match(/[\p{L}\p{N}]+/gu) || []).length;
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
      const body = document.body.cloneNode(true);
      body.querySelectorAll('script,style,button,nav,noscript,template,h1').forEach(x => x.remove());
      const kept = slides.map(s => [s.title, s.time, ...s.blocks.flatMap(b => [b.label, ...b.lines.map(l => l.text)])].join(' ')).join(' ');
      return JSON.stringify({ title: clean(document.title), slides, whole: count(kept) >= count(body.textContent) * .95 });
    })()
    """#

    /// The page as plain lines, the way the same speech would look in Markdown, so that it is cut into parts by the same rules.
    @MainActor static func words(_ page: OfflinePage) async throws -> Words { try await page.json(flow, as: Words.self) }

    static let flow = #"""
    (() => {
      const clean = s => s.replace(/\s+/g, ' ').trim();
      const safe = s => s.replace(/([\\*_`\[\]])/g, '\\$1');
      const skip = new Set(['SCRIPT', 'STYLE', 'BUTTON', 'NAV', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'INPUT', 'SELECT', 'TEXTAREA', 'IMG', 'VIDEO', 'CANVAS', 'IFRAME']);
      const tag = e => e.tagName.toUpperCase();
      const block = 'p,li,ul,ol,h1,h2,h3,h4,h5,h6,div,section,article,table,hr,blockquote,pre,.lab,.label';
      const inline = e => !e.matches(block) && !e.querySelector(block) && getComputedStyle(e).display.startsWith('inline');
      const said = n => {
        if (n.nodeType === 3) return safe(n.data);
        if (n.nodeType !== 1 || skip.has(tag(n)) || ['UL', 'OL'].includes(tag(n))) return '';
        if (tag(n) === 'BR') return ' ';
        const t = clean(n.textContent);
        if ((tag(n) === 'B' || tag(n) === 'STRONG') && t) return (/^\s/.test(n.textContent) ? ' ' : '') + '**' + safe(t) + '**' + (/\s$/.test(n.textContent) ? ' ' : '');
        return [...n.childNodes].map(said).join('') + (inline(n) ? '' : ' ');
      };

      const heads = [...document.querySelectorAll('h1,h2,h3,h4,h5,h6')].filter(h => clean(h.textContent) && !h.closest('nav'));
      const level = h => +h.tagName[1], levels = [...new Set(heads.map(level))].sort();
      // Steps are the highest headings that repeat. One heading on its own at the top is the title.
      const title = heads.length && heads.filter(h => level(h) === levels[0]).length === 1 && level(heads[0]) === levels[0] && (levels.length > 1 || levels[0] === 1) ? heads[0] : null;
      const rest = heads.filter(h => h !== title), many = levels.find(l => rest.filter(h => level(h) === l).length > 1);
      const step = many || Math.min(...rest.map(level));
      const steps = rest.filter(h => level(h) <= step);
      const time = e => e.matches('.time,time,[class*=time],[class*=duration]') && !e.children.length && /\d/.test(e.textContent) && clean(e.textContent).length <= 30;
      const times = new Map();
      document.querySelectorAll('.time,time,[class*=time],[class*=duration]').forEach(e => {
        if (!time(e)) return;
        let up = e.parentElement;
        while (up && !steps.some(h => up.contains(h))) up = up.parentElement;
        const mine = up ? steps.filter(h => up.contains(h)) : [];
        // In a flat page the time stands right beside its heading. Anywhere else it stays in the text.
        const h = mine.length === 1 ? mine[0] : [e.previousElementSibling, e.nextElementSibling].find(x => steps.includes(x));
        if (h && !times.has(h)) times.set(h, e);
      });
      const used = new Set(times.values());

      const lines = [];
      const put = s => { if (s) lines.push(s, ''); };
      const say = s => { s = clean(s); if (s && !/^\d+\s*\/\s*\d+$/.test(s)) put((/^(#+|[-•–])\s/.test(s) ? '\\' : '') + s); };
      const visit = e => {
        if (skip.has(tag(e)) || e === title || used.has(e)) return;
        if (heads.includes(e)) {
          const t = clean(e.textContent);
          if (!steps.includes(e)) { put('### ' + t); return; }
          lines.push('## ' + t);
          if (times.has(e)) lines.push('time: ' + clean(times.get(e).textContent));
          lines.push(''); return;
        }
        if (e.matches('.lab,.label') && !e.querySelector('p,li')) { put('### ' + clean(e.textContent)); return; }
        if (tag(e) === 'HR') { if (!steps.length) put('---'); return; }
        if (tag(e) === 'LI') {
          const own = clean([...e.childNodes].map(said).join(''));
          if (own) lines.push('- ' + own);
          e.querySelectorAll(':scope > ul, :scope > ol').forEach(visit); if (lines.at(-1)) lines.push(''); return;
        }
        let run = '';
        const flush = () => { say(run); run = ''; };
        let broke = false;
        for (const n of e.childNodes) {
          if (n.nodeType === 3) { if (n.data.trim()) broke = false; run += safe(n.data); continue; }
          if (n.nodeType !== 1) continue;
          if (tag(n) === 'BR') { if (broke) flush(); else run += ' '; broke = true; continue; }
          broke = false;
          if (inline(n) && !used.has(n)) { run += said(n); continue; }
          flush(); visit(n);
        }
        flush();
      };
      visit(document.body);
      const pictures = [...document.images].filter(i => i.naturalWidth >= 200 && i.naturalHeight >= 100).length;
      return JSON.stringify({ title: title ? clean(title.textContent) : clean(document.title), lines, pictures });
    })()
    """#
}
