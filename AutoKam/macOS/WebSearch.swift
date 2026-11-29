#if os(macOS)
import Foundation
import Security

/// API keys, kept in the Mac's Keychain.
enum Keychain {
    private static let service = "com.lightwave.autokam.keys"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Which web services are available (whichever keys are set).
struct SearchKeys {
    var google: String?     // Google Cloud API key (Cloud Vision, Custom Search)
    var googleCX: String?   // Programmable Search Engine ID
    var brave: String?      // Brave Search API key

    static func load() -> SearchKeys {
        SearchKeys(google: Keychain.get("google"), googleCX: Keychain.get("googleCX"), brave: Keychain.get("brave"))
    }
}

/// Google Cloud Vision "web detection" — Google's reverse image search — plus its OCR.
enum GoogleVision {
    struct Result {
        var bestGuesses: [String]
        var entities: [String]
        var pages: [(url: URL, title: String)]
        var text: String
    }

    static func analyze(jpeg: Data, key: String) async -> Result? {
        guard let url = URL(string: "https://vision.googleapis.com/v1/images:annotate?key=\(key)") else { return nil }
        let body: [String: Any] = ["requests": [[
            "image": ["content": jpeg.base64EncodedString()],
            "features": [["type": "WEB_DETECTION", "maxResults": 15], ["type": "TEXT_DETECTION"]],
        ]]]
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (json["responses"] as? [[String: Any]])?.first else { return nil }
        let web = first["webDetection"] as? [String: Any] ?? [:]
        let guesses = (web["bestGuessLabels"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
        let entities = (web["webEntities"] as? [[String: Any]] ?? [])
            .filter { ($0["score"] as? Double ?? 0) > 0.4 }
            .compactMap { $0["description"] as? String }
        let pages = (web["pagesWithMatchingImages"] as? [[String: Any]] ?? []).compactMap { page -> (URL, String)? in
            guard let s = page["url"] as? String, let u = URL(string: s) else { return nil }
            let title = (page["pageTitle"] as? String ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            return (u, title)
        }
        let text = (first["fullTextAnnotation"] as? [String: Any])?["text"] as? String ?? ""
        return Result(bestGuesses: guesses, entities: entities, pages: pages, text: text)
    }
}

/// Web search: Google Programmable Search if set up, else Brave Search, else DuckDuckGo.
enum WebSearch {
    static func links(_ query: String, site: String?, keys: SearchKeys) async -> [URL] {
        if let key = keys.google, let cx = keys.googleCX {
            var c = URLComponents(string: "https://www.googleapis.com/customsearch/v1")!
            c.queryItems = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "cx", value: cx),
                            URLQueryItem(name: "q", value: query), URLQueryItem(name: "num", value: "5")]
            if let site { c.queryItems?.append(URLQueryItem(name: "siteSearch", value: site)) }
            if let url = c.url, let json = await getJSON(url) {
                let items = (json["items"] as? [[String: Any]] ?? []).compactMap { ($0["link"] as? String).flatMap(URL.init(string:)) }
                if !items.isEmpty { return items }
            }
        }
        if let key = keys.brave {
            var c = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
            c.queryItems = [URLQueryItem(name: "q", value: site.map { "site:\($0) \(query)" } ?? query),
                            URLQueryItem(name: "count", value: "5")]
            if let url = c.url, let json = await getJSON(url, headers: ["X-Subscription-Token": key, "Accept": "application/json"]) {
                let results = ((json["web"] as? [String: Any])?["results"] as? [[String: Any]] ?? [])
                    .compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) }
                if !results.isEmpty { return results }
            }
        }
        return await duckDuckGo(query, site: site)
    }

    private static func getJSON(_ url: URL, headers: [String: String] = [:]) async -> [String: Any]? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func duckDuckGo(_ query: String, site: String?) async -> [URL] {
        var c = URLComponents(string: "https://html.duckduckgo.com/html/")!
        c.queryItems = [URLQueryItem(name: "q", value: site.map { "site:\($0) \(query)" } ?? query)]
        guard let url = c.url, let html = await ProductFinder.fetch(url),
              let regex = try? NSRegularExpression(pattern: #"uddg=([^&"']+)"#) else { return [] }
        var results: [URL] = []
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(match.range(at: 1), in: html),
                  let decoded = String(html[r]).removingPercentEncoding,
                  let link = URL(string: decoded), !results.contains(link) else { continue }
            if let site, let host = link.host, !(host == site || host.hasSuffix("." + site)) { continue }
            results.append(link)
        }
        return results
    }
}
#endif
