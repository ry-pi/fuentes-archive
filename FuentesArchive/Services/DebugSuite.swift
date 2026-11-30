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
    static let minimumBytes: Int64 = 10_000
    static let maximumBytes: Int64 = 20_000_000

    /// Smallest direct progressive MP4 whose known size is under the debug cap.
    static func file(in variants: [Variant]) -> Variant? {
        let files = variants.filter { variant in
            variant.kind == "mp4"
                && !variant.audioOnly
                && !variant.timeline
                && variant.height > 0
                && DownloadOffers.isDirectFile(variant.url)
                && variant.size >= minimumBytes
                && variant.size <= maximumBytes
        }
        return files.min { $0.size < $1.size }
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
        DebugStep(id: "background", title: "Background task registration", state: .waiting, detail: "", milliseconds: 0)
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
                remote = url
            } else {
                let resolved = try await YouTubeArchive.resolve(raw: "https://www.youtube.com/watch?v=\(DebugSamples.youtubeID)", capHeight: 360)
                remote = resolved.streamURL
            }
            var head = URLRequest(url: remote, timeoutInterval: 20)
            head.httpMethod = "HEAD"
            let advertised: Int64
            if let (_, headResponse) = try? await URLSession.shared.data(for: head) {
                advertised = (headResponse as? HTTPURLResponse)?.expectedContentLength ?? -1
            } else {
                advertised = -1
            }
            if rumble && advertised > 0 && (advertised < RumbleSamplePick.minimumBytes || advertised > RumbleSamplePick.maximumBytes) {
                return (false, "The chosen Rumble file is not under 20 MB, so it was not downloaded.")
            }
            if !rumble && advertised > 20_000_000 {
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

    /// Info.plist arrays sometimes fail a direct `[String]` cast. Read the key, then accept either bridge.
    private static func infoStrings(_ key: String) -> (values: [String], problem: String?) {
        guard let object = Bundle.main.object(forInfoDictionaryKey: key) else {
            return ([], "\(key) is missing from the app Info.plist.")
        }
        if let values = object as? [String] {
            return (values, nil)
        }
        if let values = object as? NSArray {
            let strings = values.compactMap { $0 as? String }
            if strings.count == values.count {
                return (strings, nil)
            }
        }
        return ([], "\(key) was \(String(describing: type(of: object))), not a list of strings.")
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
        if !missingIDs.isEmpty { notes.append("Missing \(missingIDs.joined(separator: ", ")).") }
        if !missingModes.isEmpty { notes.append("Missing UIBackgroundModes \(missingModes.joined(separator: ", ")).") }
        return (false, notes.joined(separator: " "))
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
            return (nil, "Rumble asked for a browser check, so no short progressive MP4 could be chosen.")
        }
        let videos = page.items.filter { $0.disposition == .downloadable && !$0.watch.isEmpty }
        if videos.isEmpty {
            return (nil, "The Videos tab had no public uploads to check for a progressive MP4.")
        }
        for item in videos {
            guard let watch = URL(string: item.watch) else { continue }
            guard let variants = try? await client.variants(for: watch) else { continue }
            var sized = variants
            for index in sized.indices {
                let variant = sized[index]
                let needsLength = variant.kind == "mp4" && !variant.audioOnly && !variant.timeline && variant.height > 0 && DownloadOffers.isDirectFile(variant.url) && variant.size <= 0
                guard needsLength, let url = URL(string: variant.url), let length = await client.contentLength(url) else { continue }
                sized[index].size = length
            }
            if let file = RumbleSamplePick.file(in: sized), let url = URL(string: file.url) {
                return (url, "\(item.title) \(file.height)p")
            }
        }
        return (nil, "No recent Videos-tab upload has one progressive MP4 under 20 MB.")
    }
}
