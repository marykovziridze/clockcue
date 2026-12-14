import AppKit
import WebKit

public struct IngestError: Error, LocalizedError {
    let text: String
    init(_ t: String) { text = t }
    public var errorDescription: String? { text }
}

/// A web page opened out of sight, with the web switched off: decks and speech pages build themselves with script,
/// so they have to run, and nothing in them may leave the Mac.
@MainActor
final class OfflinePage: NSObject, WKNavigationDelegate {
    static let size = CGSize(width: 1280, height: 720)
    let web: WKWebView
    private let window: NSWindow
    private var done: CheckedContinuation<Void, Error>?

    static func open(_ file: URL) async throws -> OfflinePage {
        let rules = "[" + ["http", "ws", "ftp"].map { #"{"trigger":{"url-filter":"^\#($0)"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"
        guard let list = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "clockcue-offline", encodedContentRuleList: rules)
        else { throw IngestError("Could not switch the web off, so nothing was opened.") }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(list)
        let still = "const s=document.createElement('style');s.textContent='*,*::before,*::after{transition:none!important;animation-duration:0s!important;animation-delay:0s!important;scroll-behavior:auto!important}';document.documentElement.appendChild(s)"
        config.userContentController.addUserScript(WKUserScript(source: still, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        let p = OfflinePage(config)
        let file = file.standardizedFileURL
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            p.done = c
            p.web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak p] in p?.finish(IngestError("\(file.lastPathComponent) took too long to open.")) }
        }
        try await Task.sleep(for: .milliseconds(500))
        return p
    }
    private init(_ config: WKWebViewConfiguration) {
        let r = CGRect(origin: .zero, size: Self.size)
        web = WKWebView(frame: r, configuration: config)
        // Never put on screen; a web view without any window does not draw.
        window = NSWindow(contentRect: r, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        super.init()
        web.navigationDelegate = self
    }
    private func finish(_ e: Error?) {
        guard let c = done else { return }
        done = nil
        if let e { c.resume(throwing: e) } else { c.resume() }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { finish(nil) }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { finish(e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { finish(e) }

    func json<T: Decodable>(_ script: String, as: T.Type) async throws -> T {
        guard let s = try await web.evaluateJavaScript(script) as? String else { throw IngestError("The page could not be read.") }
        return try JSONDecoder().decode(T.self, from: Data(s.utf8))
    }
    func picture() async throws -> Data {
        let c = WKSnapshotConfiguration(); c.rect = CGRect(origin: .zero, size: Self.size); c.snapshotWidth = 1280
        let i = try await web.takeSnapshot(configuration: c)
        guard let t = i.tiffRepresentation, let d = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { throw IngestError("A slide picture could not be made.") }
        return d
    }
}
