import ActivityKit
import Foundation

struct SnapshotVideo: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var published: Date?
    var duration: Double?
    var isAudio: Bool
    var hasThumbnail: Bool
}

struct ArchiveSnapshot: Codable, Equatable {
    var updatedAt: Date
    var lastSync: Date?
    var videoCount: Int
    var downloadCount: Int
    var appBytes: Int64
    var downloadBytes: Int64
    var activeTitle: String
    var activePercent: Double
    var activeBytesWritten: Int64
    var activeBytesExpected: Int64
    var activeSpeed: Double
    var queueCount: Int
    var videos: [SnapshotVideo]

    static let empty = ArchiveSnapshot(
        updatedAt: .distantPast,
        lastSync: nil,
        videoCount: 0,
        downloadCount: 0,
        appBytes: 0,
        downloadBytes: 0,
        activeTitle: "",
        activePercent: 0,
        activeBytesWritten: 0,
        activeBytesExpected: 0,
        activeSpeed: 0,
        queueCount: 0,
        videos: []
    )
}

struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var percent: Double
        var bytesWritten: Int64
        var bytesExpected: Int64
        var bytesPerSecond: Double
        var queueCount: Int
    }

    var videoID: String
}

enum ArchiveLink {
    static var videos: URL { URL(string: "fuentesarchive://videos")! }
    static var downloads: URL { URL(string: "fuentesarchive://downloads")! }
    static var player: URL { URL(string: "fuentesarchive://player")! }

    static func video(_ id: String) -> URL {
        var components = URLComponents()
        components.scheme = "fuentesarchive"
        components.host = "video"
        components.path = "/" + id
        return components.url ?? videos
    }
}

enum AppGroup {
    static let fallback = "group.com.local.fuentesarchive"
    static let baseName = "fuentesarchive"
    static let plistKey = "ArchiveAppGroup"
    private static var cachedID: String?

    /// The group SideStore actually signed, not the string baked into Info.plist.
    static func resolvedID(bundle: Bundle = .main, fileManager: FileManager = .default) -> String {
        if let cachedID, fileManager.containerURL(forSecurityApplicationGroupIdentifier: cachedID) != nil {
            return cachedID
        }
        let candidates = candidateIDs(bundle: bundle)
        let open = candidates.filter { identifier in
            identifier.contains(baseName) && fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil
        }
        let chosen = open.first { identifier in
            guard let root = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) else { return false }
            return fileManager.fileExists(atPath: root.appendingPathComponent(SnapshotStore.fileName).path)
        } ?? open.first ?? candidates.first { $0.contains(baseName) } ?? fallback
        if open.contains(chosen) { cachedID = chosen }
        return chosen
    }

    static func containerURL(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: resolvedID(bundle: bundle, fileManager: fileManager))
    }

    static func candidateIDs(bundle: Bundle) -> [String] {
        let bundles = relatedBundles(bundle)
        var provisions: [Data] = []
        var binaries: [Data] = []
        var listed: [String] = []
        for item in bundles {
            if let url = item.url(forResource: "embedded", withExtension: "mobileprovision"),
               let data = try? Data(contentsOf: url) {
                provisions.append(data)
            }
            if let url = item.executableURL, let data = try? Data(contentsOf: url) {
                binaries.append(data)
            }
            if let value = item.object(forInfoDictionaryKey: plistKey) as? String {
                listed.append(value)
            }
        }
        return candidateIDs(provisionData: provisions, binaryData: binaries, plistGroups: listed)
    }

    static func candidateIDs(provisionData: [Data], binaryData: [Data], plistGroups: [String]) -> [String] {
        var ids: [String] = []
        func add(_ values: [String]) {
            for value in values {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.contains(baseName), !ids.contains(trimmed) else { continue }
                ids.append(trimmed)
            }
        }
        for data in provisionData {
            add(groupIDs(inProvision: data))
            add(prefixedGuesses(teamIDs: teamIDs(inProvision: data)))
        }
        for data in binaryData {
            add(groupIDs(inBinary: data))
        }
        add(plistGroups)
        add(prefixedGuesses(teamIDs: teamIDs(inBinaries: binaryData)))
        add([fallback])
        return ids
    }

    static func groupIDs(inProvision data: Data) -> [String] {
        guard let plist = plistSlice(data),
              let entitlements = plist["Entitlements"] as? [String: Any] else { return [] }
        return strings(entitlements["com.apple.security.application-groups"])
    }

    static func teamIDs(inProvision data: Data) -> [String] {
        guard let plist = plistSlice(data) else { return [] }
        var ids = strings(plist["ApplicationIdentifierPrefix"]) + strings(plist["TeamIdentifier"])
        if let application = plist["Entitlements"] as? [String: Any],
           let raw = application["application-identifier"] as? String,
           let team = raw.split(separator: ".").first {
            ids.append(String(team))
        }
        return ids
    }

    static func groupIDs(inBinary data: Data) -> [String] {
        let needle = Data("group.".utf8)
        var found: [String] = []
        var index = data.startIndex
        while let range = data[index...].range(of: needle) {
            var end = range.upperBound
            while end < data.endIndex {
                let byte = data[end]
                let ok = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 46 || byte == 45 || byte == 95
                if !ok { break }
                end = data.index(after: end)
            }
            if let token = String(data: data[range.lowerBound..<end], encoding: .utf8), token.contains(baseName), !found.contains(token) {
                found.append(token)
            }
            index = end
            if found.count > 12 { break }
        }
        return found
    }

    static func prefixedGuesses(teamIDs: [String]) -> [String] {
        var guesses: [String] = []
        for team in teamIDs where team.count >= 8 {
            guesses.append("group.\(team).com.local.fuentesarchive")
            guesses.append("group.\(team)com.local.fuentesarchive")
            guesses.append("group.\(team).\(fallback)")
        }
        return guesses
    }

    private static func teamIDs(inBinaries data: [Data]) -> [String] {
        var teams: [String] = []
        let needle = Data("application-identifier".utf8)
        for blob in data {
            guard let range = blob.range(of: needle) else { continue }
            let end = min(blob.endIndex, range.upperBound + 80)
            guard let text = String(data: blob[range.upperBound..<end], encoding: .isoLatin1) else { continue }
            let token = text.split { !$0.isLetter && !$0.isNumber && $0 != "." }.first.map(String.init) ?? ""
            if let team = token.split(separator: ".").first, team.count >= 8 {
                teams.append(String(team))
            }
        }
        return teams
    }

    private static func relatedBundles(_ bundle: Bundle) -> [Bundle] {
        var bundles = [bundle]
        if bundle.bundleURL.pathExtension == "appex" {
            let appURL = bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            if let app = Bundle(url: appURL) { bundles.append(app) }
        }
        let plugins = bundle.bundleURL.appendingPathComponent("PlugIns", isDirectory: true)
        if let entries = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil) {
            for entry in entries where entry.pathExtension == "appex" {
                if let ext = Bundle(url: entry) { bundles.append(ext) }
            }
        }
        return bundles
    }

    private static func plistSlice(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.upperBound else { return nil }
        let slice = data[start.lowerBound..<end.upperBound]
        return try? PropertyListSerialization.propertyList(from: Data(slice), format: nil) as? [String: Any]
    }

    private static func strings(_ value: Any?) -> [String] {
        if let values = value as? [String] { return values }
        if let values = value as? [Any] { return values.compactMap { $0 as? String } }
        if let text = value as? String { return [text] }
        return []
    }
}

