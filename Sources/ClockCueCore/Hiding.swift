import Foundation

/// Tells from a picture of the screen whether a window was left out of it.
///
/// Two patterns make the answer provable. A normal window, the plate, shows one pattern, and a hidden window with the
/// other pattern lies on top of part of it. "Hidden" means the plate was seen right through the hidden window. Finding
/// nothing, or a blank box, is never taken for hidden.
public enum Hiding {
    /// Eight by eight cells, half of them dark. The two patterns have nothing in common, so neither passes for the other.
    public enum Mark: UInt64, Sendable {
        case plate = 0xf686c9da5697661, hidden = 0xce9f9538e123b3a
        public func dark(_ row: Int, _ column: Int) -> Bool { rawValue >> UInt64(row * 8 + column) & 1 == 1 }
    }
    /// A place on the display, in points from its top left corner.
    public struct Spot: Codable, Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    }
    /// What to look at: the bare plate, and the plate behind each hidden window.
    public struct Scene: Codable, Equatable, Sendable {
        public var display: UInt32, width, height: Double, bare: Spot, covered: [Spot]
        public init(display: UInt32, width: Double, height: Double, bare: Spot, covered: [Spot]) {
            self.display = display; self.width = width; self.height = height; self.bare = bare; self.covered = covered
        }
    }
    public enum Verdict: String, Codable, Sendable { case hidden, visible, blank, unsure, permission }

    /// One captured picture, four bytes a pixel in the order blue, green, red, alpha.
    public struct Frame {
        let base: UnsafeRawPointer, width, height, rowBytes: Int
        public init(base: UnsafeRawPointer, width: Int, height: Int, rowBytes: Int) { self.base = base; self.width = width; self.height = height; self.rowBytes = rowBytes }
        func light(_ x: Int, _ y: Int) -> Double {
            let p = base + y * rowBytes + x * 4
            return (Double(p.load(as: UInt8.self)) * 0.07 + Double(p.load(fromByteOffset: 1, as: UInt8.self)) * 0.72 + Double(p.load(fromByteOffset: 2, as: UInt8.self)) * 0.21) / 255
        }
    }

    /// How strongly each pattern shows at a spot, from 0 to 1. The patterns flip between dark and light while they are up,
    /// so the sign does not matter. Nil when the spot is one even colour or not in the picture.
    static func strength(_ s: Spot, in f: Frame, of scene: Scene) -> (plate: Double, hidden: Double)? {
        let kx = Double(f.width) / scene.width, ky = Double(f.height) / scene.height
        var cells = [Double]()
        for r in 0..<8 { for c in 0..<8 {
            var sum = 0.0
            // The middle of a cell, away from the soft edges of a scaled picture.
            for dy in [0.35, 0.5, 0.65] { for dx in [0.35, 0.5, 0.65] {
                let x = Int((s.x + (Double(c) + dx) / 8 * s.width) * kx), y = Int((s.y + (Double(r) + dy) / 8 * s.height) * ky)
                guard x >= 0, y >= 0, x < f.width, y < f.height else { return nil }
                sum += f.light(x, y)
            } }
            cells.append(sum / 9)
        } }
        let mean = cells.reduce(0, +) / 64, spread = cells.reduce(0) { $0 + abs($1 - mean) }
        guard spread / 64 > 0.05 else { return nil }
        func match(_ m: Mark) -> Double {
            abs(cells.enumerated().reduce(0) { $0 + ($1.element - mean) * (m.dark($1.offset / 8, $1.offset % 8) ? -1 : 1) }) / spread
        }
        return (match(.plate), match(.hidden))
    }

    /// Adds up what a second or two of pictures show.
    public struct Judge {
        let scene: Scene
        private var good = 0, bad = 0, blank = 0, leaked = false
        public static let needed = 8
        public init(_ s: Scene) { scene = s }
        public var enough: Bool { good >= Self.needed }

        public mutating func add(_ f: Frame) {
            let bare = strength(scene.bare, in: f, of: scene), ok = (bare?.plate ?? 0) > 0.9
            let spots = scene.covered.map { strength($0, in: f, of: scene) }
            // One picture with the hidden pattern is enough, and so is a faint trace of it.
            if spots.contains(where: { ($0?.hidden ?? 0) > (ok ? 0.12 : 0.6) }) { leaked = true }
            guard ok else { if good > 0 { bad += 1 }; return }
            good += 1
            if spots.contains(where: { ($0?.plate ?? 0) < 0.9 }) { blank += 1 }
        }
        public var verdict: Verdict {
            if leaked { return .visible }
            guard enough, bad * 5 <= good else { return .unsure }
            return blank == 0 ? .hidden : blank * 2 > good ? .blank : .unsure
        }
    }
}

/// What you saw in a real call, and the versions it was true for.
public struct Seen: Codable, Equatable, Sendable {
    public var hidden: Bool, date: Date, app: String, macOS: String, clockcue: String
    public init(hidden: Bool, date: Date, app: String, macOS: String, clockcue: String) {
        self.hidden = hidden; self.date = date; self.app = app; self.macOS = macOS; self.clockcue = clockcue
    }
    /// What has changed since, in words; empty while the result still stands.
    public func changed(app a: String, name: String, macOS m: String, clockcue c: String) -> [String] {
        (a == app ? [] : [name]) + (m == macOS ? [] : ["macOS"]) + (c == clockcue ? [] : ["ClockCue"])
    }
}
