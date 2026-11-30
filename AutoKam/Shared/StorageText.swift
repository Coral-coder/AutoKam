import Foundation

/// Wording for free space and how long it lasts.
enum StorageText {
    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    /// "3 h 20 m", "45 m", "under 1 m".
    static func time(_ seconds: Double) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "under 1 m" }
        if minutes < 60 { return "\(minutes) m" }
        if minutes < 600 { return "\(minutes / 60) h \(minutes % 60) m" }
        return "\(minutes / 60) h"
    }

    /// Seconds of filming that fit in `free` bytes at `bytesPerSecond`, keeping a little spare.
    static func secondsLeft(free: Int64, bytesPerSecond: Double, spare: Int64 = 500_000_000) -> Double {
        guard bytesPerSecond > 0 else { return 0 }
        return Double(max(0, free - spare)) / bytesPerSecond
    }

    /// Free space for new files on the disk holding `url`.
    static func freeBytes(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}
