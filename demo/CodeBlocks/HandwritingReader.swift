import CryptoKit
import Foundation
import PencilKit
import UIKit
import Vision
#if canImport(MLKitDigitalInkRecognition)
import MLKitDigitalInkRecognition
#endif

/// Which engine reads handwriting in a code block. Chosen in the editor's code menu and remembered on the device.
enum RecognizerChoice: String, CaseIterable, Identifiable {
    case apple, mlkit, myscript, devpad
    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "Apple (on iPad)"
        case .mlkit: return "Google ML Kit"
        case .myscript: return "MyScript"
        case .devpad: return "DevPad model (server)"
        }
    }

    var detail: String {
        switch self {
        case .apple: return "Built in, works offline."
        case .mlkit: return "Needs the ML Kit pod; downloads a 20 MB model once."
        case .myscript: return "Needs MyScript keys; sends ink to MyScript's cloud."
        case .devpad: return "Our TrOCR model on the DevPad server (experimental)."
        }
    }
}

enum HandwritingError: LocalizedError {
    case nothingWritten
    case notInstalled(String)
    case notConfigured(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .nothingWritten: return "There's no handwriting in this block yet."
        case .notInstalled(let m), .notConfigured(let m), .failed(let m): return m
        }
    }
}

/// Reads one line of handwriting (strokes in block coordinates) as text.
protocol LineReader {
    func readLine(_ strokes: [PKStroke]) async throws -> String
}

