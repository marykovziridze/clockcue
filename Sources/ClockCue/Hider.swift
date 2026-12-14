import AppKit
import SwiftUI
import ScreenCaptureKit
import ClockCueCore

extension NSWindow {
    /// The one way ClockCue hides a window. The check hides its test window by the same call.
    func leaveOutOfCapture() { sharingType = .none }
}

/// The pattern the check looks for. It flips a few times a second: screens are only captured again when something
/// changes, and a window that shows up just after a change has to be caught too.
final class MarkView: NSView {
    let mark: Hiding.Mark, columns: Int
    var inverted = false { didSet { needsDisplay = true } }
    init(_ m: Hiding.Mark, columns: Int = 1) { mark = m; self.columns = columns; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        (mark == .plate ? NSColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1) : NSColor(srgbRed: 0.70, green: 0.14, blue: 0.10, alpha: 1)).setFill()
        let w = bounds.width / Double(columns), cw = w / 8, ch = bounds.height / 8
        for n in 0..<columns { for r in 0..<8 { for c in 0..<8 where mark.dark(r, c) != inverted {
            NSRect(x: Double(n) * w + Double(c) * cw, y: Double(r) * ch, width: cw, height: ch).fill()
        } } }
    }
}

/// Puts up the test windows, has a second process capture the screen the way a meeting app does, and cleans up.
@MainActor
enum Hider {
    static let side = 96.0

    static func window(_ m: Hiding.Mark, _ frame: NSRect, columns: Int = 1, level: Int) -> NSPanel {
        let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + level)
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.animationBehavior = .none; w.hasShadow = false; w.ignoresMouseEvents = true; w.isReleasedWhenClosed = false; w.hidesOnDeactivate = false
        w.contentView = MarkView(m, columns: columns)
        if m == .hidden { w.leaveOutOfCapture() } else { w.sharingType = .readOnly }
        return w
    }

    /// Where the two squares go: low on the screen, or high when the notes are there.
    static func squares(on s: NSRect, avoiding n: NSRect) -> NSRect {
        let low = NSRect(x: (s.midX - side).rounded(), y: s.minY + 40, width: side * 2, height: side)
        return low.insetBy(dx: -10, dy: -10).intersects(n) ? NSRect(x: low.minX, y: s.maxY - 40 - side, width: low.width, height: side) : low
    }
    static func spot(_ r: NSRect, on s: NSRect) -> Hiding.Spot { .init(x: r.minX - s.minX, y: s.maxY - r.maxY, width: r.width, height: r.height) }
    static func scene(display: UInt32, screen: NSRect, squares q: NSRect, notes: NSRect) -> Hiding.Scene {
        let half = NSRect(x: q.minX, y: q.minY, width: q.width / 2, height: q.height)
        return .init(display: display, width: screen.width, height: screen.height, bare: spot(half, on: screen),
                     covered: [spot(half.offsetBy(dx: half.width, dy: 0), on: screen), spot(notes, on: screen)])
    }

    static func run(_ notes: NotesPanel) async -> (Hiding.Verdict, String?) {
        guard CGPreflightScreenCaptureAccess() else { CGRequestScreenCaptureAccess(); return (.permission, nil) }
        guard let s = notes.screen ?? NSScreen.main, let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32, s.frame.contains(notes.frame)
        else { return (.unsure, "Move the notes window fully onto one screen first.") }

        let q = squares(on: s.visibleFrame, avoiding: notes.frame), right = NSRect(x: q.midX, y: q.minY, width: q.width / 2, height: q.height)
        let plate = window(.plate, q, columns: 2, level: 1), probe = window(.hidden, right, level: 2), under = window(.plate, notes.frame, level: 0)
        // The real notes window is tested too, with the pattern in place of the speech.
        let speech = notes.contentView, shown = notes.isVisible, cover = MarkView(.hidden)
        notes.contentView = cover
        notes.orderFrontRegardless(); under.order(.below, relativeTo: notes.windowNumber)
        plate.orderFrontRegardless(); probe.orderFrontRegardless()
        let marks = [plate, probe, under].compactMap { $0.contentView as? MarkView } + [cover]
        let flip = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in MainActor.assumeIsolated { marks.forEach { $0.inverted.toggle() } } }
        defer {
            flip.invalidate()
            [probe, plate, under].forEach { $0.orderOut(nil) }
            if !shown { notes.orderOut(nil) }
            notes.contentView = speech
        }
        try? await Task.sleep(for: .milliseconds(300))
        return (await look(scene(display: id, screen: s.frame, squares: q, notes: notes.frame)), nil)
    }

    /// Runs `ClockCue --look`. A window may stay readable to the app that owns it, so the look is taken from outside.
    static func look(_ scene: Hiding.Scene) async -> Hiding.Verdict {
        guard let exe = Bundle.main.executableURL, let json = try? JSONEncoder().encode(scene) else { return .unsure }
        let p = Process(), out = Pipe()
        p.executableURL = exe; p.arguments = ["--look", String(decoding: json, as: UTF8.self)]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        let code: Int32 = await withCheckedContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: -1); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if p.isRunning { p.terminate() } }
        }
        guard code == 0 else { return .unsure }
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Hiding.Verdict(rawValue: said) ?? .unsure
    }
}

