#if os(iOS)
import Foundation
import AVFoundation

struct LocalTake: Codable, Identifiable, Hashable {
    var info: TakeInfo
    var synced = false
    var fileDeleted = false
    var id: UUID { info.id }
}

/// Takes recorded on this iPhone, kept until the Mac confirms it saved them.
/// Files live in Documents/Takes (also visible in the Files app as a fallback).
final class TakeStore: ObservableObject {
    @Published private(set) var takes: [LocalTake] = []
    let directory: URL

    private var manifestURL: URL { directory.appendingPathComponent("takes.json") }

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = documents.appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    var pendingCount: Int { takes.filter { !$0.synced && !$0.fileDeleted }.count }
    var lastTake: LocalTake? { takes.last }

    func fileURL(for id: UUID) -> URL {
        let mov = directory.appendingPathComponent(id.uuidString + ".mov")
        // Takes recorded by the first builds were .mp4.
        let legacy = directory.appendingPathComponent(id.uuidString + ".mp4")
        if !FileManager.default.fileExists(atPath: mov.path) && FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }
        return mov
    }

    func take(_ id: UUID) -> LocalTake? {
        takes.first { $0.id == id }
    }

    func add(_ info: TakeInfo) {
        takes.append(LocalTake(info: info))
        save()
    }

    func update(_ info: TakeInfo) {
        guard let index = takes.firstIndex(where: { $0.id == info.id }) else { return }
        takes[index].info = info
        save()
    }

    func markSynced(_ id: UUID, deleteFile: Bool) {
        guard let index = takes.firstIndex(where: { $0.id == id }) else { return }
        takes[index].synced = true
        // A take cut off by a crash keeps its phone copy, in case the Mac's copy needs repairing.
        let cutOff = takes[index].info.interrupted == true || takes[index].info.damaged == true
        if deleteFile && !cutOff && !takes[index].fileDeleted {
            try? FileManager.default.removeItem(at: fileURL(for: id))
            takes[index].fileDeleted = true
        }
        save()
    }

    /// The Mac renamed a session: the takes listed here go by the new name too.
    func renameSession(_ old: String, to new: String) {
        guard old != new, takes.contains(where: { $0.info.session == old }) else { return }
        for i in takes.indices where takes[i].info.session == old { takes[i].info.session = new }
        save()
    }

    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
        takes.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: manifestURL),
              var loaded = try? JSONDecoder().decode([LocalTake].self, from: data) else { return }
        // A take that was still recording when the app quit: keep what was written and mark it
        // cut off. checkInterruptedTakes() then works out whether it plays.
        for i in loaded.indices where !loaded[i].info.finished {
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL(for: loaded[i].id).path)[.size] as? NSNumber)?.int64Value ?? 0
            loaded[i].info.finished = true
            loaded[i].info.totalBytes = size
            loaded[i].info.interrupted = true
        }
        takes = loaded
        save()
    }

    /// Looks at takes that were cut off by the app closing: if the movie opens, records how long
    /// it is; if it doesn't (no index was written), marks it damaged so it isn't treated as a
    /// normal take. Files are never deleted here. Calls back on the main queue with the changed
    /// takes.
    func checkInterruptedTakes(_ done: @escaping ([TakeInfo]) -> Void) {
        let toCheck = takes.filter { $0.info.interrupted == true && $0.info.damaged == nil && !$0.fileDeleted }
        guard !toCheck.isEmpty else { return }
        Task {
            var changed: [TakeInfo] = []
            for take in toCheck {
                var info = take.info
                let asset = AVURLAsset(url: fileURL(for: take.id))
                let tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
                let seconds = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
                if !tracks.isEmpty, seconds.isFinite, seconds > 0 {
                    info.damaged = false
                    info.duration = seconds
                } else {
                    info.damaged = true
                }
                changed.append(info)
            }
            await MainActor.run {
                for info in changed { self.update(info) }
                done(changed)
            }
        }
    }

    private func save() {
        // Keep the list bounded: forget old takes that are safely on the Mac and no longer on
        // this iPhone. A take whose file is still here stays listed (with "Delete from iPhone
        // once on Mac" off, or a cut-off take kept on purpose): no file is ever deleted here.
        if takes.count > 300 {
            let excess = takes.count - 300
            var dropped = 0
            takes.removeAll { take in
                guard dropped < excess, take.synced, take.fileDeleted else { return false }
                dropped += 1
                return true
            }
        }
        if let data = try? JSONEncoder().encode(takes) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }
}
#endif
