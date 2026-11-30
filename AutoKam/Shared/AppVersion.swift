import Foundation

/// Which AutoKam this is. The revision counts the changes to the app's source, and is stamped
/// into both apps when they're built, so an iPhone and a Mac built from the same source carry
/// the same number (their build numbers differ).
enum AppVersion {
    /// 0 for a build made by hand in Xcode (then nothing is compared).
    static let revision = Int(Bundle.main.object(forInfoDictionaryKey: "AKRevision") as? String ?? "") ?? 0

    /// Installed from TestFlight (rather than the download page).
    static var fromTestFlight: Bool { Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" }

    static let testFlightURL = URL(string: "itms-beta://")!
    static let downloadURL = URL(string: "https://github.com/Coral-coder/AutoKam/releases/latest")!

    /// The newest published revision (read from the latest release's notes), if it can be reached.
    static func latestRevision() async -> Int? {
        guard let url = URL(string: "https://api.github.com/repos/Coral-coder/AutoKam/releases/latest") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = json["body"] as? String,
              let range = body.range(of: #"Revision \d+"#, options: .regularExpression) else { return nil }
        return Int(body[range].dropFirst("Revision ".count))
    }

    /// What to say when the other device runs a different AutoKam, or nil when they match.
    /// `other` 0 means it's too old to say which version it is.
    static func mismatch(other: Int, otherName: String, thisName: String) -> String? {
        guard revision > 0, other != revision else { return nil }
        if other < revision {
            return "\(otherName) has an older AutoKam than \(thisName). Update \(otherName) so everything works together."
        }
        return "\(thisName) has an older AutoKam than \(otherName). Update \(thisName) so everything works together."
    }
}
