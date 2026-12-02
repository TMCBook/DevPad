import SwiftUI
import WebKit

/// A run to show in the visualizer sheet.
struct VisualizedRun: Identifiable {
    let id = UUID()
    let title: String
    let trace: Data
}

/// Steps through a run like Python Tutor: the playground's viewer (visualizer/index.html, added to the app as a
/// resource) in a web view, with the editor parts hidden (embed mode).
struct VisualizerSheet: View {
    let run: VisualizedRun
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VisualizerWebView(trace: run.trace)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(run.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

struct VisualizerWebView: UIViewRepresentable {
    let trace: Data

    func makeCoordinator() -> Coordinator { Coordinator(trace: trace) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        if let page = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        } else {
            web.loadHTMLString("<p style='font: 17px -apple-system; padding: 24px'>The visualizer (visualizer/index.html) "
                               + "isn't in the app. Add it to the Xcode target (see demo/README.md).</p>", baseURL: nil)
        }
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let trace: Data
        init(trace: Data) { self.trace = trace }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            // JSON is valid JavaScript, so the trace can be written straight into the call.
            let json = String(data: trace, encoding: .utf8) ?? "null"
            web.evaluateJavaScript("""
                document.body.classList.add('embed');
                window.DevPadVisualizer && DevPadVisualizer.showTrace(\(json));
                true;
                """)
        }
    }
}
