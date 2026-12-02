import Foundation
import SwiftUI
import WebKit

/// The parts of a run that the block shows under itself. The full trace (every step) stays as JSON in `trace` and is
/// handed to the visualizer as is. The format is described in backend/app/runner/tracer.py.
struct RunOutput {
    struct Failure: Decodable {
        let type: String
        let message: String
        let line: Int?
    }

    let trace: Data
    let stdout: String
    let error: Failure?
    let truncated: Bool
    let place: RunPlace

    init(trace: Data, place: RunPlace) throws {
        struct Summary: Decodable {
            let stdout: String?
            let error: Failure?
            let truncated: Bool?
        }
        let summary = try JSONDecoder().decode(Summary.self, from: trace)
        self.trace = trace
        self.stdout = summary.stdout ?? ""
        self.error = summary.error
        self.truncated = summary.truncated ?? false
        self.place = place
    }

    /// A run that never started (Python didn't load, the server refused...). Still a valid trace for the visualizer.
    static func failed(code: String, label: String, type: String, message: String, place: RunPlace) -> RunOutput {
        let json: [String: Any] = [
            "code": code, "block": "1", "blocks": ["1": ["label": label, "code": code]],
            "steps": [], "stdout": "", "truncated": false,
            "error": ["type": type, "message": message, "line": NSNull(), "block": "1"],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        return RunOutput(failure: data, message: message, type: type, place: place)
    }

    private init(failure data: Data, message: String, type: String, place: RunPlace) {
        trace = data
        stdout = ""
        error = Failure(type: type, message: message, line: nil)
        truncated = false
        self.place = place
    }
}

extension RunOutput.Failure {
    init(type: String, message: String, line: Int?) {
        self.type = type
        self.message = message
        self.line = line
    }
}

/// Where code runs. On the iPad is the default: each person's code runs on their own device, so no server runs it.
enum RunPlace: String, CaseIterable, Identifiable {
    case device, server
    var id: String { rawValue }
    var title: String { self == .device ? "On this iPad" : "On the server" }
}

/// Runs one block. `history` is the code of the blocks run earlier on the same page since Restart, oldest first:
/// a runner that lost its variables (or never keeps any, like the server) runs those first, quietly.
protocol CodeRunner: AnyObject {
    func run(code: String, label: String, history: [String], session: UUID) async throws -> Data
    func reset(session: UUID) async
}

enum RunnerError: LocalizedError {
    case pythonDidNotLoad(String)
    case timedOut
    case missingResource(String)

    var errorDescription: String? {
        switch self {
        case .pythonDidNotLoad(let why): return "Python didn't load on this iPad: \(why)"
        case .timedOut: return "Stopped after \(Int(PyodideRunner.runTimeout)) seconds. Is there a loop that never ends?"
        case .missingResource(let name):
            return "\(name) isn't in the app. Add it to the Xcode target (see demo/README.md)."
        }
    }
}

// MARK: - On the iPad (Pyodide in a hidden web view)

/// Runs the same tracer the server uses (tracer.py) with Pyodide, Python compiled for the web, inside a hidden
/// `WKWebView`. Python downloads from the jsDelivr CDN the first time (about 10 MB, needs internet), then the web
/// view's cache keeps it.
///
/// Each page has its own session that keeps variables between runs (like Jupyter). A run that doesn't finish in
/// `runTimeout` seconds can't be interrupted inside the web view, so the whole web view is thrown away (which loses
/// every page's variables; the next run replays `history` to rebuild them).
@MainActor
final class PyodideRunner: NSObject, CodeRunner, WKNavigationDelegate {
    static let runTimeout: TimeInterval = 5
    static let loadTimeout: TimeInterval = 90
    static let maxSteps = 1000

    /// The view the hidden web view lives in. `RunnerHost` puts it in the window, because iOS may pause web views
    /// that aren't in one.
    let container = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var webView: WKWebView?
    private var loading: Task<WKWebView, Error>?
    private var pageLoaded: CheckedContinuation<Void, Error>?
    private var liveSessions: Set<UUID> = []

