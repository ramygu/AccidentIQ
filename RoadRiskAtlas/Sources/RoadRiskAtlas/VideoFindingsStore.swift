import Foundation
import OSLog

/// The analysis of the bundled clips, made ahead of time so they open at once: reading a clip
/// takes 5 to 25 seconds. `--bake-findings` writes the file with the same analyzer the user's
/// clips go through, and the tests compare it with a fresh run.
struct VideoFindingsStore: Codable, Equatable {
    struct Entry: Codable, Equatable {
        /// Size of the clip the findings were read from; a replaced clip is read again.
        let bytes: Int
        /// The reviewed impact they were read with; a corrected one means the clip is read again.
        var reviewedImpact: Double? = nil
        let findings: VideoFindings
    }

    static let fileName = "findings.json"
    private static let log = Logger(subsystem: "AccidentIQ", category: "video")

    /// By clip file name.
    var clips: [String: Entry] = [:]

    static func load(from directory: URL? = VideoExample.directory) -> VideoFindingsStore {
        guard let url = directory?.appendingPathComponent(fileName) else { return VideoFindingsStore() }
        do {
            return try JSONDecoder().decode(VideoFindingsStore.self, from: Data(contentsOf: url))
        } catch {
            // Clips are then read live, only slower.
            log.error("Stored clip findings unavailable: \(error.localizedDescription, privacy: .public)")
            return VideoFindingsStore()
        }
    }

    func findings(for example: VideoExample) -> VideoFindings? {
        guard let url = example.url, let entry = clips[example.file], entry.bytes == Self.size(of: url),
              entry.reviewedImpact == example.reviewedImpact else { return nil }
        return entry.findings
    }

    static func size(of url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
    }

    /// Reads every bundled clip and writes the result beside them. Clips already stored and
    /// unchanged are kept unless `all` is set.
    static func bake(all: Bool) async throws {
        guard let directory = VideoExample.directory else { throw CocoaError(.fileNoSuchFile) }
        let current = all ? VideoFindingsStore() : load(from: directory)
        var next = VideoFindingsStore()
        for example in VideoExample.all {
            guard let url = example.url, let bytes = size(of: url) else { throw CocoaError(.fileNoSuchFile) }
            let found: VideoFindings
            if let stored = current.findings(for: example) {
                found = stored
            } else {
                found = try await VideoAnalyzer.analyze(url: url, markedImpact: example.reviewedImpact,
                                                        fixedCamera: example.hasFixedCamera)
            }
            next.clips[example.file] = Entry(bytes: bytes, reviewedImpact: example.reviewedImpact, findings: found)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(next).write(to: directory.appendingPathComponent(fileName), options: .atomic)
    }
}
