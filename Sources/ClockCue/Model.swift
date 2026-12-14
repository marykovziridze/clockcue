import AppKit
import SwiftUI
import ClockCueCore

@MainActor @Observable
final class Model {
    var folders: [URL] = []
    var folder: URL?
    var talk: Talk?
    var index = 0
    var message: String?
    /// The pointer is on the window.
    var pointed = false
    /// How solid the paper is. The words on it always stay solid.
    var paper: Double { didSet { store.set(paper, forKey: "paper") } }
    var textSize: Double { didSet { store.set(textSize, forKey: "textSize") } }
    /// Asks the notes to scroll: the number changes on each request, its sign is the direction.
    var scrollStep = 0
    var startedAt: Date?
    var banked: TimeInterval = 0

    static let paperRange = 0.7...1.0
    static let textRange = 12.0...30.0
    let store: UserDefaults
    let root: URL
    private var stamp: Date?

    init(store: UserDefaults = .standard, root: URL = Library.root) {
        self.store = store; self.root = root
        paper = min(max(store.object(forKey: "paper") as? Double ?? 0.88, Self.paperRange.lowerBound), 1)
        textSize = min(max(store.object(forKey: "textSize") as? Double ?? 15, Self.textRange.lowerBound), Self.textRange.upperBound)
        refresh()
        let last = store.string(forKey: "talk")
        if let f = folders.first(where: { $0.lastPathComponent == last }) ?? folders.first {
            open(f, at: f.lastPathComponent == last ? store.integer(forKey: "slide") : 0)
        }
    }

    var slide: Slide? { talk.flatMap { $0.slides.indices.contains(index) ? $0.slides[index] : nil } }
    var count: Int { talk?.slides.count ?? 0 }
    func refresh() { folders = Library.folders(in: root) }

    func open(_ f: URL, at i: Int = 0) {
        guard let t = Library.load(f) else { message = "Could not read this talk."; return }
        folder = f; talk = t; stamp = modified(f)
        index = min(max(i, 0), max(t.slides.count - 1, 0))
        startedAt = nil; banked = 0; message = nil
        store.set(f.lastPathComponent, forKey: "talk"); store.set(index, forKey: "slide")
    }
    /// Picks up edits to talk.md without losing the place or the timer.
    func reloadIfChanged() {
        guard let f = folder, let m = modified(f), m != stamp, let t = Library.load(f) else { return }
        talk = t; stamp = m; index = min(index, max(t.slides.count - 1, 0))
    }
    private func modified(_ f: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: f.appendingPathComponent("talk.md").path))?[.modificationDate] as? Date
    }

    func go(_ by: Int) {
        guard count > 0 else { return }
        index = min(max(index + by, 0), count - 1)
        store.set(index, forKey: "slide")
    }
    func scroll(_ direction: Int) { scrollStep = (abs(scrollStep) + 1) * direction }

    func elapsed(at now: Date) -> TimeInterval { banked + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    func toggleTimer(at now: Date = Date()) {
        if startedAt != nil { banked = elapsed(at: now); startedAt = nil } else { startedAt = now }
    }
    func late(at now: Date) -> Bool { slide?.endMinute.map { elapsed(at: now) > Double($0) * 60 } ?? false }

    /// The talk was deleted: nothing of it stays on screen.
    func close(_ f: URL) { if folder == f { folder = nil; talk = nil; index = 0; startedAt = nil; banked = 0 } }
}

/// Slide pictures, kept in memory so that typing and turning slides never wait for the disk.
@MainActor
enum Pictures {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 120; return c }()
    static func of(_ name: String?, in folder: URL?) -> NSImage? {
        guard let name, let folder, let u = Library.image(name, in: folder),
              let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { return nil }
        let key = "\(u.path)|\(d.timeIntervalSince1970)" as NSString
        if let i = cache.object(forKey: key) { return i }
        guard let i = NSImage(contentsOf: u) else { return nil }
        cache.setObject(i, forKey: key)
        return i
    }
}