    func run(code: String, label: String, history: [String], session: UUID) async throws -> Data {
        let web = try await loadedWebView()
        let isNew = !liveSessions.contains(session)
        liveSessions.insert(session)
        let args: [String: Any] = [
            "session": session.uuidString, "code": code, "label": label,
            "history": isNew ? history : [], "maxSteps": Self.maxSteps,
        ]
        let json: String
        do {
            json = try await withTimeout(Self.runTimeout) {
                let result = try await web.callAsyncJavaScript(
                    "return await devpadRun(session, code, label, history, maxSteps);",
                    arguments: args, contentWorld: .page)
                guard let text = result as? String else { throw RunnerError.pythonDidNotLoad("the runner gave no answer") }
                return text
            }
        } catch RunnerError.timedOut {
            throwAwayWebView()
            throw RunnerError.timedOut
        }
        return Data(json.utf8)
    }

    func reset(session: UUID) async {
        liveSessions.remove(session)
        guard let web = webView else { return }
        _ = try? await web.callAsyncJavaScript("devpadReset(session); return true;",
                                               arguments: ["session": session.uuidString], contentWorld: .page)
    }

    /// Starts downloading Python early (e.g. when a page with code blocks opens) so the first Run is quick.
    func warmUp() {
        Task { _ = try? await loadedWebView() }
    }

    private func loadedWebView() async throws -> WKWebView {
        if let loading { return try await loading.value }
        let task = Task { () throws -> WKWebView in try await self.makeWebView() }
        loading = task
        do {
            return try await task.value
        } catch {
            loading = nil
            throwAwayWebView()
            throw error
        }
    }

    private func makeWebView() async throws -> WKWebView {
        guard let htmlURL = Bundle.main.url(forResource: "runner", withExtension: "html"),
              let html = try? String(contentsOf: htmlURL) else { throw RunnerError.missingResource("runner.html") }
        guard let tracerURL = Bundle.main.url(forResource: "tracer", withExtension: "py"),
              let tracer = try? String(contentsOf: tracerURL) else { throw RunnerError.missingResource("tracer.py") }

        let web = WKWebView(frame: container.bounds, configuration: WKWebViewConfiguration())
        web.navigationDelegate = self
        web.isHidden = true
        container.addSubview(web)
        webView = web

        // The page's address is the CDN's, so the browser treats Pyodide's files as coming from the same place.
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            pageLoaded = c
            web.loadHTMLString(html, baseURL: URL(string: "https://cdn.jsdelivr.net/"))
        }
        do {
            _ = try await withTimeout(Self.loadTimeout) {
                try await web.callAsyncJavaScript("await devpadInit(tracer); return true;",
                                                  arguments: ["tracer": tracer], contentWorld: .page)
            }
        } catch RunnerError.timedOut {
            throw RunnerError.pythonDidNotLoad("it took too long. Is the internet reachable?")
        } catch {
            throw RunnerError.pythonDidNotLoad(error.localizedDescription)
        }
        return web
    }

    private func throwAwayWebView() {
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        loading = nil
        liveSessions.removeAll()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded?.resume()
        pageLoaded = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageLoaded?.resume(throwing: error)
        pageLoaded = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageLoaded?.resume(throwing: error)
        pageLoaded = nil
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { throwAwayWebView() }   // e.g. the code used too much memory
    }
}

/// Puts the runner's hidden web view in the window. Add it once to the editor, at 1x1 points.
struct RunnerHost: UIViewRepresentable {
    let runner: PyodideRunner
    func makeUIView(context: Context) -> UIView { runner.container }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Runs `work`, or throws `RunnerError.timedOut` after `seconds` (the work is abandoned, not stopped).
@MainActor
func withTimeout<T>(_ seconds: TimeInterval, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        let once = Once()
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if once.claim() { c.resume(throwing: RunnerError.timedOut) }
        }
        Task { @MainActor in
            do {
                let value = try await work()
                if once.claim() { timer.cancel(); c.resume(returning: value) }
            } catch {
                if once.claim() { timer.cancel(); c.resume(throwing: error) }
            }
        }
    }
}

/// Lets exactly one of two racing tasks finish a continuation.
@MainActor
private final class Once {
    private var done = false
    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}

// MARK: - On the server

/// Runs code with the backend's `POST /run` (only works when the server has RUNNER_ENABLED=1). The server keeps
/// nothing between runs, so every run sends the page's history.
final class ServerRunner: CodeRunner {
    private let api: APIClient
    init(api: APIClient) { self.api = api }

