import XCTest
import AppKit
@testable import ClockCueCore

final class CoreTests: XCTestCase {
    var dir: URL!
    var talks: URL { dir.appendingPathComponent("talks") }
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clockcue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("page"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func testWriteThenParseGivesTheSameTalk() {
        let t = Talk(title: "Demo", slides: [
            Slide(title: "One", time: "0 to 5 min", image: "slides/1.png", blocks: [
                Block(label: "Say", lines: [.paragraph("Hello **there**."), .paragraph("# not a heading"), .paragraph("- not a bullet")]),
                Block(label: "Ask", lines: [.bullet("A?"), .bullet("B?")])]),
            Slide(title: "Two", blocks: [Block(label: "Say", lines: [.paragraph("time: is a word here")])])])
        XCTAssertEqual(TalkFile.parse(TalkFile.write(t)), t)
    }
    func testNotesWithoutALabelAreKept() {
        let t = TalkFile.parse("# T\n## A\nJust talk,\non two lines.\n- and a point")
        XCTAssertEqual(t.slides[0].blocks, [Block(label: "Say", lines: [.paragraph("Just talk, on two lines."), .bullet("and a point")])])
    }
    func testPlannedEnd() {
        XCTAssertEqual(Slide(title: "", time: "5 to 35 min").endMinute, 35)
        XCTAssertEqual(Slide(title: "", time: "0-5 min").endMinute, 5)
        XCTAssertNil(Slide(title: "", time: "about 25 min").endMinute)
        XCTAssertNil(Slide(title: "", time: "10:00 to 10:30").endMinute)
    }
    func testPicturesOnlyFromInsideTheTalk() {
        XCTAssertNil(Library.image("../../secret.png", in: dir))
        XCTAssertNotNil(Library.image("slides/1.png", in: dir))
    }

    static let dot = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    @MainActor func load(_ html: String) async throws -> (Talk, URL) {
        let page = dir.appendingPathComponent("page/index.html")
        try html.write(to: page, atomically: true, encoding: .utf8)
        let f = try await Ingest.run([page], into: talks).folder
        return (try XCTUnwrap(Library.load(f)), f)
    }
    @MainActor func testImportsCardsBuiltByScript() async throws {
        let (t, f) = try await load("""
        <title>Demo talk</title><main></main><script>
        document.querySelector('main').innerHTML = [1,2].map(i => `<section class="card"><div><img src="data:image/png;base64,\(Self.dot)">
        <span class="num">${i} / 2</span><span class="time">0 to 5 min</span><h2>Slide ${i}</h2><button>Next</button></div>
        <div><div class="blk say"><span class="lab">Say</span><p>Hi <b>all</b>, 2 * 3 * 4.</p></div><div class="blk"><span class="lab">Ask</span><ul><li><b>Why:</b> now?</li></ul></div>
        <div class="blk"><span class="lab">Answer</span><strong>B</strong> is right.</div></div></section>`).join('');</script>
        """)
        XCTAssertEqual(t.title, "Demo talk"); XCTAssertEqual(t.slides.count, 2)
        XCTAssertEqual(t.slides[1], Slide(title: "Slide 2", time: "0 to 5 min", image: "slides/2.png", blocks: [
            Block(label: "Say", lines: [.paragraph("Hi **all**, 2 \\* 3 \\* 4.")]), Block(label: "Ask", lines: [.bullet("**Why:** now?")]),
            Block(label: "Answer", lines: [.paragraph("**B** is right.")])]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.appendingPathComponent("slides/2.png").path))
    }
    @MainActor func testImportsAPlainPage() async throws {
        let (t, _) = try await load("<title>Plain</title><article><h2>A</h2><p>One.</p></article><article><h2>B</h2><h3>Remember</h3><ul><li>Two</li></ul></article>")
        XCTAssertEqual(t.slides, [Slide(title: "A", blocks: [Block(label: "Say", lines: [.paragraph("One.")])]),
                                  Slide(title: "B", blocks: [Block(label: "Remember", lines: [.bullet("Two")])])])
    }
    @MainActor func testNeverOverwritesAndSaysWhenEmpty() async throws {
        let html = "<title>Same</title><article><h2>A</h2><p>One.</p></article>"
        let a = try await load(html).1, b = try await load(html).1
        XCTAssertNotEqual(a, b)
        do { _ = try await load("<title>X</title><p>Nothing</p>"); XCTFail("should refuse") }
        catch { XCTAssertEqual(error.localizedDescription, "No slides with notes found in index.html.") }
    }
    /// The page may hold private notes, so it must not reach the network. A local server stands in for the web.
    @MainActor func testPageCannotReachTheNetwork() async throws {
        let s = socket(AF_INET, SOCK_STREAM, 0); defer { close(s) }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &a) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = Darwin.bind(s, $0, len); listen(s, 5); getsockname(s, $0, &len) } }
        _ = fcntl(s, F_SETFL, O_NONBLOCK)
        let port = UInt16(bigEndian: a.sin_port)
        _ = try await load("<title>N</title><article><h2>A</h2><p>One.</p><img src='http://127.0.0.1:\(port)/a.png'></article><script>fetch('http://127.0.0.1:\(port)/b').catch(()=>{})</script>")
        XCTAssertEqual(accept(s, nil, nil), -1, "the page opened a connection")
    }

    // MARK: speeches
    func lines(_ p: Notes.Part) -> [String] { Notes.blocks(p).flatMap(\.lines).map(\.text) }
    func testSpeechWithSlideMarks() {
        let s = Notes.read("My talk\n\nSlide 1: Welcome (0 to 5 min)\nHello.\nSlide 3 shows the price, say that slowly.\n\n**Slide 3**\nSay: The price.\nAsk:\n- Too high?\n\nDia 2 - Plan\ntime: 5 to 9 min\nThe plan.")
        XCTAssertEqual(s.title, "My talk"); XCTAssertTrue(s.split)
        XCTAssertEqual(s.parts.map(\.number), [1, 3, 2])
        XCTAssertEqual(s.parts.map(\.title), ["Welcome", "", "Plan"])
        XCTAssertEqual(s.parts.map(\.time), ["0 to 5 min", "", "5 to 9 min"])
        XCTAssertEqual(lines(s.parts[0]), ["Hello.", "Slide 3 shows the price, say that slowly."])
        XCTAssertEqual(Notes.blocks(s.parts[1]), [Block(label: "Say", lines: [.paragraph("The price.")]), Block(label: "Ask", lines: [.bullet("Too high?")])])
    }
    func testOtherWaysToMarkSlides() {
        XCTAssertEqual(Notes.read("# Talk\n## One\na\n## Two\nb").parts.map(\.title), ["One", "Two"])
        XCTAssertEqual(Notes.read("1. Welcome\nHi.\n2. Plan\nThis.").parts.map(\.number), [1, 2])
        XCTAssertEqual(Notes.read("Hi.\n---\nThis.\n---\n").parts.map(\.lines), [["Hi."], ["This.", ""].filter { !$0.isEmpty }])
        let list = Notes.read("Three things:\n1. Red\n2. Blue\n3. Green")
        XCTAssertFalse(list.split, "a numbered list is not a list of slides")
        XCTAssertEqual(lines(list.parts[0]), ["Three things:", "1. Red", "2. Blue", "3. Green"])
    }
    func testNothingIsLostAboveTheFirstSlide() {
        let s = Notes.read("Opening words.\nMore of them.\nSlide 1\nHello.")
        XCTAssertEqual(lines(s.parts[0]), ["Opening words.", "More of them.", "Hello."])
    }
    func testWordFile() throws {
        let a = NSMutableAttributedString(string: "Slide 1: Welcome\nHello ", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        a.append(NSAttributedString(string: "everyone", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
        a.append(NSAttributedString(string: ".\nSlide 2\nBye.", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        a.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 14), range: NSRange(location: 0, length: 16))
        let f = dir.appendingPathComponent("speech.docx")
        try a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]).write(to: f)
        let s = Notes.read(try Notes.text(of: f))
        XCTAssertEqual(s.parts.map(\.title), ["Welcome", ""])
        XCTAssertEqual(lines(s.parts[0]), ["Hello **everyone**."]); XCTAssertEqual(lines(s.parts[1]), ["Bye."])
    }
    func testEditorTextComesBackTheSame() {
        for t in ["Hello.\n\nAgain.", "### Ask\n- A?\n- B?", "time: is a word here", "\\# not a heading", "Say it.\n\n### Keep in mind\n- **Slow** down"] {
            let b = TalkFile.blocks(t.components(separatedBy: "\n"), joinLines: false)
            XCTAssertEqual(TalkFile.text(b), t)
            let talk = Talk(title: "T", slides: [Slide(title: "", blocks: b), Slide(title: "End")])
            XCTAssertEqual(TalkFile.text(TalkFile.parse(TalkFile.write(talk)).slides[0].blocks), t)
            XCTAssertEqual(TalkFile.parse(TalkFile.write(talk)).slides.count, 2)
        }
    }

    // MARK: matching
    func deck(_ n: Int) -> [Source.Item] { (1...n).map { .init(slide: Slide(title: "S\($0)"), picture: Picture(data: Data([UInt8($0)]), ext: "png")) } }
    func said(_ s: String) -> Slide { Slide(title: "", blocks: [Block(label: "", lines: [.paragraph(s)])]) }
    func testGapsStayVisible() {
        let j = Ingest.join(deck(3), [(1, said("a")), (3, said("c")), (5, said("e")), (5, said("e2"))])
        XCTAssertEqual(j.map(\.slide.hasNotes), [true, false, true, true])
        XCTAssertNil(j[3].picture); XCTAssertEqual(j[3].slide.blocks.flatMap(\.lines).count, 2)
        XCTAssertEqual(Ingest.join(deck(3), [(nil, said("a")), (nil, said("b"))]).map(\.slide.hasNotes), [true, true, false])
    }
    func testMovingNotesLosesNothing() {
        var t = Talk(title: "", slides: [said("a"), said("b"), said("c")])
        for i in 0..<3 { t.slides[i].image = "\(i)"; t.slides[i].title = "S\(i)" }
        let before = t
        t.pushNotes(from: 1)
        XCTAssertEqual(t.slides.map { $0.blocks.first?.lines[0].text }, ["a", nil, "b", "c"]); XCTAssertEqual(t.slides.map(\.image), ["0", "1", "2", nil])
        XCTAssertFalse(t.canPullNotes(to: 1)); t.pullNotes(from: 2)
        XCTAssertEqual(t, before)
    }

    // MARK: decks
    static let colours = ["rgb(255,0,0)", "rgb(0,255,0)", "rgb(0,0,255)"]
    func slidesHTML(_ extra: String = "") -> String { Self.colours.enumerated().map { "<section class='slide' style='background:\($1)' \(extra)><h2>T\($0 + 1)</h2><p>x</p></section>" }.joined() }
    func centre(_ u: URL) throws -> [Int] {
        let r = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: u))), c = try XCTUnwrap(r.colorAt(x: r.pixelsWide / 2, y: r.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent].map { $0 > 0.6 ? 1 : 0 }
    }
    @MainActor func ingestDeck(_ html: String, speech: String? = nil) async throws -> (Talk, URL) {
        let f = dir.appendingPathComponent("page/deck.html"); try html.write(to: f, atomically: true, encoding: .utf8)
        var files = [f]
        if let speech { let s = dir.appendingPathComponent("page/speech.md"); try speech.write(to: s, atomically: true, encoding: .utf8); files.insert(s, at: 0) }
        let r = try await Ingest.run(files, into: talks)
        return (try XCTUnwrap(Library.load(r.folder)), r.folder)
    }
    @MainActor func check(_ t: Talk, _ f: URL) throws {
        XCTAssertEqual(t.slides.map(\.title), ["T1", "T2", "T3"])
        for (i, want) in [[1, 0, 0], [0, 1, 0], [0, 0, 1]].enumerated() { XCTAssertEqual(try centre(try XCTUnwrap(Library.image(try XCTUnwrap(t.slides[i].image), in: f))), want, "slide \(i + 1)") }
    }
    static let full = "<style>body{margin:0}.slide{width:100vw;height:100vh}</style>"
    @MainActor func testDeckTurnedByArrowKeysWithSteps() async throws {
        let (t, f) = try await ingestDeck("<title>Keys</title>\(Self.full)<style>.slide{position:absolute;display:none}.on{display:block}</style>\(slidesHTML())<script>let n=0;const s=[...document.querySelectorAll('.slide')],show=()=>s.forEach((e,i)=>e.classList.toggle('on',i===Math.floor(n/3)));show();window.addEventListener('keydown',e=>{if(e.key==='ArrowRight'){n=Math.min(n+1,8);show()}})</script>", speech: "Slide 2\nTwo.")
        try check(t, f); XCTAssertEqual(t.title, "Keys"); XCTAssertEqual(t.slides.map(\.hasNotes), [false, true, false])
    }
    @MainActor func testDeckThatScrolls() async throws { let (t, f) = try await ingestDeck(Self.full + slidesHTML()); try check(t, f) }
    @MainActor func testDeckTurnedByItsAddress() async throws {
        let (t, f) = try await ingestDeck("\(Self.full)<style>.slide{position:fixed;inset:0;visibility:hidden}.on{visibility:visible}</style>\(slidesHTML("data-notes='Say this'"))<script>const s=[...document.querySelectorAll('.slide')],go=()=>s.forEach((e,i)=>e.classList.toggle('on',i===(parseInt(location.hash.slice(1))||1)-1));go();addEventListener('hashchange',go)</script>")
        try check(t, f); XCTAssertTrue(t.slides.allSatisfy(\.hasNotes))
    }
    @MainActor func testDeckThatCannotBeTurnedSaysSoAndLeavesNothing() async throws {
        do { _ = try await ingestDeck("\(Self.full)<style>.slide{display:none}.slide:first-of-type{display:block}</style>\(slidesHTML())"); XCTFail("should refuse") }
        catch { XCTAssertTrue(error.localizedDescription.contains("slide 2"), error.localizedDescription) }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: talks.path)) ?? [], [])
    }
    @MainActor func testPDFDeckWithSpeechWithoutMarks() async throws {
        let f = dir.appendingPathComponent("deck.pdf"); var box = CGRect(x: 0, y: 0, width: 960, height: 540)
        let c = try XCTUnwrap(CGContext(f as CFURL, mediaBox: &box, nil))
        for k in [CGColor(red: 1, green: 0, blue: 0, alpha: 1), CGColor(red: 0, green: 1, blue: 0, alpha: 1)] { c.beginPDFPage(nil); c.setFillColor(k); c.fill(box); c.endPDFPage() }
        c.closePDF()
        let s = dir.appendingPathComponent("speech.txt"); try "Just talking.\nOn and on.".write(to: s, atomically: true, encoding: .utf8)
        let r = try await Ingest.run([s, f], into: talks), t = try XCTUnwrap(Library.load(r.folder))
        XCTAssertEqual(t.slides.map(\.hasNotes), [true, false]); XCTAssertNotNil(r.remark)
        XCTAssertEqual(try centre(try XCTUnwrap(Library.image("slides/2.png", in: r.folder))), [0, 1, 0])
    }
    @MainActor func testRefusesWhatItCannotRead() async throws {
        for (name, want) in [("a.pptx", "PDF"), ("a.zip", "can't read"), ("a.pages", "Word")] {
            do { _ = try await Ingest.run([dir.appendingPathComponent(name)], into: talks); XCTFail(name) } catch { XCTAssertTrue(error.localizedDescription.contains(want), error.localizedDescription) }
        }
    }
    func testExportComesBack() throws {
        let t = Talk(title: "Keep", slides: [Slide(title: "A", blocks: [Block(label: "Ask", lines: [.bullet("b")])])])
        let f = try Library.create(t, pictures: [Picture(data: Data([1, 2]), ext: "png")], in: talks)
        let zip = dir.appendingPathComponent("out.zip")
        try Library.export(to: zip, from: talks); try Library.export(to: zip, from: talks)
        let back = try Library.restore(zip, into: talks)
        XCTAssertEqual(back.count, 1); XCTAssertNotEqual(back[0].path, f.path); XCTAssertEqual(Library.load(back[0]), Library.load(f))
        XCTAssertEqual(try Data(contentsOf: back[0].appendingPathComponent("slides/1.png")), Data([1, 2]))
    }
}
