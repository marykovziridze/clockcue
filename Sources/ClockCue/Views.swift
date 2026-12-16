import SwiftUI
import ClockCueCore

/// SwiftUI's own @State needs a plugin that comes only with Xcode since the macOS 27 SDK. Under another name it is the plain
/// property wrapper, which builds with the command-line tools alone.
typealias Local = SwiftUI.State

/// Clockwork's colours: black, two greys, and one red. Red asks for attention: late, missing notes, or something went wrong.
struct Ink {
    let paper, ink, grey, tick, red, line: Color
    /// On thin paper the greys would sink into what is behind, so they turn to full ink.
    static func of(_ s: ColorScheme, paper p: Double = 1) -> Ink {
        let i = s == .dark ? dark : light
        return p >= 0.85 ? i : Ink(paper: i.paper, ink: i.ink, grey: i.ink, tick: i.grey, red: i.red, line: i.line)
    }
    static let light = Ink(paper: rgb(0xFFFFFF), ink: rgb(0x111214), grey: rgb(0x4A4E55), tick: rgb(0xB4B8BD), red: rgb(0xB3231A), line: rgb(0x111214).opacity(0.12))
    static let dark = Ink(paper: rgb(0x16181B), ink: rgb(0xF6F7F8), grey: rgb(0xC3C7CC), tick: rgb(0x6A7078), red: rgb(0xFF7A6E), line: Color.white.opacity(0.16))
    static func rgb(_ h: UInt32) -> Color {
        Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
    }
}

/// The Clockwork dial: a baton per slide, and the hand on the current one.
struct Dial: View {
    let count: Int, index: Int, ink: Ink
    var body: some View {
        Canvas { c, size in
            let r = min(size.width, size.height) / 2, mid = CGPoint(x: size.width / 2, y: size.height / 2)
            func mark(_ deg: Double, from a: Double, to b: Double, width: Double, _ color: Color) {
                let t = deg * .pi / 180
                var p = Path()
                p.move(to: CGPoint(x: mid.x + sin(t) * r * a, y: mid.y - cos(t) * r * a))
                p.addLine(to: CGPoint(x: mid.x + sin(t) * r * b, y: mid.y - cos(t) * r * b))
                c.stroke(p, with: .color(color), lineWidth: width * r)
            }
            let n = max(count, 1)
            if n <= 12 { for i in 0..<30 { mark(Double(i) * 12, from: 0.88, to: 0.97, width: 0.045, ink.tick) } }
            for i in 0..<n { mark(Double(i) * 360 / Double(n), from: 0.70, to: 1, width: n > 24 ? 0.05 : 0.11, i <= index ? ink.ink : ink.tick) }
            mark(Double(index) * 360 / Double(n), from: -0.18, to: 0.62, width: 0.1, ink.ink)
            c.fill(Path(ellipseIn: CGRect(x: mid.x - r * 0.12, y: mid.y - r * 0.12, width: r * 0.24, height: r * 0.24)), with: .color(ink.ink))
        }
        .accessibilityHidden(true)
    }
}

struct Press: ButtonStyle {
    let ink: Ink
    @Local private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium)).foregroundStyle(ink.ink).lineLimit(1).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(ink.ink.opacity(configuration.isPressed ? 0.18 : over ? 0.09 : 0)))
            .contentShape(Rectangle()).onHover { over = $0 }
    }
}

// No tooltips, menus or pop-ups anywhere: macOS draws each of those in a window of its own, which others would see.
struct NotesView: View {
    @Bindable var model: Model
    var library: () -> Void = {}
    var add: ([URL]) -> Void = { _ in }
    var hide: () -> Void = {}
    /// Fixed moment for test pictures.
    var now: Date?
    @Environment(\.colorScheme) private var scheme
    @Local private var dropping = false
    private var ink: Ink { .of(scheme, paper: model.paper) }

