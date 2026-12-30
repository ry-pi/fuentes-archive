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

struct AppGroupAttempt: Equatable {
    var id: String
    var container: Bool
    var defaults: Bool
}

struct WidgetGroupPulse: Codable, Equatable {
    var chosen: String
    var profileGroups: [String]
    var bundleID: String
    var writtenAt: Date
}

struct AppGroupReport: Equatable {
    var profileGroups: [String]
    var binaryGroups: [String]
    var attempts: [AppGroupAttempt]
    var chosen: String?
    var containerURL: URL?
    var defaultsIdentifier: String?
    var workingIDs: [String]
    var hostNote: String?
    var widgetPulse: WidgetGroupPulse?

    var summary: String {
        var lines: [String] = []
        lines.append("Profile groups: \(profileGroups.isEmpty ? "none" : profileGroups.joined(separator: ", "))")
        lines.append("Binary groups: \(binaryGroups.isEmpty ? "none" : binaryGroups.joined(separator: ", "))")
        if attempts.isEmpty {
            lines.append("No candidates.")
        }
        for attempt in attempts {
            let container = attempt.container ? "container available" : "container unavailable"
            let defaults = attempt.defaults ? "defaults available" : "defaults unavailable"
            let mark = attempt.id == chosen ? " chosen" : ""
            lines.append("\(attempt.id): \(container), \(defaults)\(mark)")
        }
        if workingIDs.count > 1 {
            lines.append("Working groups: \(workingIDs.joined(separator: ", "))")
        }
        if let hostNote { lines.append(hostNote) }
        if let widgetPulse {
            let widgetChosen = widgetPulse.chosen.isEmpty ? "none" : widgetPulse.chosen
            let widgetProfiles = widgetPulse.profileGroups.isEmpty ? "none" : widgetPulse.profileGroups.joined(separator: ", ")
            lines.append("Widget group: \(widgetChosen)")
            lines.append("Widget profile groups: \(widgetProfiles)")
            lines.append("Widget bundle: \(widgetPulse.bundleID)")
            lines.append("Widget heartbeat: \(AppGroup.pulseStamp(widgetPulse.writtenAt))")
            if let chosen, !widgetPulse.chosen.isEmpty, chosen == widgetPulse.chosen {
                lines.append("App and widget resolved the same group.")
            } else {
                lines.append("App and widget resolved different groups.")
            }
        } else {
            lines.append("Widget group: no heartbeat yet")
        }
        if chosen == nil {
            lines.append("Chosen: none")
            lines.append("No App Group container accepted a file round-trip. The profile groups, including group.com.SideStore.SideStore.<team>, are tried before group.com.local.fuentesarchive.<team>. UserDefaults(suiteName:) is not shared unless that round-trip works.")
        }
        return lines.joined(separator: "\n")
    }
}

enum AppGroup {
    static let fallback = "group.com.local.fuentesarchive"
    static let baseName = "fuentesarchive"
    static let plistKey = "ArchiveAppGroup"
    private static var cached: (path: String, report: AppGroupReport)?

    static func resolvedID(bundle: Bundle = .main, fileManager: FileManager = .default) -> String {
        inspect(bundle: bundle, fileManager: fileManager).chosen ?? fallback
    }

    static func containerURL(bundle: Bundle = .main, fileManager: FileManager = .default) -> URL? {
        inspect(bundle: bundle, fileManager: fileManager).containerURL
    }