/// Turns a block's handwriting into code on the iPad: splits it into lines, reads each line with the chosen engine,
/// and indents each line from where it starts. The DevPad model does all of this on the server instead
/// (`LibraryStore.recognizeOnServer`), with the same rules (ml/page_to_code.py).
enum HandwritingReader {
    static func read(_ drawing: PKDrawing, with choice: RecognizerChoice) async throws -> String {
        let reader: LineReader
        switch choice {
        case .apple: reader = AppleVisionLineReader()
        case .mlkit: reader = try MLKitLineReader()
        case .myscript: reader = try MyScriptLineReader()
        case .devpad: throw HandwritingError.failed("The DevPad model runs on the server.")
        }
        let lines = InkLayout.lines(drawing.strokes)
        guard !lines.isEmpty else { throw HandwritingError.nothingWritten }
        let levels = InkLayout.indentLevels(lines)
        var out: [String] = []
        for (line, level) in zip(lines, levels) {
            let text = InkLayout.tidy(try await reader.readLine(line))
            out.append(String(repeating: "    ", count: level) + text)
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - Lines and indentation (a port of ml/page_to_code.py; keep them in step)

enum InkLayout {
    static let lineGap: CGFloat = 0.5      // a jump of half a tall letter between stroke middles starts a new line
    static let small: CGFloat = 0.4        // strokes under 0.4 letter heights are dots, commas and dashes
    static let sameIndent: CGFloat = 0.8   // line starts within 0.8 tall letters share an indent level

    /// Writing only: marker (highlighter) strokes are left out.
    static func pen(_ strokes: [PKStroke]) -> [PKStroke] {
        strokes.filter { $0.ink.inkType != .marker && $0.path.count > 0 }
    }

    static func box(_ s: PKStroke) -> CGRect {
        let pts = s.path.map(\.location)
        let xs = pts.map(\.x), ys = pts.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private static func heights(_ strokes: [PKStroke]) -> [CGFloat] {
        let h = strokes.map { box($0).height }.filter { $0 > 0 }.sorted()
        return h.isEmpty ? [1] : h
    }

    /// About a short letter like "a" (the median stroke height).
    static func letterHeight(_ strokes: [PKStroke]) -> CGFloat {
        let h = heights(strokes)
        let mid = h.count / 2
        return max(h.count % 2 == 1 ? h[mid] : (h[mid - 1] + h[mid]) / 2, 1)
    }

    /// About a tall letter like "d" (the 75th percentile). The unit for spacing.
    static func tallLetterHeight(_ strokes: [PKStroke]) -> CGFloat {
        let h = heights(strokes)
        return max(h[Int(0.75 * CGFloat(h.count - 1))], 1)
    }

    /// Strokes grouped into lines, top to bottom, each sorted left to right.
    static func lines(_ strokes: [PKStroke]) -> [[PKStroke]] {
        let ink = pen(strokes)
        guard !ink.isEmpty else { return [] }
        let smallUnit = letterHeight(ink), gap = lineGap * tallLetterHeight(ink)
        func center(_ s: PKStroke) -> CGFloat { box(s).midY }
        func isSmall(_ s: PKStroke) -> Bool { box(s).height < small * smallUnit }

        var big = ink.filter { !isSmall($0) }.sorted { center($0) < center($1) }
        var dots = ink.filter(isSmall)
        if big.isEmpty { big = dots.sorted { center($0) < center($1) }; dots = [] }

        var lines: [[PKStroke]] = []
        for s in big {
            if let last = lines.last?.last, center(s) - center(last) <= gap {
                lines[lines.count - 1].append(s)
            } else {
                lines.append([s])
            }
        }
        let middles = lines.map { line in line.map(center).reduce(0, +) / CGFloat(line.count) }
        for s in dots {
            let nearest = middles.indices.min { abs(middles[$0] - center(s)) < abs(middles[$1] - center(s)) }!
            lines[nearest].append(s)
        }
        return lines.map { $0.sorted { box($0).minX < box($1).minX } }
    }

    /// Indent level of each line (0 = not indented). Never more than one deeper than the line above, as in Python.
    static func indentLevels(_ lines: [[PKStroke]]) -> [Int] {
        guard !lines.isEmpty else { return [] }
        let unit = tallLetterHeight(lines.flatMap { $0 })
        let starts = lines.map { line in line.map { box($0).minX }.min()! }

        var groups: [[CGFloat]] = []
        for x in starts.sorted() {
            if let last = groups.last?.last, x - last <= sameIndent * unit {
                groups[groups.count - 1].append(x)
            } else {
                groups.append([x])
            }
        }
        var levels: [Int] = []
        for x in starts {
            var level = groups.firstIndex { $0.first! <= x && x <= $0.last! } ?? 0
            if let previous = levels.last { level = min(level, previous + 1) } else { level = 0 }
            levels.append(level)
        }
        return levels
    }

    /// Undoes spaced-out punctuation: "total ( nums ) :" becomes "total(nums):". Same rules as `tidy` in
    /// ml/page_to_code.py.
    static func tidy(_ text: String) -> String {
        var s = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let rules: [(String, String)] = [
            (#"\s+([)\]}:,.])"#, "$1"),
            (#"([(\[{.])\s+"#, "$1"),
            (#"(\w)\s+([(\[])"#, "$1$2"),
            (#",(?=\S)"#, ", "),
        ]
        for (pattern, template) in rules {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return s
    }
}

// MARK: - Apple Vision

/// Apple's text recognizer, on the device. It reads a picture, so each line is drawn as black ink on white first.
/// (Typing with the Pencil in Type mode also works: that is Apple's Scribble, built into every text field.)
struct AppleVisionLineReader: LineReader {
    func readLine(_ strokes: [PKStroke]) async throws -> String {
        let image = Self.render(strokes)
        guard let cgImage = image.cgImage else { throw HandwritingError.failed("Couldn't draw the handwriting.") }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false   // code isn't English: don't "fix" names
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
            return (request.results ?? [])
                .sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ")
        }.value
    }

    /// The strokes as black ink on white, with a margin, at 2x.
    static func render(_ strokes: [PKStroke]) -> UIImage {
        let black = strokes.map { s -> PKStroke in
            var s = s
            s.ink = PKInk(.pen, color: .black)
            return s
        }
        let drawing = PKDrawing(strokes: black)
        let bounds = drawing.bounds.insetBy(dx: -20, dy: -20)
        var ink = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: bounds, scale: 2)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: bounds.size))
            ink.draw(in: CGRect(origin: .zero, size: bounds.size))
        }
    }
}

// MARK: - Google ML Kit (Digital Ink Recognition)

/// Google's handwriting recognizer, on the device. It reads the pen movements themselves (not a picture), which
/// suits symbols. Add it with CocoaPods: `pod 'GoogleMLKit/DigitalInkRecognition'` (see demo/README.md). Without the
/// pod this compiles but reports "not installed".
struct MLKitLineReader: LineReader {
    #if canImport(MLKitDigitalInkRecognition)
    private let recognizer: DigitalInkRecognizer
    private let model: DigitalInkRecognitionModel

    init() throws {
        guard let identifier = DigitalInkRecognitionModelIdentifier(forLanguageTag: "en-US") else {
            throw HandwritingError.failed("ML Kit has no English model.")
        }
        model = DigitalInkRecognitionModel(modelIdentifier: identifier)
        recognizer = DigitalInkRecognizer.digitalInkRecognizer(options: DigitalInkRecognizerOptions(model: model))
    }

    func readLine(_ strokes: [PKStroke]) async throws -> String {
        try await downloadModelIfNeeded()
        let ink = Ink(strokes: strokes.map { s in
            let start = s.path.creationDate.timeIntervalSince1970
            return Stroke(points: s.path.map { p in
                StrokePoint(x: Float(p.location.x), y: Float(p.location.y), t: Int((start + p.timeOffset) * 1000))
            })
        })
        return try await withCheckedThrowingContinuation { c in
            recognizer.recognize(ink: ink) { result, error in
                if let error { c.resume(throwing: error); return }
                c.resume(returning: result?.candidates.first?.text ?? "")
            }
        }
    }

    private func downloadModelIfNeeded() async throws {
        let manager = ModelManager.modelManager()
        if manager.isModelDownloaded(model) { return }
        _ = manager.download(model, conditions: ModelDownloadConditions(allowsCellularAccess: true,
                                                                         allowsBackgroundDownloading: true))
        for _ in 0..<120 {   // up to a minute
            try await Task.sleep(nanoseconds: 500_000_000)
            if manager.isModelDownloaded(model) { return }
        }
        throw HandwritingError.failed("ML Kit's handwriting model didn't download. Is the internet reachable?")
    }
    #else
    init() throws {
        throw HandwritingError.notInstalled(
            "Google ML Kit isn't installed in this build. Add the GoogleMLKit/DigitalInkRecognition pod, or pick another reader.")
    }

    func readLine(_ strokes: [PKStroke]) async throws -> String { "" }
    #endif
}

// MARK: - MyScript (cloud)

/// MyScript's handwriting recognizer through its cloud REST API (iink batch). Needs `MYSCRIPT_APP_KEY` and
/// `MYSCRIPT_HMAC_KEY` in Info.plist, from a free developer account at developer.myscript.com.
///
/// Keys inside an app can be pulled out of it, so for real users this request should go through the DevPad backend
/// instead. The request format follows MyScript's REST documentation; check it against their current docs when you
/// first try it.
struct MyScriptLineReader: LineReader {
    static let endpoint = URL(string: "https://cloud.myscript.com/api/v4.0/iink/batch")!
    private let appKey: String
    private let hmacKey: String

    init(bundle: Bundle = .main) throws {
        guard let app = bundle.object(forInfoDictionaryKey: "MYSCRIPT_APP_KEY") as? String, !app.isEmpty,
              let hmac = bundle.object(forInfoDictionaryKey: "MYSCRIPT_HMAC_KEY") as? String, !hmac.isEmpty else {
            throw HandwritingError.notConfigured(
                "MyScript isn't set up: add MYSCRIPT_APP_KEY and MYSCRIPT_HMAC_KEY to Info.plist, or pick another reader.")
        }
        appKey = app
        hmacKey = hmac
    }

    func readLine(_ strokes: [PKStroke]) async throws -> String {
        let bounds = PKDrawing(strokes: strokes).bounds
        let group: [[String: Any]] = strokes.map { s in
            let start = s.path.creationDate.timeIntervalSince1970
            let points = Array(s.path)
            return [
                "x": points.map { Double($0.location.x - bounds.minX) },
                "y": points.map { Double($0.location.y - bounds.minY) },
                "t": points.map { Int((start + $0.timeOffset) * 1000) },
                "p": points.map { min(max(Double($0.force), 0), 1) },
            ]
        }
        let body: [String: Any] = [
            "contentType": "Text",
            "xDPI": 96, "yDPI": 96,
            "width": Int(bounds.width.rounded(.up)), "height": Int(bounds.height.rounded(.up)),
            "configuration": ["lang": "en_US"],
            "strokeGroups": [["strokes": group]],
        ]
        let data = try JSONSerialization.data(withJSONObject: body)

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
        request.setValue(appKey, forHTTPHeaderField: "applicationKey")
        request.setValue(Self.signature(data, key: appKey + hmacKey), forHTTPHeaderField: "hmac")

        let (answer, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail = String(data: answer, encoding: .utf8) ?? ""
            throw HandwritingError.failed("MyScript answered \(status). \(detail.prefix(200))")
        }
        return String(data: answer, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// HMAC-SHA512 of the body, as lowercase hex. MyScript's key is the application key followed by the HMAC key.
    static func signature(_ body: Data, key: String) -> String {
        let mac = HMAC<SHA512>.authenticationCode(for: body, using: SymmetricKey(data: Data(key.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined()
    }
}
