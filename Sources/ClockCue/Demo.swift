import AppKit
import SwiftUI
import ClockCueCore

/// `ClockCue --demo <folder>`: the frames of the README animation, drawn out of sight. The Library and the notes are
/// the app's own views with the first talk in the library; the desktop, pointer, files and keys around them are drawn.
@MainActor
enum Demo {
    static let fps = 12.0, length = 16.0
    static let size = CGSize(width: 1120, height: 630)

    @MainActor @Observable final class Clock { var t = 0.0 }

    static func run(into dir: URL) async -> Bool {
        let store = UserDefaults(suiteName: "clockcue-demo")!
        store.removePersistentDomain(forName: "clockcue-demo")
        let full = Shelf(), empty = Shelf(root: dir.appendingPathComponent("none")), m = Model(store: store)
        guard let e = full.entries.first, e.talk.slides.count > 2 else { print("Import example/deck.html and example/speech.md first."); return false }
        full.selected = e.folder; m.open(e.folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let clock = Clock()
        let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Stage(clock: clock, full: full, empty: empty, model: m).frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
        win.contentView = host
        for n in 0..<Int(fps * length) {
            let t = Double(n) / fps
            clock.t = t
            empty.progress = t < Script.drop ? nil : "Taking slide pictures: \(min(Int((t - Script.drop) / 0.34) + 1, e.talk.slides.count)) of \(e.talk.slides.count)"
            m.index = t < Script.second ? 0 : t < Script.third ? 1 : 2
            m.startedAt = Stage.start
            try? await Task.sleep(for: .milliseconds(n == 0 ? 600 : 45))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
            host.cacheDisplay(in: host.bounds, to: rep)
            do { try rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(String(format: "%04d.png", n))) } catch { print(error.localizedDescription); return false }
        }
        store.removePersistentDomain(forName: "clockcue-demo")
        return true
    }

    /// Seconds at which things happen.
    enum Script { static let drop = 2.2, ready = 4.2, click = 6.2, second = 8.4, third = 10.6, they = 12.8 }

    struct Stage: View {
        let clock: Clock, full: Shelf, empty: Shelf, model: Model
        static let start = Date(timeIntervalSince1970: 1_000_000)
        private var t: Double { clock.t }
        private let ink = Ink.light
        private let library = CGRect(x: 232, y: 68, width: 820, height: 514)

        private func ease(_ a: Double, _ b: Double) -> Double { let x = min(max((t - a) / (b - a), 0), 1); return x * x * (3 - 2 * x) }
        private func along(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k) }

        var body: some View {
            ZStack(alignment: .topLeading) {
                if t < Script.click + 0.25 { desk } else { talk }
            }
            .frame(width: size.width, height: size.height).clipped()
        }