    static func inspect(bundle: Bundle = .main, fileManager: FileManager = .default, force: Bool = false) -> AppGroupReport {
        if !force, let cached, cached.path == bundle.bundlePath { return cached.report }
        let bundles = relatedBundles(bundle)
        var provisions: [Data] = []
        var binaries: [Data] = []
        var listed: [String] = []
        var bundleIDs: [String] = []
        for item in bundles {
            if let url = item.url(forResource: "embedded", withExtension: "mobileprovision"),
               let data = try? Data(contentsOf: url) {
                provisions.append(data)
            }
            if let url = item.executableURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                binaries.append(data)
            }
            if let value = item.object(forInfoDictionaryKey: plistKey) as? String {
                listed.append(value)
            }
            if let identifier = item.bundleIdentifier { bundleIDs.append(identifier) }
        }
        var profileGroups: [String] = []
        var binaryGroups: [String] = []
        var teams: [String] = []
        var applicationIDs: [String] = []
        for data in provisions {
            profileGroups.append(contentsOf: groupIDs(inProvision: data))
            teams.append(contentsOf: teamIDs(inProvision: data))
            applicationIDs.append(contentsOf: applicationIdentifiers(inProvision: data))
        }
        for data in binaries {
            binaryGroups.append(contentsOf: entitlementGroups(inMachO: data))
            teams.append(contentsOf: teamIDs(inBinary: data))
        }
        let candidates = candidateIDs(
            provisionData: provisions,
            binaryData: binaries,
            plistGroups: listed,
            bundleIDs: bundleIDs,
            knownTeams: teams
        )
        var attempts: [AppGroupAttempt] = []
        var chosen: String?
        var container: URL?
        var defaultsID: String?
        var workingIDs: [String] = []
        for identifier in candidates {
            let probe = sharedProbe(identifier, fileManager: fileManager)
            attempts.append(AppGroupAttempt(id: identifier, container: probe.container, defaults: probe.defaults))
            guard probe.container, let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) else { continue }
            workingIDs.append(identifier)
            if container == nil {
                chosen = identifier
                container = url
                if probe.defaults { defaultsID = identifier }
            }
        }
        let pulse = readWidgetPulse(workingIDs: workingIDs, fileManager: fileManager)
        let report = AppGroupReport(
            profileGroups: unique(profileGroups),
            binaryGroups: unique(binaryGroups),
            attempts: attempts,
            chosen: chosen,
            containerURL: container,
            defaultsIdentifier: defaultsID,
            workingIDs: workingIDs,
            hostNote: hostInstallNote(profileGroups: profileGroups, applicationIDs: applicationIDs),
            widgetPulse: pulse
        )
        if report.containerURL != nil {
            cached = (bundle.bundlePath, report)
        } else {
            cached = nil
        }
        return report
    }

    static func candidateIDs(bundle: Bundle) -> [String] {
        inspect(bundle: bundle).attempts.map(\.id)
    }

    static func candidateIDs(provisionData: [Data], binaryData: [Data], plistGroups: [String], bundleIDs: [String] = [], knownTeams: [String] = []) -> [String] {
        var ids: [String] = []
        func addExact(_ values: [String]) {
            for value in values {
                guard let trimmed = tidy(value), !ids.contains(trimmed) else { continue }
                ids.append(trimmed)
            }
        }
        func addOwn(_ values: [String]) {
            for value in values {
                guard let trimmed = clean(value), !ids.contains(trimmed) else { continue }
                ids.append(trimmed)
            }
        }
        var teams = knownTeams
        var profile: [String] = []
        for data in provisionData {
            profile.append(contentsOf: groupIDs(inProvision: data))
            teams.append(contentsOf: teamIDs(inProvision: data))
        }
        var binary: [String] = []
        for data in binaryData {
            binary.append(contentsOf: entitlementGroups(inMachO: data))
            teams.append(contentsOf: teamIDs(inBinary: data))
        }
        let bundles = bundleIDs.isEmpty ? ["com.local.fuentesarchive"] : bundleIDs
        for identifier in bundles {
            if let team = teamSuffix(in: identifier) { teams.append(team) }
        }
        // Groups the profile and the signature actually name, including group.com.SideStore.SideStore.<team>.
        addExact(expandWildcards(profile, teams: teams, bundleIDs: bundles))
        addExact(expandWildcards(binary, teams: teams, bundleIDs: bundles))
        addOwn(plistGroups)
        addOwn([fallback])
        addOwn(variants(teams: unique(teams), bundleIDs: bundles))
        return ids
    }

    static func variants(teams: [String], bundleIDs: [String]) -> [String] {
        var values: [String] = []
        let bundles = bundleIDs + ["com.local.fuentesarchive"]
        for team in teams where isRealTeam(team) {
            values.append("group.com.local.fuentesarchive.\(team)")
            values.append("group.\(team).com.local.fuentesarchive")
            for bundle in bundles {
                values.append("group.\(team).\(bundle)")
                values.append("group.\(bundle).\(team)")
                values.append("group.\(bundle)")
            }
        }
        return values
    }

    static func expandWildcards(_ groups: [String], teams: [String], bundleIDs: [String]) -> [String] {
        var values: [String] = []
        for group in groups {
            if group.contains("*") {
                values.append(fallback)
                values.append(contentsOf: variants(teams: teams, bundleIDs: bundleIDs))
            } else {
                values.append(group)
            }
        }
        return values
    }

    /// A suite counts only after a file written in its container can be read back. `UserDefaults(suiteName:)` alone is not shared.
    static func sharedProbe(_ identifier: String, fileManager: FileManager = .default) -> (container: Bool, defaults: Bool) {
        guard let root = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            return (false, false)
        }
        let probe = root.appendingPathComponent(".fuentes-group-probe")
        let token = UUID().uuidString
        do {
            try token.write(to: probe, atomically: true, encoding: .utf8)
            let readBack = try String(contentsOf: probe, encoding: .utf8)
            try? fileManager.removeItem(at: probe)
            guard readBack == token else { return (false, false) }
        } catch {
            return (false, false)
        }
        guard let defaults = UserDefaults(suiteName: identifier) else { return (true, false) }
        defaults.set(token, forKey: "fuentesarchive.probe")
        let defaultsOK = defaults.string(forKey: "fuentesarchive.probe") == token
        return (true, defaultsOK)
    }

    /// Drops a trailing dot from an unexpanded team suffix and rejects `$(...)` leftovers.
    static func tidy(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("$(") || text.contains("${") { return nil }
        while text.hasSuffix(".") { text.removeLast() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.contains(where: { $0.isEmpty }) else { return nil }
        guard text.hasPrefix("group.") else { return nil }
        return text
    }

    static func clean(_ raw: String) -> String? {
        guard let text = tidy(raw), text.contains(baseName) else { return nil }
        return text
    }

    /// Profile and signature groups are tried as written. A binary string scan only keeps our group or a store group.
    static func isGrantedGroup(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        return lower.contains(baseName) || lower.contains("sidestore") || lower.contains("livecontainer") || lower.contains("altstore")
    }

    static func isRealTeam(_ team: String) -> Bool {
        let trimmed = team.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 12 else { return false }
        return trimmed.allSatisfy { $0.isNumber || $0.isLetter }
    }

    static func hostInstallNote(profileGroups: [String], applicationIDs: [String]) -> String? {
        let haystack = (profileGroups + applicationIDs).joined(separator: " ").lowercased()
        guard haystack.contains("com.sidestore.sidestore") || haystack.contains("livecontainer") else { return nil }
        return "Profile grants SideStore's group. The app and widget try that container before group.com.local.fuentesarchive.<team>."
    }

    static func writeWidgetPulse(bundle: Bundle = .main, fileManager: FileManager = .default) {
        let report = inspect(bundle: bundle, fileManager: fileManager)
        guard !report.workingIDs.isEmpty else { return }
        let pulse = WidgetGroupPulse(
            chosen: report.chosen ?? "",
            profileGroups: report.profileGroups,
            bundleID: bundle.bundleIdentifier ?? "",
            writtenAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(pulse) else { return }
        for identifier in report.workingIDs {
            if let root = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                try? data.write(to: root.appendingPathComponent(widgetPulseFile), options: .atomic)
            }
            UserDefaults(suiteName: identifier)?.set(data, forKey: widgetPulseKey)
        }
    }

    static func readWidgetPulse(workingIDs: [String], fileManager: FileManager = .default) -> WidgetGroupPulse? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var best: WidgetGroupPulse?
        for identifier in workingIDs {
            var data: Data?
            if let root = fileManager.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                data = try? Data(contentsOf: root.appendingPathComponent(widgetPulseFile))
            }
            if data == nil {
                data = UserDefaults(suiteName: identifier)?.data(forKey: widgetPulseKey)
            }
            guard let data, let pulse = try? decoder.decode(WidgetGroupPulse.self, from: data) else { continue }
            if best == nil || pulse.writtenAt > (best?.writtenAt ?? .distantPast) {
                best = pulse
            }
        }
        return best
    }

    static func pulseStamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static let widgetPulseFile = "widget-group.json"
    static let widgetPulseKey = "fuentesarchive.widgetGroup"

    static func applicationIdentifiers(inProvision data: Data) -> [String] {
        guard let plist = plistSlice(data) else { return [] }
        var ids = strings(plist["Name"])
        if let entitlements = plist["Entitlements"] as? [String: Any] {
            ids.append(contentsOf: strings(entitlements["application-identifier"]))
            ids.append(contentsOf: strings(entitlements["com.apple.application-identifier"]))
        }
        return ids
    }

    static func teamSuffix(in bundleID: String) -> String? {
        for part in bundleID.split(separator: ".").reversed() {
            let text = String(part)
            guard text.count == 10 else { continue }
            let team = text.allSatisfy { character in
                character.isNumber || (character.isLetter && character.isUppercase)
            }
            if team { return text }
        }
        return nil
    }

    static func groupIDs(inProvision data: Data) -> [String] {
        guard let plist = plistSlice(data),
              let entitlements = plist["Entitlements"] as? [String: Any] else { return [] }
        return strings(entitlements["com.apple.security.application-groups"]).compactMap(tidy)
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
            if let token = String(data: data[range.lowerBound..<end], encoding: .utf8),
               let cleaned = tidy(token),
               isGrantedGroup(cleaned),
               !found.contains(cleaned) {
                found.append(cleaned)
            }
            index = end
            if found.count > 12 { break }
        }
        return found
    }

    /// Groups named in the LC_CODE_SIGNATURE entitlements blob, then a string scan.
    static func entitlementGroups(inMachO data: Data) -> [String] {
        if let slice = codeSignatureSlice(data), let groups = groupsInSignature(slice), !groups.isEmpty {
            return groups.compactMap(tidy)
        }
        return groupIDs(inBinary: data)
    }

    static func groupsInSignature(_ blob: Data) -> [String]? {
        guard blob.count > 20, readBE(blob, 0) == 0xfade0cc0 else { return nil }
        let count = Int(readBE(blob, 8))
        for index in 0..<count {
            let cursor = 12 + index * 8
            guard cursor + 8 <= blob.count else { return nil }
            let type = readBE(blob, cursor)
            let offset = Int(readBE(blob, cursor + 4))
            guard type == 5, offset >= 0, offset < blob.count else { continue }
            var plist = blob.subdata(in: offset..<blob.count)
            if plist.count > 8, readBE(plist, 0) == 0xfade7171 {
                let length = Int(readBE(plist, 4))
                let end = min(plist.count, max(8, length))
                plist = plist.subdata(in: 8..<end)
            }
            if let parsed = entitlementGroups(inPlist: plist), !parsed.isEmpty { return parsed }
        }
        return nil
    }

    static func entitlementGroups(inPlist data: Data) -> [String]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let groups = strings(plist["com.apple.security.application-groups"])
        return groups.isEmpty ? nil : groups
    }

    static func teamIDs(inBinary data: Data) -> [String] {
        guard let range = data.range(of: Data("application-identifier".utf8)) else { return [] }
        let end = min(data.endIndex, range.upperBound + 80)
        guard let text = String(data: data[range.upperBound..<end], encoding: .isoLatin1) else { return [] }
        let token = text.split { !$0.isLetter && !$0.isNumber && $0 != "." }.first.map(String.init) ?? ""
        if let team = token.split(separator: ".").first, team.count >= 8 { return [String(team)] }
        return []
    }

    private static func codeSignatureSlice(_ data: Data) -> Data? {
        var body = data
        if data.count > 28, readBE(data, 0) == 0xcafebabe || readBE(data, 0) == 0xbebafeca {
            let offset = Int(readBE(data, 16))
            guard offset > 0, offset < data.count else { return nil }
            body = data.subdata(in: offset..<data.count)
        }
        guard body.count > 32, readLE(body, 0) == 0xfeedfacf else { return nil }
        let ncmds = Int(readLE(body, 16))
        var cursor = 32
        for _ in 0..<ncmds {
            guard cursor + 16 <= body.count else { return nil }
            let cmd = readLE(body, cursor)
            let cmdsize = Int(readLE(body, cursor + 4))
            if cmd == 0x1d {
                let dataoff = Int(readLE(body, cursor + 8))
                let datasize = Int(readLE(body, cursor + 12))
                guard dataoff > 0, datasize > 0, dataoff + datasize <= body.count else { return nil }
                return body.subdata(in: dataoff..<(dataoff + datasize))
            }
            if cmdsize < 8 { return nil }
            cursor += cmdsize
        }
        return nil
    }

    private static func readLE(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) | UInt32(data[offset + 1]) << 8 | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
    }

    private static func readBE(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func unique(_ values: [String]) -> [String] {
        var ids: [String] = []
        for value in values where !ids.contains(value) { ids.append(value) }
        return ids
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

struct SnapshotRead: Equatable {
    var snapshot: ArchiveSnapshot
    var available: Bool
}

enum SnapshotStore {
    static let fileName = "snapshot.json"
    static let defaultsKey = "fuentesarchive.snapshot"

    static func write(_ snapshot: ArchiveSnapshot, to root: URL) throws {
        let url = root.appendingPathComponent(fileName)
        let data = encoded(snapshot)
        guard !data.isEmpty else { return }
        try data.write(to: url, options: .atomic)
    }

    static func read(from root: URL) -> ArchiveSnapshot {
        let url = root.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return .empty }
        return decode(data) ?? .empty
    }

    private static var lastSavedPayload: Data?

    static func save(_ snapshot: ArchiveSnapshot) {
        let report = AppGroup.inspect(force: true)
        let identifiers = report.workingIDs.isEmpty ? [report.chosen].compactMap { $0 } : report.workingIDs
        let data = encoded(snapshot)
        var comparable = snapshot
        comparable.updatedAt = .distantPast
        let payload = encoded(comparable)
        if payload == lastSavedPayload, !identifiers.isEmpty {
            let alreadyThere = identifiers.allSatisfy { identifier in
                guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else { return false }
                return FileManager.default.fileExists(atPath: root.appendingPathComponent(fileName).path)
            }
            if alreadyThere { return }
        }
        lastSavedPayload = payload
        for identifier in identifiers {
            if let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                try? write(snapshot, to: root)
            }
            UserDefaults(suiteName: identifier)?.set(data, forKey: defaultsKey)
        }
    }

    static func load(bundle: Bundle = .main) -> ArchiveSnapshot {
        loadRead(bundle: bundle).snapshot
    }

    static func loadRead(bundle: Bundle = .main) -> SnapshotRead {
        let report = AppGroup.inspect(bundle: bundle)
        let identifiers = report.workingIDs.isEmpty ? [report.chosen].compactMap { $0 } : report.workingIDs
        var best = ArchiveSnapshot.empty
        for identifier in identifiers {
            if let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                let snapshot = read(from: root)
                if snapshot.updatedAt > best.updatedAt { best = snapshot }
            }
            if let data = UserDefaults(suiteName: identifier)?.data(forKey: defaultsKey),
               let snapshot = decode(data), snapshot.updatedAt > best.updatedAt {
                best = snapshot
            }
        }
        if best.updatedAt != .distantPast {
            return SnapshotRead(snapshot: best, available: true)
        }
        return SnapshotRead(snapshot: .empty, available: report.containerURL != nil)
    }

    private static func encoded(_ snapshot: ArchiveSnapshot) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(snapshot)) ?? Data()
    }

    private static func decode(_ data: Data) -> ArchiveSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ArchiveSnapshot.self, from: data)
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
        let shown = expected > 0 ? min(written, expected) : written
        if expected > 0 { return "\(mega(shown))/\(mega(expected)) MB" }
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
