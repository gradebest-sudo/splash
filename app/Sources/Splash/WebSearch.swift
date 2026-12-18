// New file for the Splash 自在版 fork, 2026-12-18.
import Foundation

/// Uses Bing's public RSS search endpoint and returns source-linked snippets.
enum WebSearch {
    private struct Result {
        var title = ""
        var url = ""
        var summary = ""
    }

    private final class Parser: NSObject, XMLParserDelegate {
        var results: [Result] = []
        private var current: Result?
        private var element = ""
        private var value = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
            element = name
            value = ""
            if name == "item" { current = Result() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
            guard current != nil else { return }
            switch name {
            case "title": current?.title += value
            case "link": current?.url += value
            case "description": current?.summary += value
            case "item":
                if let item = current, !item.title.isEmpty, !item.url.isEmpty { results.append(item) }
                current = nil
            default: break
            }
            element = ""
            value = ""
        }
    }

    static func evidence(for question: String) async throws -> String {
        var components = URLComponents(string: "https://cn.bing.com/search")!
        components.queryItems = [URLQueryItem(name: "format", value: "rss"),
                                 URLQueryItem(name: "q", value: question)]
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.setValue("Splash/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let parser = Parser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        guard xml.parse(), !parser.results.isEmpty else { throw URLError(.cannotParseResponse) }
        let rows = parser.results.prefix(6).enumerated().map { index, item in
            "[\(index + 1)] \(item.title)\n\(item.url)\n\(item.summary)"
        }
        return rows.joined(separator: "\n\n")
    }
}