/// The second process: captures the whole display for a moment, with no window left out on request. Pictures are judged
/// in memory and dropped.
final class Looker: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "look")
    private var judge: Hiding.Judge
    private let scene: Hiding.Scene
    init(_ s: Hiding.Scene) { scene = s; judge = .init(s) }

    static func run(_ json: String) async -> Hiding.Verdict {
        guard let s = try? JSONDecoder().decode(Hiding.Scene.self, from: Data(json.utf8)) else { return .unsure }
        guard CGPreflightScreenCaptureAccess() else { return .permission }
        return await Looker(s).look()
    }
    private func look() async -> Hiding.Verdict {
        guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let d = all.displays.first(where: { $0.displayID == scene.display }) else { return .unsure }
        let c = SCStreamConfiguration()
        c.width = Int(scene.width); c.height = Int(scene.height); c.showsCursor = false
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let stream = SCStream(filter: SCContentFilter(display: d, excludingWindows: []), configuration: c, delegate: self)
        do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue); try await stream.startCapture() } catch { return .unsure }
        try? await Task.sleep(for: .milliseconds(1500))
        for _ in 0..<15 where !queue.sync(execute: { judge.enough }) { try? await Task.sleep(for: .milliseconds(200)) }
        // Judged before the capture stops, while every test window is still up.
        let v = queue.sync { judge.verdict }
        try? await stream.stopCapture()
        return v
    }
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete, let p = b.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(p) else { return }
        judge.add(.init(base: base, width: CVPixelBufferGetWidth(p), height: CVPixelBufferGetHeight(p), rowBytes: CVPixelBufferGetBytesPerRow(p)))
    }
}

/// The last check and the calls you confirmed.
@MainActor @Observable
final class HidingLog {
    struct App: Identifiable { var id: String, name: String, product: String, version: String }
    struct Last: Codable, Equatable { var verdict: Hiding.Verdict, date: Date, macOS: String, clockcue: String }
    var calls: [String: Seen] { didSet { save(calls, "hidingCalls") } }
    var last: Last? { didSet { save(last, "hidingCheck") } }
    var problem: String?
    var running = false
    var apps: [App] = []
    var check: () async -> (Hiding.Verdict, String?) = { (.unsure, nil) }
    let store: UserDefaults, macOS: String, clockcue: String

    /// Google Meet has no app of its own: the browser does the capturing, so each browser counts apart.
    static let known = [("com.microsoft.teams2", "Teams", "Teams"), ("us.zoom.xos", "Zoom", "Zoom"), ("com.apple.Safari", "Google Meet in Safari", "Safari"),
                        ("com.google.Chrome", "Google Meet in Chrome", "Chrome"), ("com.microsoft.edgemac", "Google Meet in Edge", "Edge"), ("org.mozilla.firefox", "Google Meet in Firefox", "Firefox"),
                        ("company.thebrowser.Browser", "Google Meet in Arc", "Arc"), ("com.brave.Browser", "Google Meet in Brave", "Brave"),
                        ("Cisco-Systems.Spark", "Webex", "Webex"), ("com.tinyspeck.slackmacgap", "Slack", "Slack"), ("com.hnc.Discord", "Discord", "Discord")]