enum SnapshotStore {
    static let fileName = "snapshot.json"

    static func write(_ snapshot: ArchiveSnapshot, to root: URL) throws {
        let url = root.appendingPathComponent(fileName)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    static func read(from root: URL) -> ArchiveSnapshot {
        let url = root.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ArchiveSnapshot.self, from: data)) ?? .empty
    }

    static func save(_ snapshot: ArchiveSnapshot) {
        guard let root = AppGroup.containerURL() else { return }
        try? write(snapshot, to: root)
    }

    static func load(bundle: Bundle = .main) -> ArchiveSnapshot {
        guard let root = AppGroup.containerURL(bundle: bundle) else { return .empty }
        return read(from: root)
    }

    static func thumbnailURL(id: String, root: URL) -> URL {
        root.appendingPathComponent("thumbnails", isDirectory: true).appendingPathComponent("\(id).jpg")
    }
}

enum SnapshotBytes {
    static func string(_ count: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(count, 0))
    }

    /// Compact progress such as "35/102 MB". Empty when nothing has been counted yet.
    static func progress(written: Int64, expected: Int64) -> String {
        if written <= 0 && expected <= 0 { return "" }
        func mega(_ bytes: Int64) -> String {
            if bytes <= 0 { return "0" }
            let value = Double(bytes) / (1024 * 1024)
            if value >= 10 { return String(format: "%.0f", value.rounded()) }
            return String(format: "%.1f", value)
        }
        if expected > 0 { return "\(mega(written))/\(mega(expected)) MB" }
        return "\(mega(written)) MB"
    }

    static func eta(remaining: Int64, rate: Double) -> String {
        guard rate > 1, remaining > 0 else { return "" }
        let seconds = Int(Double(remaining) / rate)
        if seconds >= 3600 { return "\(seconds / 3600)h \(seconds % 3600 / 60)m" }
        if seconds >= 60 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds)s"
    }
}