    var body: some View {
        GeometryReader { g in
            Group {
                if model.talk == nil { Text("Open the Library to pick or add a talk.").font(.system(size: 13)).foregroundStyle(ink.ink).padding(12) }
                else if model.slide == nil { Text("This talk has no slides yet.").font(.system(size: 13)).foregroundStyle(ink.ink).padding(12) }
                else if model.talk?.isSpeech == true {
                    VStack(spacing: 0) {
                        bar.padding(.trailing, 10).frame(height: 30)
                        notes
                    }
                    .padding(.leading, 12)
                }
                else {
                    HStack(alignment: .top, spacing: 12) {
                        side.frame(width: min(max(g.size.width * 0.26, 88), 240)).padding(.vertical, 10)
                            .frame(maxHeight: .infinity, alignment: .top)
                        notes
                    }
                    .padding(.leading, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .overlay(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if let m = model.message {
                    Text(m).font(.system(size: 12, weight: .medium)).foregroundStyle(ink.red).padding(.horizontal, 10).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading).background(ink.paper)
                }
                // Buttons only while the pointer is on the window, so the rest of the time it is all notes.
                if model.pointed || model.slide == nil { controls }
            }
        }
        .background(ink.paper.opacity(model.paper))
        .overlay(alignment: .bottomTrailing) { if model.pointed || model.slide == nil { Corner(ink: ink) } }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dropping ? ink.ink : ink.line, lineWidth: dropping ? 2 : 1))
        .dropDestination(for: URL.self) { files, _ in add(files); return true } isTargeted: { dropping = $0 }
    }

    private var notes: some View { NotesScroll(model: model, ink: ink).id("\(model.folder?.path ?? "")#\(model.index)") }

    /// A speech without slides: the step in one row, so the words get the full width.
    private var bar: some View {
        HStack(spacing: 10) {
            if model.count > 1 { place }
            Text(model.slide?.title ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.ink).lineLimit(1)
            Spacer(minLength: 0)
            timer
        }
    }

    private var place: some View {
        HStack(spacing: 5) {
            Dial(count: model.count, index: model.index, ink: ink).frame(width: 18, height: 18)
            Text("\(model.index + 1) / \(model.count)").font(.system(size: 13, weight: .bold)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(ink.ink)
    }

    /// Where you are: the slide, its number on the dial, and the time.
    private var side: some View {
        VStack(alignment: .leading, spacing: 6) {
            picture
            place
            timer
        }
    }

    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            let t = now ?? c.date, e = Int(model.elapsed(at: t)), idle = model.startedAt == nil
            Button { model.toggleTimer() } label: {
                HStack(spacing: 5) {
                    Image(systemName: idle ? "play.fill" : "pause.fill").font(.system(size: 9)).frame(width: 18)
                    Text(String(format: "%d:%02d", e / 60, e % 60)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                .foregroundStyle(model.late(at: t) ? ink.red : ink.ink)
                .frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(idle ? "Start timer" : "Pause timer")
        }
        .fixedSize()
    }

    @ViewBuilder private var picture: some View {
        if let i = Pictures.of(model.slide?.image, in: model.folder) {
            Image(nsImage: i).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(ink.line))
                .opacity(max(model.paper, 0.9))
                .accessibilityLabel(model.slide?.title ?? "")
        } else {
            Text(model.slide?.title ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.ink).lineLimit(3)
        }
    }

    /// Three groups: the talk on the left, how the notes look in the middle, the window on the right. Quit is in the Library,
    /// so that nothing here ends the app in the middle of a talk.
    private var controls: some View {
        HStack(spacing: 0) {
            Button { model.go(-1) } label: { Image(systemName: "arrow.left") }.disabled(model.index == 0).opacity(model.index == 0 ? 0.35 : 1).accessibilityLabel(model.talk?.isSpeech == true ? "Previous step" : "Previous slide")
            Button { model.go(1) } label: { Image(systemName: "arrow.right") }.disabled(model.index + 1 >= model.count).opacity(model.index + 1 >= model.count ? 0.35 : 1).accessibilityLabel(model.talk?.isSpeech == true ? "Next step" : "Next slide")
            Button("Library", action: library)
            Spacer(minLength: 0)
            Button { model.textSize = max(model.textSize - 1, Model.textRange.lowerBound) } label: { Text("A").font(.system(size: 11, weight: .medium)) }.accessibilityLabel("Smaller text")
            Button { model.textSize = min(model.textSize + 1, Model.textRange.upperBound) } label: { Text("A").font(.system(size: 16, weight: .medium)) }.accessibilityLabel("Larger text")
            rule
            Fade(value: $model.paper, range: Model.paperRange, ink: ink).frame(width: 64)
            rule
            Button("Hide", action: hide)
        }
        .buttonStyle(Press(ink: ink)).fixedSize(horizontal: false, vertical: true)
        .frame(height: NotesPanel.controls).padding(.leading, 4).padding(.trailing, NotesPanel.corner)
        .background(ink.paper).overlay(alignment: .top) { ink.line.frame(height: 1) }
    }
    private var rule: some View { ink.line.frame(width: 1, height: 14).padding(.horizontal, 6).accessibilityHidden(true) }
}

/// Shows where to drag to resize. NotesPanel does the resizing.
struct Corner: View {
    let ink: Ink
    var body: some View {
        Path { p in
            for d in [5.0, 9.0] { p.move(to: CGPoint(x: 12, y: 12 - d)); p.addLine(to: CGPoint(x: 12 - d, y: 12)) }
        }
        .stroke(ink.grey, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .frame(width: 12, height: 12).padding(4).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// See-through slider, drawn here because the system one greys out in a window that never takes the keyboard.
/// Further right is more see-through. Its name is written on it: without one it read as part of the text size buttons beside it.
struct Fade: View {
    @Binding var value: Double
    let range: ClosedRange<Double>, ink: Ink
    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 10, x = (range.upperBound - value) / (range.upperBound - range.lowerBound) * w
            VStack(spacing: 2) {
                Text("See-through").font(.system(size: 10, weight: .medium)).foregroundStyle(ink.ink).fixedSize()
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.tick).frame(height: 3)
                    Capsule().fill(ink.ink).frame(width: x + 5, height: 3)
                    Circle().fill(ink.ink).frame(width: 10, height: 10).offset(x: x)
                }
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                value = range.upperBound - min(max((d.location.x - 5) / w, 0), 1) * (range.upperBound - range.lowerBound)
            })
        }
        .accessibilityElement().accessibilityLabel("See-through")
        .accessibilityValue("\(Int(((1 - value) * 100).rounded())) percent")
        .accessibilityAdjustableAction { value = min(max(value + ($0 == .increment ? -0.05 : 0.05), range.lowerBound), range.upperBound) }
    }
}