        // MARK: adding a talk
        private let home = CGPoint(x: 116, y: 190), over = CGPoint(x: 640, y: 330), button = CGPoint(x: 984, y: 130)
        private var desk: some View {
            let carried = along(home, over, ease(0.8, 2.0)), held = t > 0.7 && t < Script.drop
            let pointer = t < Script.drop ? along(CGPoint(x: 190, y: 480), home, ease(0.1, 0.7)) : along(over, button, ease(4.9, 5.9))
            return ZStack(alignment: .topLeading) {
                Wallpaper()
                menuBar
                VStack(spacing: 0) {
                    ZStack {
                        Ink.rgb(0xF1F2F4)
                        HStack(spacing: 8) { ForEach(0..<3) { _ in Circle().fill(ink.tick).frame(width: 11, height: 11) }; Spacer() }.padding(.leading, 12)
                        Text("ClockCue").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.grey)
                    }
                    .frame(height: 30)
                    LibraryView(shelf: t < Script.ready ? empty : full)
                }
                .frame(width: library.width, height: library.height)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(held && carried.x > library.minX + 60 ? ink.ink : ink.line, lineWidth: held && carried.x > library.minX + 60 ? 3 : 1))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                .offset(x: library.minX, y: library.minY)
                files.position(x: home.x, y: home.y - 10)
                if held { files.opacity(0.8).position(x: carried.x, y: carried.y - 10) }
                let hand = t < Script.drop && t > 0.7 ? carried : pointer
                Pointer().scaleEffect(abs(t - Script.click) < 0.13 ? 0.82 : 1, anchor: .topLeading).offset(x: hand.x, y: hand.y)
            }
        }
        private var files: some View {
            HStack(spacing: 14) { file("deck.html", Ink.rgb(0xF6C445)); file("speech.md", Ink.rgb(0xF08A6C)) }
        }
        private var menuBar: some View {
            HStack(spacing: 18) {
                Circle().fill(ink.ink).frame(width: 12, height: 12)
                Text("Finder").fontWeight(.bold)
                ForEach(["File", "Edit", "View", "Window"], id: \.self) { Text($0) }
                Spacer()
                Image(nsImage: AppDelegate.glyph)
                Text("Tue 10:09").monospacedDigit()
            }
            .font(.system(size: 13)).foregroundStyle(ink.ink).padding(.horizontal, 16).frame(height: 28).background(Color.white.opacity(0.72))
        }
        private func file(_ name: String, _ c: Color) -> some View {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 6).fill(.white).frame(width: 60, height: 76)
                    .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 44, height: 26).padding(.top, 9) }
                    .overlay(alignment: .bottom) { VStack(spacing: 5) { ForEach(0..<3) { _ in Capsule().fill(Ink.rgb(0xD5D8DC)).frame(width: 44, height: 3) } }.padding(.bottom, 12) }
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(ink.ink).fixedSize()
            }
        }

        // MARK: presenting
        private var talk: some View {
            let notes = 1 - ease(Script.they, Script.they + 0.35)
            let pressed = [Script.second, Script.third].contains { t > $0 - 0.35 && t < $0 + 0.35 }
            return ZStack(alignment: .topLeading) {
                if let i = Pictures.of(model.slide?.image, in: model.folder) { Image(nsImage: i).resizable().frame(width: size.width, height: size.height) }
                NotesView(model: model, now: Self.start + (t - Script.click) * 1)
                    .frame(width: NotesPanel.compact.width, height: NotesPanel.compact.height)
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
                    .opacity(notes).offset(x: (size.width - NotesPanel.compact.width) / 2, y: 8)
                HStack(spacing: 0) {
                    view("You see", t < Script.they); view("They see", t >= Script.they)
                }
                .padding(4).background(RoundedRectangle(cornerRadius: 12).fill(.white)).shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .offset(x: 28, y: size.height - 74)
                if t < Script.they {
                    HStack(spacing: 8) { ForEach(["control", "option", "→"], id: \.self) { key($0, pressed) } }
                        .frame(width: size.width - 28, alignment: .trailing).offset(y: size.height - 72)
                }
            }
        }
        private func view(_ s: String, _ on: Bool) -> some View {
            Text(s).font(.system(size: 18, weight: .semibold)).foregroundStyle(on ? .white : ink.grey).padding(.horizontal, 16).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? ink.ink : .clear))
        }
        private func key(_ s: String, _ down: Bool) -> some View {
            Text(s).font(.system(size: 16, weight: .semibold)).foregroundStyle(down ? .white : ink.ink).padding(.horizontal, 13).frame(minWidth: 44).frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 8).fill(down ? ink.ink : .white)).shadow(color: .black.opacity(0.22), radius: 0, y: down ? 0 : 3).offset(y: down ? 3 : 0)
        }
    }

    /// Big flat shapes in the example talk's colours.
    struct Wallpaper: View {
        var body: some View {
            Canvas { c, z in
                func disc(_ x: Double, _ y: Double, _ r: Double, _ h: UInt32) { c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(Ink.rgb(h))) }
                c.fill(Path(CGRect(origin: .zero, size: z)), with: .color(Ink.rgb(0x9FD3C0)))
                disc(1010, 120, 250, 0xF6C445)
                disc(1010, 120, 120, 0xF5EFE2)
                disc(120, 700, 330, 0xF08A6C)
                disc(120, 700, 190, 0xF6C445)
                var hill = Path(); hill.move(to: CGPoint(x: 330, y: z.height))
                hill.addCurve(to: CGPoint(x: z.width, y: 430), control1: CGPoint(x: 560, y: 470), control2: CGPoint(x: 850, y: 600))
                hill.addLine(to: CGPoint(x: z.width, y: z.height)); hill.closeSubpath()
                c.fill(hill, with: .color(Ink.rgb(0x2F6F62)))
            }
        }
    }

    struct Pointer: View {
        var body: some View {
            Path { p in
                p.move(to: .zero)
                for q in [(0, 24), (5.6, 18.8), (9.6, 27.6), (13.6, 25.8), (9.8, 17.2), (17.2, 17.2)] { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
                p.closeSubpath()
            }
            .fill(.black).stroke(.white, lineWidth: 1.6).frame(width: 18, height: 28)
        }
    }
}
