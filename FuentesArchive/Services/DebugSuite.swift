import AVFoundation
import Foundation
import Photos
import SwiftUI
import UIKit

enum DebugSamples {
    /// "Me at the zoo", about 19 seconds.
    static let youtubeID = "jNQXAC9IVRw"
}

enum RumbleSamplePick {
    static let prefixBytes = 3 * 1024 * 1024

    /// Lowest direct progressive MP4. The debug step only reads the first few megabytes.
    static func progressiveFile(in variants: [Variant]) -> Variant? {
        let files = variants.filter { variant in
            variant.kind == "mp4"
                && !variant.audioOnly
                && !variant.timeline
                && variant.height > 0
                && DownloadOffers.isDirectFile(variant.url)
        }
        return files.min { $0.height < $1.height }
    }

    static func containsFtyp(_ data: Data) -> Bool {
        data.range(of: Data("ftyp".utf8)) != nil
    }
}

private final class RangePrefix: NSObject, URLSessionDataDelegate {
    let limit: Int
    private var data = Data()
    private var status = 0
    private var continuation: CheckedContinuation<(Int, Data), Error>?

    init(limit: Int) { self.limit = limit }

    func fetch(_ request: URLRequest) async throws -> (Int, Data) {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let room = limit - self.data.count
        if room > 0 { self.data.append(data.prefix(room)) }
        if self.data.count >= limit { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let pending = continuation
        self.continuation = nil
        if data.count >= 8 {
            pending?.resume(returning: (status, data))
            return
        }
        if let error {
            pending?.resume(throwing: error)
        } else {
            pending?.resume(returning: (status, data))
        }
    }
}

enum DebugReports {
    static func folder() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DebugReports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func list() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func write(_ text: String) -> URL? {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = folder().appendingPathComponent("debug-\(stamp).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

struct DebugStep: Identifiable, Equatable {
    enum State: Equatable {
        case waiting, running, passed, failed
        var label: String {
            switch self {
            case .waiting: return "Waiting"
            case .running: return "Running"
            case .passed: return "Pass"
            case .failed: return "Fail"
            }
        }
        var color: Color {
            switch self {
            case .waiting: return Theme.muted
            case .running: return Theme.gold
            case .passed: return Theme.ok
            case .failed: return Theme.danger
            }
        }
    }

    var id: String
    var title: String
    var state: State
    var detail: String
    var milliseconds: Int
}

@MainActor
final class DebugRun: ObservableObject {
    @Published var steps: [DebugStep] = DebugRun.checklist
    @Published var running = false
    @Published var reportURL: URL?

    static let checklist: [DebugStep] = [
        DebugStep(id: "rumble-feed", title: "Rumble feed refresh", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "rumble-file", title: "Rumble sample download", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "youtube-file", title: "YouTube sample download", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "photos", title: "Photos permission", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "storage", title: "Free storage", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "rumble-net", title: "Reach rumble.com", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "youtube-net", title: "Reach youtube.com", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "settings", title: "Settings JSON decode", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "background", title: "Background task registration", state: .waiting, detail: "", milliseconds: 0),
        DebugStep(id: "widget", title: "Widget data", state: .waiting, detail: "", milliseconds: 0)
    ]

    func start(model: AppModel) async {
        guard !running else { return }
        running = true
        steps = Self.checklist
        for index in steps.indices {
            steps[index].state = .running
            let started = Date()
            let result = await Self.run(steps[index].id, model: model)
            steps[index].milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            steps[index].state = result.ok ? .passed : .failed
            steps[index].detail = result.detail
        }
        reportURL = DebugReports.write(report(model: model))
        running = false
    }

    private func report(model: AppModel) -> String {
        let device = UIDevice.current
        var lines = [
            "Fuentes Archive \(AppVersion.current)",
            "\(device.model) \(device.systemName) \(device.systemVersion)",
            "YouTubeKit \(YouTubeKitPin.version)",
            "Appearance \(model.settings.appearance.rawValue)",
            ""
        ]
        for step in steps {
            lines.append("\(step.state.label) \(step.milliseconds)ms \(step.title)")
            if !step.detail.isEmpty { lines.append(step.detail) }
        }
        return lines.joined(separator: "\n")
    }

    private static func run(_ id: String, model: AppModel) async -> (ok: Bool, detail: String) {
        switch id {
        case "rumble-feed":
            await model.syncAndWait(trigger: "debug")
            if let error = model.snapshot.lastError, !error.isEmpty {
                return (false, error)
            }
            return (true, "Sync finished.")
        case "rumble-file":
            return await sampleDownload(rumble: true)
        case "youtube-file":
            return await sampleDownload(rumble: false)
        case "photos":
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            switch status {
            case .authorized, .limited:
                return (true, "Photos add access is on.")
            case .notDetermined:
                return (false, "Photos access was not determined.")
            case .denied, .restricted:
                return (false, "Photos add access is off.")
            @unknown default:
                return (false, "Unknown Photos status.")
            }
        case "storage":
            let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            let free = values?.volumeAvailableCapacityForImportantUsage ?? 0
            let ok = free > 50_000_000
            return (ok, "\(Format.bytes(free)) free.")
        case "rumble-net":
            return await reach("https://rumble.com")
        case "youtube-net":
            return await reach("https://youtube.com")
        case "settings":
            do {
                let data = try JSONEncoder.archive.encode(Settings())
                let decoded = try JSONDecoder.archive.decode(Settings.self, from: data)
                return (decoded.appearance == .dark, "Settings encoded and decoded.")
            } catch {
                return (false, error.localizedDescription)
            }
        case "background":
            return backgroundRegistration()
        case "widget":
            return widgetData()
        default:
            return (false, "Unknown step.")
        }
    }

    private static func reach(_ text: String) async -> (ok: Bool, detail: String) {
        guard let url = URL(string: text) else { return (false, "Bad URL") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (code > 0 && code < 500, "HTTP \(code)")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private static func sampleDownload(rumble: Bool) async -> (ok: Bool, detail: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let remote: URL
            if rumble {
                let picked = await shortRumbleFile()
                guard let url = picked.url else { return (false, picked.detail) }
                let prefix = try await rangePrefix(url)
                guard prefix.data.count > 8 else { return (false, "The range request returned \(prefix.data.count) bytes.") }
                guard RumbleSamplePick.containsFtyp(prefix.data) else {
                    return (false, "HTTP \(prefix.status) returned \(prefix.data.count) bytes without an ftyp box.")
                }
                return (true, "\(picked.detail). \(prefix.data.count) bytes, ftyp found, deleted.")
            }
            let resolved = try await YouTubeArchive.resolve(raw: "https://www.youtube.com/watch?v=\(DebugSamples.youtubeID)", capHeight: 360)
            remote = resolved.streamURL
            var head = URLRequest(url: remote, timeoutInterval: 20)
            head.httpMethod = "HEAD"
            let advertised: Int64
            if let (_, headResponse) = try? await URLSession.shared.data(for: head) {
                advertised = (headResponse as? HTTPURLResponse)?.expectedContentLength ?? -1
            } else {
                advertised = -1
            }
            if advertised > 20_000_000 {
                return (false, "Sample is larger than 20 MB, so it was not downloaded.")
            }
            let (source, response) = try await URLSession.shared.download(from: remote)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { return (false, "HTTP \(status)") }
            try FileManager.default.moveItem(at: source, to: file)
            let size = DiskUsage.fileBytes(file)
            guard size > 10_000 else { return (false, "Downloaded file is \(size) bytes.") }
            if size > 20_000_000 { return (false, "Downloaded sample is larger than 20 MB.") }
            let asset = AVURLAsset(url: file)
            let playable = try await asset.load(.isPlayable)
            let duration = try await asset.load(.duration).seconds
            guard playable, duration > 0.5 else { return (false, "File is not playable.") }
            return (true, "\(Format.bytes(size)), \(Int(duration))s, deleted.")
        } catch {
            let message: String
            if let failure = error as? YouTubeArchive.Failure {
                message = failure.message
                if !rumble {
                    YouTubeLog.append(url: "https://www.youtube.com/watch?v=\(DebugSamples.youtubeID)", videoID: failure.videoID.isEmpty ? DebugSamples.youtubeID : failure.videoID, stage: failure.stage.rawValue, message: message)
                }
            } else {
                message = YouTubeErrors.describe(error)
                if !rumble {
                    YouTubeLog.append(url: "https://www.youtube.com/watch?v=\(DebugSamples.youtubeID)", videoID: DebugSamples.youtubeID, stage: "download", message: message)
                }
            }
            return (false, message)
        }
    }

    /// `object(forInfoDictionaryKey:)` sometimes misses arrays that are present in the bundled file.
    private static func infoStrings(_ key: String) -> (values: [String], problem: String?) {
        let fromObject = stringList(Bundle.main.object(forInfoDictionaryKey: key))
        if !fromObject.isEmpty { return (fromObject, nil) }
        if let url = Bundle.main.url(forResource: "Info", withExtension: "plist"),
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let fromFile = stringList(plist[key])
            if !fromFile.isEmpty { return (fromFile, nil) }
        }
        if Bundle.main.object(forInfoDictionaryKey: key) == nil {
            return ([], "\(key) is missing from the built Info.plist.")
        }
        return ([], "\(key) was not a list of strings in the built Info.plist.")
    }

    private static func stringList(_ value: Any?) -> [String] {
        if let values = value as? [String] { return values }
        if let values = value as? NSArray {
            let strings = values.compactMap { $0 as? String }
            if strings.count == values.count { return strings }
        }
        if let text = value as? String, !text.isEmpty { return [text] }
        return []
    }

    private static func backgroundRegistration() -> (ok: Bool, detail: String) {
        let identifiers = infoStrings("BGTaskSchedulerPermittedIdentifiers")
        if let problem = identifiers.problem { return (false, problem) }
        let modes = infoStrings("UIBackgroundModes")
        if let problem = modes.problem { return (false, problem) }
        var required = [BackgroundScheduler.refreshID, BackgroundScheduler.processingID]
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            required.append(ContinuedDownloads.identifier)
        }
        #endif
        let missingIDs = required.filter { !identifiers.values.contains($0) }
        let missingModes = ["fetch", "processing"].filter { !modes.values.contains($0) }
        if missingIDs.isEmpty && missingModes.isEmpty {
            let continued = required.contains(ContinuedDownloads.identifier)
                ? "Continued processing is registered."
                : "Continued processing is not registered on this iOS version."
            return (true, "Background identifiers are in Info.plist. \(continued)")
        }
        var notes: [String] = []
        if !missingIDs.isEmpty {
            let found = identifiers.values.isEmpty ? "none" : identifiers.values.joined(separator: ", ")
            notes.append("Missing \(missingIDs.joined(separator: ", ")). Info.plist lists \(found).")
        }
        if !missingModes.isEmpty { notes.append("Missing UIBackgroundModes \(missingModes.joined(separator: ", ")).") }
        return (false, notes.joined(separator: " "))
    }

    private static func widgetData() -> (ok: Bool, detail: String) {
        WidgetBridge.shared.writeNow()
        let identifier = AppGroup.resolvedID()
        let root = AppGroup.containerURL()
        let snapshot = root.map { SnapshotStore.read(from: $0) } ?? .empty
        let age: String
        if snapshot.updatedAt == .distantPast {
            age = "no snapshot"
        } else {
            age = "\(max(0, Int(Date().timeIntervalSince(snapshot.updatedAt))))s old"
        }
        let detail = "Group \(identifier). Container \(root == nil ? "unavailable" : "accessible"). Snapshot \(age), \(snapshot.videoCount) saved."
        return (root != nil, detail)
    }

    private static func rangePrefix(_ url: URL) async throws -> (status: Int, data: Data) {
        var request = URLRequest(url: url, timeoutInterval: 40)
        request.setValue("bytes=0-\(RumbleSamplePick.prefixBytes - 1)", forHTTPHeaderField: "Range")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("https://rumble.com/", forHTTPHeaderField: "Referer")
        let status: Int
        let data: Data
        (status, data) = try await RangePrefix(limit: RumbleSamplePick.prefixBytes).fetch(request)
        return (status, data)
    }

    private static func shortRumbleFile() async -> (url: URL?, detail: String) {
        let client = RumbleClient()
        let html: String
        do {
            html = try await client.fetchListing(Channel.videosPage)
        } catch {
            return (nil, "Could not read the Videos tab. \(error.localizedDescription)")
        }
        let page = ListingParser.parse(html: html, pageURL: Channel.videosPage)
        if page.challenged {
            return (nil, "Rumble asked for a browser check, so no progressive MP4 could be chosen.")
        }
        let videos = page.items.filter { $0.disposition == .downloadable && !$0.watch.isEmpty }
        if videos.isEmpty {
            return (nil, "The Videos tab had no public uploads to check for a progressive MP4.")
        }
        for item in videos {
            guard let watch = URL(string: item.watch) else { continue }
            guard let variants = try? await client.variants(for: watch) else { continue }
            if let file = RumbleSamplePick.progressiveFile(in: variants), let url = URL(string: file.url) {
                return (url, "\(item.title) \(file.height)p")
            }
        }
        return (nil, "No recent Videos-tab upload published a progressive MP4.")
    }
}