struct NotesScroll: View {
    let model: Model, ink: Ink
    @Local private var position = ScrollPosition(edge: .top)
    @Local private var offset = 0.0
    @Local private var limit = 0.0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array((model.slide?.blocks ?? []).enumerated()), id: \.offset) { n, b in
                    VStack(alignment: .leading, spacing: 4) {
                        // What you say comes first and needs no heading.
                        if !b.label.isEmpty, !(n == 0 && b.label == "Say") { Text(b.label).font(.system(size: 12, weight: .bold)).foregroundStyle(ink.grey) }
                        ForEach(Array(b.lines.enumerated()), id: \.offset) { _, l in line(l, first: n == 0) }
                    }
                }
            }
            .foregroundStyle(ink.ink).frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, model.talk?.isSpeech == true ? 2 : 9).padding(.bottom, 14).padding(.trailing, 12)
        }
        .scrollIndicators(.never)
        // The last line fades out while there is more below.
        .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(offset < limit - 1 ? 0.15 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 16) } }
        .scrollPosition($position)
        .onScrollGeometryChange(for: [Double].self) { [$0.contentOffset.y, max(0, $0.contentSize.height - $0.containerSize.height), $0.containerSize.height] } action: { _, v in offset = v[0]; limit = v[1]; page = v[2] }
        .onChange(of: model.scrollStep) { _, s in
            withAnimation(.easeOut(duration: 0.2)) { position.scrollTo(y: min(max(offset + (s > 0 ? 1 : -1) * page * 0.6, 0), limit)) }
        }
    }
    @Local private var page = 200.0

    /// What to say leads; questions and reminders are one step smaller.
    @ViewBuilder private func line(_ l: Line, first: Bool) -> some View {
        let size = first ? model.textSize : max(12, model.textSize - 1)
        switch l {
        case .paragraph(let t): Self.styled(t).font(.system(size: size, weight: first ? .medium : .regular)).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
        case .bullet(let t):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Rectangle().fill(ink.ink).frame(width: 6, height: 1.5).offset(y: -size * 0.28)
                Self.styled(t).font(.system(size: size)).lineSpacing(1).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    static func styled(_ s: String) -> Text {
        Text((try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
    }
}
