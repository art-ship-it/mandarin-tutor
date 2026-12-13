import Foundation
import SwiftUI
import UIKit
import WebKit

struct StrokeOrderCharacter: Decodable, Equatable, Sendable {
    let character: String
    let strokes: [String]
    /// Centre line of each stroke, used to check handwriting.
    var medians: [[[Double]]]? = nil
}

private struct StrokeOrderIndex: Decodable {
    let sourceRevision: String
    let modificationNotice: String
    let entries: [String: UInt64]
}

actor StrokeOrderRepository {
    static let shared = StrokeOrderRepository()

    private var offsets: [String: UInt64]?
    private var graphicsURL: URL?

    func characterData(for character: String) throws -> StrokeOrderCharacter? {
        guard character.unicodeScalars.count == 1 else { return nil }
        try loadIndexIfNeeded()
        guard let offset = offsets?[character], let graphicsURL else { return nil }

        let line = try readLine(at: offset, from: graphicsURL)
        let entry = try JSONDecoder().decode(StrokeOrderCharacter.self, from: line)
        guard entry.character == character,
              !entry.strokes.isEmpty,
              entry.strokes.allSatisfy(Self.isSupportedSVGPath) else {
            throw StrokeOrderDataError.invalidEntry
        }
        return entry
    }

    private func loadIndexIfNeeded() throws {
        guard offsets == nil else { return }
        guard let indexURL = Bundle.main.url(forResource: "stroke-order-index", withExtension: "json"),
              let dataURL = Bundle.main.url(forResource: "graphics", withExtension: "txt") else {
            throw StrokeOrderDataError.resourcesUnavailable
        }

        let index = try JSONDecoder().decode(StrokeOrderIndex.self, from: Data(contentsOf: indexURL))
        guard !index.sourceRevision.isEmpty, !index.modificationNotice.isEmpty, !index.entries.isEmpty else {
            throw StrokeOrderDataError.invalidIndex
        }
        offsets = index.entries
        graphicsURL = dataURL
    }

    private func readLine(at offset: UInt64, from url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: offset)

        var line = Data()
        while let chunk = try file.read(upToCount: 16_384), !chunk.isEmpty {
            if let newline = chunk.firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[..<newline])
                return line
            }
            line.append(chunk)
            guard line.count <= 2_000_000 else { throw StrokeOrderDataError.invalidEntry }
        }
        guard !line.isEmpty else { throw StrokeOrderDataError.invalidEntry }
        return line
    }

    private static func isSupportedSVGPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let allowedCharacters = CharacterSet(charactersIn: "0123456789 .,-MLCQZ")
        return path.unicodeScalars.allSatisfy { allowedCharacters.contains($0) }
    }
}

private enum StrokeOrderDataError: LocalizedError {
    case resourcesUnavailable
    case invalidIndex
    case invalidEntry

    var errorDescription: String? {
        switch self {
        case .resourcesUnavailable:
            return "The offline stroke-order data is missing from this app build."
        case .invalidIndex:
            return "The offline stroke-order index is incomplete."
        case .invalidEntry:
            return "This character's stroke-order data could not be read safely."
        }
    }
}

struct StrokeOrderGuideView: View {
    let entry: StrokeOrderCharacter
    @State private var replayID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Stroke-order reference")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                    Text("Mainland China order · \(entry.strokes.count) strokes")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                Spacer()
                Button {
                    replayID = UUID()
                } label: {
                    Label("Replay", systemImage: "arrow.clockwise")
                        .font(TutorType.caption.weight(.semibold))
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Replay stroke order for \(entry.character)")
            }

            StrokeOrderWebView(entry: entry, replayID: replayID)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Animated stroke-order reference for \(entry.character)")

            Text("Stroke order follows mainland China practice. Regional variants may differ.")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Text("Stroke graphics: Make Me a Hanzi · Arphic Public License")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
    }
}

private struct StrokeOrderWebView: UIViewRepresentable {
    let entry: StrokeOrderCharacter
    let replayID: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = UIColor(TutorPalette.card)
        webView.scrollView.backgroundColor = UIColor(TutorPalette.card)
        context.coordinator.entry = entry
        context.coordinator.replayID = replayID
        webView.loadHTMLString(Self.html(for: entry), baseURL: nil)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.entry != entry {
            context.coordinator.entry = entry
            context.coordinator.replayID = replayID
            webView.loadHTMLString(Self.html(for: entry), baseURL: nil)
        } else if context.coordinator.replayID != replayID {
            context.coordinator.replayID = replayID
            webView.evaluateJavaScript("playStrokeOrder()")
        }
    }

    private static func html(for entry: StrokeOrderCharacter) -> String {
        let paths = entry.strokes.enumerated().map { index, path in
            "<path d=\"\(escape(path))\" aria-label=\"Stroke \(index + 1) of \(entry.strokes.count)\"/>"
        }.joined()
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'">
        <style>
        html,body{margin:0;width:100%;height:100%;background:#fbf8f2;overflow:hidden}
        body{display:flex;align-items:center;justify-content:center}
        svg{width:100%;height:100%;max-width:220px;max-height:220px}
        path{fill:#ddd6ca;transition:fill .18s ease}
        path.done{fill:#c77a68}
        path.active{fill:#ad4435}
        </style>
        </head>
        <body>
        <svg viewBox="0 0 1024 1024" role="img" aria-label="Stroke order for \(escape(entry.character))">
        <g transform="scale(1,-1) translate(0,-900)">\(paths)</g>
        </svg>
        <script>
        let timer;
        function playStrokeOrder(){
          clearInterval(timer);
          const strokes=Array.from(document.querySelectorAll('path'));
          let current=0;
          function show(){
            strokes.forEach((stroke,index)=>{
              stroke.classList.toggle('done',index<current);
              stroke.classList.toggle('active',index===current);
            });
            current+=1;
            if(current>=strokes.length){
              clearInterval(timer);
              timer=null;
            }
          }
          show();
          if(strokes.length>1) timer=setInterval(show,850);
        }
        playStrokeOrder();
        </script>
        </body>
        </html>
        """
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    final class Coordinator {
        var entry: StrokeOrderCharacter?
        var replayID: UUID?
    }
}