    init(store: UserDefaults = .standard, macOS: String = ProcessInfo.processInfo.operatingSystemVersionString,
         clockcue: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") {
        self.store = store; self.macOS = macOS; self.clockcue = clockcue
        func read<T: Decodable>(_ k: String) -> T? { store.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        calls = read("hidingCalls") ?? [:]; last = read("hidingCheck")
    }
    private func save<T: Encodable>(_ v: T, _ k: String) { store.set(try? JSONEncoder().encode(v), forKey: k) }

    func refresh() {
        apps = Self.known.compactMap { id, name, product in
            guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  let i = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")) else { return nil }
            return App(id: id, name: name, product: product, version: i["CFBundleShortVersionString"] as? String ?? "")
        }
    }
    func record(_ a: App, hidden: Bool, at d: Date = Date()) { calls[a.id] = Seen(hidden: hidden, date: d, app: a.version, macOS: macOS, clockcue: clockcue) }

    func run() {
        guard !running else { return }
        running = true; problem = nil
        Task {
            let (v, why) = await check()
            running = false
            switch v {
            case .hidden, .visible, .blank: last = Last(verdict: v, date: Date(), macOS: macOS, clockcue: clockcue)
            // An old result must not stand beside a check that failed.
            case .permission: last = nil; problem = "Allow ClockCue in System Settings > Privacy & Security > Screen & System Audio Recording, then quit and open ClockCue again."
            case .unsure: last = nil; problem = (why ?? "The normal test square was not found, so the result can't be trusted. Try again without touching anything.")
            }
        }
    }
}

/// Is it hidden? First on this Mac, then in real calls.
struct HidingView: View {
    @Bindable var log: HidingLog
    let ink: Ink

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("Hiding").font(.system(size: 20, weight: .bold))
                    Spacer()
                    Button { log.run() } label: {
                        Text(log.running ? "Checking" : "Check now").font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.paper).padding(.horizontal, 18).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 8).fill(ink.ink)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(log.running).opacity(log.running ? 0.5 : 1)
                }
                .frame(height: 68)
                ink.line.frame(height: 1)
                result.padding(.vertical, 18)
                ink.line.frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text("In real calls").font(.system(size: 15, weight: .bold))
                    Text("Share your whole screen, look at the call on your phone, and press what you saw.").font(.system(size: 13)).foregroundStyle(ink.grey)
                }
                .padding(.top, 18).padding(.bottom, 8)
                ForEach(log.apps) { a in
                    row(a)
                    ink.line.frame(height: 1)
                }
                if log.apps.isEmpty { Text("No meeting app or browser found.").font(.system(size: 13)).foregroundStyle(ink.grey) }
            }
            .foregroundStyle(ink.ink).padding(.horizontal, 20).padding(.bottom, 20)
        }
        .onAppear { log.refresh() }
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(headline.0).font(.system(size: 15, weight: .bold)).foregroundStyle(headline.2 ? ink.red : ink.ink)
            Text(headline.1).font(.system(size: 13)).foregroundStyle(ink.grey)
        }
        .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
    }
    private var headline: (String, String, Bool) {
        if log.running { return ("Checking", "Two squares and a pattern on the notes window show for a few seconds.", false) }
        if let p = log.problem { return ("Couldn't check", p, true) }
        guard let l = log.last else { return ("Not checked yet", "Takes a few seconds and shows test patterns on your screen. Don't run it while you share.", false) }
        let day = l.date.formatted(.dateTime.day().month().year())
        if l.macOS != log.macOS || l.clockcue != log.clockcue { return ("Check again", "\(l.macOS != log.macOS ? "macOS" : "ClockCue") changed since \(day).", true) }
        switch l.verdict {
        case .hidden: return ("Hidden from macOS capture", "\(day). A meeting app can capture another way, so test each one below.", false)
        case .blank: return ("Others see a blank box", "\(day). Your words don't show, but a box covers part of your screen.", true)
        default: return ("Visible", "\(day). Others can see your notes. Don't use ClockCue in a call.", true)
        }
    }

    private func row(_ a: HidingLog.App) -> some View {
        let s = log.calls[a.id], changed = s?.changed(app: a.version, name: a.product, macOS: log.macOS, clockcue: log.clockcue) ?? []
        let day = s?.date.formatted(.dateTime.day().month().year()) ?? ""
        let state: (String, Bool) = s == nil ? ("Not tested", false)
            : s!.hidden ? (changed.isEmpty ? ("Hidden, \(day)", false) : ("Test again: \(changed.joined(separator: " and ")) changed since \(day)", true))
            : ("Visible, \(day)", true)
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).font(.system(size: 14, weight: .semibold))
                Text(state.0).font(.system(size: 13, weight: state.1 ? .medium : .regular)).foregroundStyle(state.1 ? ink.red : ink.grey)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button("It was hidden") { log.record(a, hidden: true) }.accessibilityLabel("\(a.name): it was hidden")
            Button("It was visible") { log.record(a, hidden: false) }.accessibilityLabel("\(a.name): it was visible")
        }
        .buttonStyle(Press(ink: ink)).padding(.vertical, 10).padding(.trailing, -6)
    }
}