    func run(code: String, label: String, history: [String], session: UUID) async throws -> Data {
        try await api.runCode(code, history: history)
    }

    func reset(session: UUID) async {}
}

// MARK: - Runs on a page

/// Runs blocks and remembers, per page, which blocks ran (so later blocks can use their variables) and each block's
/// latest output. Outputs live only in memory: they are gone when the editor closes.
@MainActor
final class RunCoordinator: ObservableObject {
    private struct PageRuns {
        var session = UUID()
        var history: [(code: String, label: String)] = []
    }

    @Published private(set) var outputs: [UUID: RunOutput] = [:]   // by block id
    @Published private(set) var running: UUID?                      // the block running now
    @Published private(set) var status = ""                         // e.g. "Loading Python…"

    let device = PyodideRunner()
    var server: ServerRunner?
    private var pages: [UUID: PageRuns] = [:]

    /// Runs the block and keeps its output. Blocks run one at a time.
    func run(_ block: CodeBlock, label: String, pageId: UUID, place: RunPlace) async {
        guard running == nil else { return }
        running = block.id
        status = place == .device ? "Running…" : "Running on the server…"
        defer { running = nil; status = "" }

        var page = pages[pageId] ?? PageRuns()
        let history = page.history.map(\.code)
        var output: RunOutput
        do {
            let raw = try await runner(for: place).run(code: block.code, label: label, history: history,
                                                       session: page.session)
            output = try RunOutput(trace: relabel(raw, history: page.history, label: label), place: place)
            if output.error?.type != "Timeout" {
                page.history.append((block.code, label))
            }
        } catch RunnerError.timedOut {
            output = .failed(code: block.code, label: label, type: "Timeout",
                             message: RunnerError.timedOut.errorDescription ?? "", place: place)
        } catch RunnerError.pythonDidNotLoad(let why) where server != nil && place == .device {
            // No internet the first time, for example: try the server instead.
            status = "Python didn't load here, trying the server…"
            do {
                let raw = try await runner(for: .server).run(code: block.code, label: label, history: history,
                                                             session: page.session)
                output = try RunOutput(trace: relabel(raw, history: page.history, label: label), place: .server)
                page.history.append((block.code, label))
            } catch {
                output = .failed(code: block.code, label: label, type: "Couldn't run",
                                 message: "\(why)\nThe server couldn't run it either: \(error.localizedDescription)",
                                 place: place)
            }
        } catch {
            output = .failed(code: block.code, label: label, type: "Couldn't run",
                             message: error.localizedDescription, place: place)
        }
        pages[pageId] = page
        outputs[block.id] = output
    }

    /// Forgets every variable on the page and every output shown under its blocks.
    func restart(pageId: UUID, blockIds: [UUID]) async {
        if let page = pages.removeValue(forKey: pageId) { await device.reset(session: page.session) }
        blockIds.forEach { outputs[$0] = nil }
    }

    func clearOutput(_ blockId: UUID) { outputs[blockId] = nil }

    private func runner(for place: RunPlace) throws -> CodeRunner {
        switch place {
        case .device: return device
        case .server:
            guard let server else { throw RunnerError.pythonDidNotLoad("no server is set up") }
            return server
        }
    }

    /// The server (and a rebuilt session) label earlier blocks "Earlier block 1", "Earlier block 2"... and the current
    /// one "This block". Put the real block names back so the visualizer says "Block 2" instead.
    private func relabel(_ raw: Data, history: [(code: String, label: String)], label: String) -> Data {
        guard var trace = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              var blocks = trace["blocks"] as? [String: Any] else { return raw }
        for (key, value) in blocks {
            guard var info = value as? [String: Any], let old = info["label"] as? String else { continue }
            if old == "This block" {
                info["label"] = label
            } else if old.hasPrefix("Earlier block "), let n = Int(old.dropFirst("Earlier block ".count)),
                      history.indices.contains(n - 1) {
                info["label"] = history[n - 1].label
            }
            blocks[key] = info
        }
        trace["blocks"] = blocks
        return (try? JSONSerialization.data(withJSONObject: trace)) ?? raw
    }
}
