import Foundation

/// Recordings waiting for their text, one raw PCM file each. On disk because a
/// keyboard has little memory and iOS may close it at any moment; encrypted by
/// iOS, left out of backups, and deleted once the text is inserted.
struct RecordingStore {
    static let maximumAge: TimeInterval = 24 * 60 * 60

    let folder: URL

    init(folder: URL) { self.folder = folder }

    /// nil when the App Group is unreachable (no Full Access).
    init?() {
        guard let group = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: KeychainStore.appGroup) else { return nil }
        self.init(folder: group.appending(path: "Recordings", directoryHint: .isDirectory))
    }

    func create() throws -> Recording {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let url = folder.appending(path: UUID().uuidString + ".pcm")
        try Data().write(to: url, options: .completeFileProtectionUnlessOpen)
        return Recording(url: url)
    }

    /// The newest recording left behind. Deletes any older than a day.
    func unfinished(now: Date = Date()) -> Recording? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var newest: (url: URL, date: Date)?
        for url in files {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let date, now.timeIntervalSince(date) < Self.maximumAge, url.pathExtension == "pcm" else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            if date > newest?.date ?? .distantPast { newest = (url, date) }
        }
        return newest.map { Recording(url: $0.url) }
    }
}

/// One recording: raw little-endian 16-bit mono PCM at `CapturedAudio.liveSampleRate`.
struct Recording: Equatable {
    let url: URL

    func delete() { try? FileManager.default.removeItem(at: url) }
}
