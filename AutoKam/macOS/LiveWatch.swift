#if os(macOS)
import Foundation

/// Finds a line she said again after a pause (a sign a part went wrong and a new try would
/// be cleaner), from a take's captions once its file has arrived on this Mac.
enum RepeatListener {
    /// Words that carry meaning (not "the", "and"...), so a match isn't just filler.
    private static let filler: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "i", "i'm", "im", "it", "it's", "its", "is", "to", "of", "in",
        "on", "this", "that", "you", "my", "me", "we", "is", "was", "um", "uh", "like", "just", "okay", "ok",
        "for", "with", "be", "are", "do", "if", "at", "your", "yeah", "really", "very",
    ]

    static func normalize(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" }
    }

    /// If what she said from `mark` on (4–5 words) repeats something from the half minute
    /// before, the earlier words; nil otherwise.
    static func repeated(_ words: [String], from mark: Int) -> String? {
        let all = words.map(normalize)
        let new = Array(all[mark ..< min(all.count, mark + 5)]).filter { !$0.isEmpty }
        guard new.count >= 4, new.filter({ !filler.contains($0) }).count >= 2 else { return nil }
        let earlierStart = max(0, mark - 80)
        guard mark - earlierStart >= 4 else { return nil }
        let earlier = Array(all[earlierStart ..< mark])
        let needed = new.count >= 5 ? 4 : 3
        for start in 0 ..< earlier.count {
            let window = Array(earlier[start ..< min(earlier.count, start + new.count + 1)])
            guard window.first == new[0] || window.first == new[1] || new[0] == window.dropFirst().first else { continue }
            let common = lcs(new, window)
            if common.count >= needed, common.filter({ !filler.contains($0) }).count >= 2 {
                return words[(earlierStart + start) ..< min(words.count, earlierStart + start + window.count)].joined(separator: " ")
            }
        }
        return nil
    }

    /// The longest run of words both have, in order.
    static func lcs(_ a: [String], _ b: [String]) -> [String] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1 ... a.count {
            for j in 1 ... b.count {
                table[i][j] = a[i - 1] == b[j - 1] ? table[i - 1][j - 1] + 1 : max(table[i - 1][j], table[i][j - 1])
            }
        }
        var result: [String] = []
        var i = a.count, j = b.count
        while i > 0, j > 0 {
            if a[i - 1] == b[j - 1] { result.append(a[i - 1]); i -= 1; j -= 1 }
            else if table[i - 1][j] >= table[i][j - 1] { i -= 1 } else { j -= 1 }
        }
        return result.reversed()
    }
}
#endif
