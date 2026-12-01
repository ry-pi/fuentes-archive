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

    /// Any MP4-looking rendition: direct ua/mp4, a tar URL that points at mp4, or a format whose URL contains .mp4.
    static func progressiveFile(in variants: [Variant]) -> Variant? {
        let files = variants.filter { variant in
            guard !variant.timeline, !variant.url.isEmpty else { return false }
            let url = variant.url.lowercased()
            if variant.kind == "mp4" || url.contains(".mp4") { return true }
            if variant.kind == "tar", url.contains("mp4") { return true }
            return false
        }
        return files.min { left, right in
            let leftRank = left.kind == "mp4" ? 0 : 1
            let rightRank = right.kind == "mp4" ? 0 : 1
            if leftRank != rightRank { return leftRank < rightRank }
            return left.height < right.height
        }
    }

    static func playlist(in variants: [Variant]) -> Variant? {
        variants.first { variant in
            !variant.timeline && !variant.url.isEmpty && (variant.kind == "hls" || variant.url.lowercased().contains(".m3u8"))
        }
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
                switch await rumbleSample() {
                case let .mp4(url, detail):
                    let prefix = try await rangePrefix(url)
                    guard prefix.data.count > 8 else { return (false, "The range request returned \(prefix.data.count) bytes.") }
                    guard RumbleSamplePick.containsFtyp(prefix.data) else {
                        return (false, "HTTP \(prefix.status) returned \(prefix.data.count) bytes without an ftyp box.")
                    }
                    return (true, "\(detail). \(prefix.data.count) bytes, ftyp found, deleted.")
                case let .playlist(detail):
                    return (true, detail)
                case let .none(detail):
                    return (false, detail)
                }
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
        let modes = infoStrings("UIBackgroundModes")
        if let problem = modes.problem { return (false, problem) }
        let resolved = BackgroundTaskIDs.current()
        var missing = [BackgroundTaskIDs.refreshSuffix, BackgroundTaskIDs.processingSuffix]
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            missing.append(BackgroundTaskIDs.continuedSuffix)
        }
        #endif
        missing = missing.filter { resolved.missingSuffixes.contains($0) }
        let missingModes = ["fetch", "processing"].filter { !modes.values.contains($0) }
        let launch = BackgroundScheduler.registered
        let launched = launch.refresh == nil && launch.processing == nil ? "" : " Launch registered \(launch.report)."
        let used = "Using \(resolved.report). Permitted \(resolved.permitted.isEmpty ? "none" : resolved.permitted.joined(separator: ", ")).\(launched)"
        if missing.isEmpty && missingModes.isEmpty {
            return (true, used)
        }
        var notes = [used]
        if !missing.isEmpty { notes.append("Missing suffix \(missing.joined(separator: ", ")).") }
        if !missingModes.isEmpty { notes.append("Missing UIBackgroundModes \(missingModes.joined(separator: ", ")).") }
        return (false, notes.joined(separator: " "))
    }

    private static func widgetData() -> (ok: Bool, detail: String) {
        WidgetBridge.shared.writeNow()
        let report = AppGroup.inspect(force: true)
        let read = SnapshotStore.loadRead()
        let age: String
        if read.snapshot.updatedAt == .distantPast {
            age = "no snapshot"
        } else {
            age = "\(max(0, Int(Date().timeIntervalSince(read.snapshot.updatedAt))))s old"
        }
        let detail = "\(report.summary)\nSnapshot \(age), \(read.snapshot.videoCount) saved."
        return (report.containerURL != nil, detail)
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

    private enum RumbleSample {
        case mp4(URL, String)
        case playlist(String)
        case none(String)
    }

    private static func rumbleSample() async -> RumbleSample {
        let client = RumbleClient()
        let videos = await rumbleUploads(client)
        if videos.isEmpty {
            return .none("No public uploads were found on the Videos, Live, or Shorts tabs.")
        }
        var playlist: (URL, String)?
        let limit = min(videos.count, 40)
        for item in videos.prefix(limit) {
            guard let watch = URL(string: item.watch) else { continue }
            guard let variants = try? await client.variants(for: watch) else { continue }
            if let file = RumbleSamplePick.progressiveFile(in: variants), let url = URL(string: file.url) {
                let height = file.height > 0 ? " \(file.height)p" : ""
                return .mp4(url, "\(item.title)\(height) \(file.kind)")
            }
            if playlist == nil, let hls = RumbleSamplePick.playlist(in: variants), let url = URL(string: hls.url) {
                playlist = (url, item.title)
            }
        }
        if let playlist {
            do {
                var request = URLRequest(url: playlist.0, timeoutInterval: 30)
                request.setValue("https://rumble.com/", forHTTPHeaderField: "Referer")
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                let text = String(decoding: data.prefix(400), as: UTF8.self)
                guard (200..<400).contains(status), text.contains("#EXTM3U") else {
                    return .none("The HLS playlist for \(playlist.1) returned HTTP \(status) without #EXTM3U.")
                }
                return .playlist("\(playlist.1). No progressive MP4. HLS playlist fetched.")
            } catch {
                return .none("The HLS playlist could not be fetched. \(error.localizedDescription)")
            }
        }
        return .none("No downloadable Rumble file was found on the Videos, Live, or Shorts tabs.")
    }

    private static func rumbleUploads(_ client: RumbleClient) async -> [ListedVideo] {
        let roots = [Channel.videosPage, Channel.livePage, Channel.shortsPage]
        var videos: [ListedVideo] = []
        var seen = Set<String>()
        for root in roots {
            var pageURL: URL? = root
            var pages = 0
            while let current = pageURL, pages < 3, videos.count < 40 {
                pages += 1
                guard let html = try? await client.fetchListing(current) else { break }
                let page = ListingParser.parse(html: html, pageURL: current)
                if page.challenged { break }
                for item in page.items where !item.watch.isEmpty {
                    let key = item.id.isEmpty ? item.watch : item.id
                    if seen.insert(key).inserted { videos.append(item) }
                }
                pageURL = page.nextURL
            }
        }
        return videos
    }
}
