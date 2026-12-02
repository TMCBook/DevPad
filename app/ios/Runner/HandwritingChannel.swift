import Flutter
import UIKit
import Vision

/// Apple's handwriting reader for the Flutter app (lib/handwriting/readers.dart, AppleReader).
///
/// Channel `devpad/handwriting`, method `readLine` with `{"strokes": [[[x, y], ...], ...]}` (one line of writing).
/// Draws the strokes as black ink on white and reads the picture with Vision's text recognizer, on the device.
final class HandwritingChannel {
    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "devpad/handwriting", binaryMessenger: registrar.messenger())
        channel.setMethodCallHandler { call, result in
            guard call.method == "readLine" else { return result(FlutterMethodNotImplemented) }
            guard let args = call.arguments as? [String: Any], let raw = args["strokes"] as? [[[Double]]] else {
                return result(FlutterError(code: "bad_args", message: "Expected {strokes: [[[x, y]]]}", details: nil))
            }
            let strokes = raw.map { $0.compactMap { $0.count >= 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let text = try read(strokes)
                    DispatchQueue.main.async { result(text) }
                } catch {
                    DispatchQueue.main.async {
                        result(FlutterError(code: "vision", message: error.localizedDescription, details: nil))
                    }
                }
            }
        }
    }

    private static func read(_ strokes: [[CGPoint]]) throws -> String {
        guard let image = render(strokes)?.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false   // code isn't English: don't "fix" names
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
    }

    /// The strokes in black on white, with a margin, at 2x.
    private static func render(_ strokes: [[CGPoint]]) -> UIImage? {
        let points = strokes.flatMap { $0 }
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        let margin: CGFloat = 20
        let size = CGSize(width: maxX - minX + margin * 2, height: maxY - minY + margin * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let path = UIBezierPath()
            path.lineWidth = 4
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for stroke in strokes {
                guard let first = stroke.first else { continue }
                path.move(to: CGPoint(x: first.x - minX + margin, y: first.y - minY + margin))
                for p in stroke.dropFirst() { path.addLine(to: CGPoint(x: p.x - minX + margin, y: p.y - minY + margin)) }
                if stroke.count == 1 { path.addLine(to: CGPoint(x: first.x - minX + margin + 0.5, y: first.y - minY + margin)) }
            }
            UIColor.black.setStroke()
            path.stroke()
        }
    }
}
