import Foundation
import YouTubeKit

enum YouTubeKitPin {
    static let version = "0.4.11"
}

enum YouTubeErrors {
    static func describe(_ error: Error, depth: Int = 0) -> String {
        var parts: [String] = []
        func add(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !parts.contains(trimmed) else { return }
            parts.append(trimmed)
        }
        add(error.localizedDescription)
        add(decodingText(error))
        #if canImport(JavaScriptCore)
        if let solver = error as? YouTubeKit.SignatureSolverError {
            if case let .jsonDecodingFailed(underlying) = solver {
                add(underlying.localizedDescription)
                add(decodingText(underlying))
                add(String(reflecting: underlying))
            }
        }
        #endif
        if depth < 3 {
            let ns = error as NSError
            if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
                add(describe(underlying, depth: depth + 1))
            }
        }
        return parts.joined(separator: " | ")
    }

    private static func decodingText(_ error: Error) -> String {
        guard let decoding = error as? DecodingError else { return "" }
        switch decoding {
        case let .dataCorrupted(context):
            return "data corrupted at \(path(context)): \(context.debugDescription)"
        case let .keyNotFound(key, context):
            return "missing key \(key.stringValue) at \(path(context)): \(context.debugDescription)"
        case let .valueNotFound(type, context):
            return "missing \(type) at \(path(context)): \(context.debugDescription)"
        case let .typeMismatch(type, context):
            return "type mismatch \(type) at \(path(context)): \(context.debugDescription)"
        @unknown default:
            return String(reflecting: decoding)
        }
    }

    private static func path(_ context: DecodingError.Context) -> String {
        let keys = context.codingPath.map(\.stringValue)
        return keys.isEmpty ? "(root)" : keys.joined(separator: ".")
    }
}

enum YouTubeLink {
    static func videoID(in raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let text = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: text),
              let host = components.host?.lowercased() else { return nil }
        let youtube = host == "youtu.be" || host.hasSuffix(".youtu.be") || host == "youtube.com" || host.hasSuffix(".youtube.com") || host.hasSuffix("youtube-nocookie.com")
        guard youtube else { return nil }
        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            let slug = components.path.split(separator: "/").first.map(String.init) ?? ""
            return valid(slug)
        }
        let path = components.path.lowercased()
        if path.hasPrefix("/shorts/") || path.hasPrefix("/live/") || path.hasPrefix("/embed/") {
            let parts = components.path.split(separator: "/")
            if parts.count >= 2 { return valid(String(parts[1])) }
        }
        if let value = components.queryItems?.first(where: { $0.name == "v" })?.value {
            return valid(value)
        }
        return nil
    }

    static func valid(_ id: String) -> String? {
        guard id.count == 11 else { return nil }
        let ok = id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        return ok ? id : nil
    }
}

struct YouTubeOffer: Equatable {
    var height: Int
    var progressive: Bool
    var hasAudio: Bool
    var hasVideo: Bool
    var ext: String
    var native: Bool
}

enum QualityDefault {
    /// Preselects the row closest to the auto-download cap. The download still uses the row the user picks.
    static func closestID(in choices: [DownloadChoice], capHeight: Int?) -> String? {
        guard !choices.isEmpty else { return nil }
        if capHeight == nil { return choices.max { $0.height < $1.height }?.id }
        let cap = capHeight ?? 0
        return choices.min { left, right in
            let leftGap = abs(left.height - cap)
            let rightGap = abs(right.height - cap)
            if leftGap != rightGap { return leftGap < rightGap }
            return left.height <= cap && right.height > cap
        }?.id
    }
}

enum YouTubePicker {
    /// Highest progressive MP4 with audio at or under the cap. If none fit, the next size up.
    static func index(of offers: [YouTubeOffer], capHeight: Int?) -> Int? {
        let progressive = offers.enumerated().filter {
            $0.element.progressive && $0.element.hasAudio && $0.element.hasVideo && $0.element.native && $0.element.ext == "mp4"
        }
        let under = progressive.filter { capHeight == nil || $0.element.height <= capHeight! }
        if let best = under.max(by: { $0.element.height < $1.element.height }) { return best.offset }
        let over = progressive.filter { capHeight != nil && $0.element.height > capHeight! }
        return over.min(by: { $0.element.height < $1.element.height })?.offset
    }
}

enum YouTubeArchive {
    struct Resolved {
        var videoID: String
        var title: String
        var thumbnail: String?
        var watch: String
        var streamURL: URL
        var height: Int
    }

    enum Stage: String {
        case parse, metadata, streams, select
    }

    struct Failure: LocalizedError {
        var stage: Stage
        var videoID: String
        var message: String
        var errorDescription: String? { message }
    }

    struct Catalog {
        var videoID: String
        var title: String
        var thumbnail: String?
        var watch: String
        var choices: [DownloadChoice]
    }

    static func catalog(raw: String) async throws -> Catalog {
        guard let videoID = YouTubeLink.videoID(in: raw) else {
            throw Failure(stage: .parse, videoID: "", message: "That is not a YouTube watch, youtu.be, or Shorts link.")
        }
        let loaded = try await load(videoID: videoID)
        let duration = await watchDuration(videoID: videoID)
        let choices = await annotateSizes(progressiveChoices(loaded.streams), streams: loaded.streams, duration: duration)
        return Catalog(videoID: videoID, title: loaded.title, thumbnail: loaded.thumbnail, watch: loaded.watch, choices: choices)
    }

    static func resolve(raw: String, capHeight: Int?) async throws -> Resolved {
        guard let videoID = YouTubeLink.videoID(in: raw) else {
            throw Failure(stage: .parse, videoID: "", message: "That is not a YouTube watch, youtu.be, or Shorts link.")
        }
        let loaded = try await load(videoID: videoID)
        let offers = loaded.streams.map {
            YouTubeOffer(
                height: $0.videoResolution ?? 0,
                progressive: $0.isProgressive,
                hasAudio: $0.includesAudioTrack,
                hasVideo: $0.includesVideoTrack,
                ext: $0.fileExtension.rawValue,
                native: $0.isNativelyPlayable
            )
        }
        guard let index = YouTubePicker.index(of: offers, capHeight: capHeight), loaded.streams.indices.contains(index) else {
            throw Failure(stage: .select, videoID: videoID, message: "No progressive MP4 with audio matched the quality setting. Separate video and audio streams are not muxed.")
        }
        let stream = loaded.streams[index]
        return Resolved(videoID: videoID, title: loaded.title, thumbnail: loaded.thumbnail, watch: loaded.watch, streamURL: stream.url, height: stream.videoResolution ?? 0)
    }

    private struct Loaded {
        var title: String
        var thumbnail: String?
        var watch: String
        var streams: [YouTubeKit.Stream]
    }

    /// Local signature solving first, then YouTubeKit's remote extractor when local JSON decoding fails.
    private static var archiveMethods: [YouTubeKit.YouTube.ExtractionMethod] {
        #if canImport(JavaScriptCore)
        [.local, .remote]
        #else
        [.remote]
        #endif
    }

    private static func load(videoID: String) async throws -> Loaded {
        let watch = "https://www.youtube.com/watch?v=\(videoID)"
        let youtube = YouTubeKit.YouTube(videoID: videoID, methods: archiveMethods)
        var title = "YouTube \(videoID)"
        var thumbnail: String?
        do {
            let metadata = try await youtube.metadata
            if let metadata, !metadata.title.isEmpty { title = metadata.title }
            thumbnail = metadata?.thumbnail?.url.absoluteString
        } catch {
            throw Failure(stage: .metadata, videoID: videoID, message: YouTubeErrors.describe(error))
        }
        let streams: [YouTubeKit.Stream]
        do {
            streams = try await youtube.streams
        } catch {
            throw Failure(stage: .streams, videoID: videoID, message: YouTubeErrors.describe(error))
        }
        return Loaded(title: title, thumbnail: thumbnail, watch: watch, streams: streams)
    }

    private static func progressiveChoices(_ streams: [YouTubeKit.Stream]) -> [DownloadChoice] {
        var choices: [DownloadChoice] = []
        for stream in streams {
            let offer = YouTubeOffer(
                height: stream.videoResolution ?? 0,
                progressive: stream.isProgressive,
                hasAudio: stream.includesAudioTrack,
                hasVideo: stream.includesVideoTrack,
                ext: stream.fileExtension.rawValue,
                native: stream.isNativelyPlayable
            )
            guard offer.progressive, offer.hasAudio, offer.hasVideo, offer.native, offer.ext == "mp4", offer.height > 0 else { continue }
            let choice = DownloadChoice(
                id: "yt-\(offer.height)",
                title: "\(offer.height)p",
                detail: "MP4",
                height: offer.height,
                audioOnly: false,
                container: "mp4",
                kind: "mp4",
                url: stream.url.absoluteString,
                bitrate: stream.bitrate ?? 0,
                bytes: 0,
                estimated: false
            )
            if let existing = choices.firstIndex(where: { $0.height == choice.height }) {
                if choice.bitrate > choices[existing].bitrate { choices[existing] = choice }
                continue
            }
            choices.append(choice)
        }
        return choices.sorted { $0.height > $1.height }
    }

    static func lengthSeconds(in page: String) -> Double? {
        let markers = ["\"lengthSeconds\":\"", "lengthSeconds\":\""]
        for marker in markers {
            guard let range = page.range(of: marker) else { continue }
            let digits = page[range.upperBound...].prefix { $0.isNumber }
            if let value = Double(digits), value > 0 { return value }
        }
        return nil
    }

    private static func watchDuration(videoID: String) async -> Double? {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoID)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let page = String(data: data, encoding: .utf8) else { return nil }
        return lengthSeconds(in: page)
    }

    private static func annotateSizes(_ choices: [DownloadChoice], streams: [YouTubeKit.Stream], duration: Double?) async -> [DownloadChoice] {
        var copy = choices
        for index in copy.indices {
            guard let remote = URL(string: copy[index].url) else { continue }
            if let length = await contentLength(remote), length > 0 {
                copy[index].bytes = length
                copy[index].estimated = false
                continue
            }
            let bitrate = streams.first { $0.url.absoluteString == copy[index].url }?.bitrate ?? copy[index].bitrate
            if let estimate = YouTubeByteEstimate.fromBitrate(bitsPerSecond: bitrate, duration: duration ?? 0) {
                copy[index].bytes = estimate
                copy[index].estimated = true
                continue
            }
            if let pair = await adaptivePairBytes(height: copy[index].height, streams: streams, duration: duration) {
                copy[index].bytes = pair
                copy[index].estimated = true
            }
        }
        return copy
    }

    private static func adaptivePairBytes(height: Int, streams: [YouTubeKit.Stream], duration: Double?) async -> Int64? {
        let videos = streams.filter { $0.isAdaptive && $0.includesVideoTrack && !$0.includesAudioTrack && ($0.videoResolution ?? 0) == height }
        let audios = streams.filter { $0.isAdaptive && $0.includesAudioTrack && !$0.includesVideoTrack }
        guard let video = videos.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }),
              let audio = audios.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }) else { return nil }
        let videoBytes = await contentLength(video.url) ?? 0
        let audioBytes = await contentLength(audio.url) ?? 0
        if videoBytes > 0 || audioBytes > 0 { return videoBytes + audioBytes }
        return YouTubeByteEstimate.pair(videoBitsPerSecond: video.bitrate ?? 0, audioBitsPerSecond: audio.bitrate ?? 0, duration: duration ?? 0)
    }

    private static func contentLength(_ url: URL) async -> Int64? {
        var head = URLRequest(url: url, timeoutInterval: 12)
        head.httpMethod = "HEAD"
        if let length = await objectLength(head), length > 0 { return length }
        var range = URLRequest(url: url, timeoutInterval: 12)
        range.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        return await objectLength(range)
    }

    private static func objectLength(_ request: URLRequest) async -> Int64? {
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        let headerLength = Int64(http.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
        let reading = TransferProgress.reconcile(
            taskWritten: 0,
            taskExpected: max(http.expectedContentLength, 0),
            status: http.statusCode,
            contentLength: headerLength,
            contentRange: http.value(forHTTPHeaderField: "Content-Range")
        )
        return reading.expected > 0 ? reading.expected : nil
    }
}

enum YouTubeLog {
    struct Entry: Codable, Identifiable, Equatable {
        var id: String
        var date: Date
        var url: String
        var videoID: String
        var stage: String
        var message: String
        var kitVersion: String
    }

    private static let lock = NSLock()
    private static var cached: [Entry]?

    static func fileURL() -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("youtube-errors.json")
    }

    static func entries() -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let loaded = (try? Data(contentsOf: fileURL())).flatMap { try? JSONDecoder.archive.decode([Entry].self, from: $0) } ?? []
        cached = loaded
        return loaded
    }

    static func append(url: String, videoID: String, stage: String, message: String) {
        lock.lock()
        var items = cached ?? ((try? Data(contentsOf: fileURL())).flatMap { try? JSONDecoder.archive.decode([Entry].self, from: $0) } ?? [])
        items.append(Entry(id: UUID().uuidString, date: Date(), url: url, videoID: videoID, stage: stage, message: message, kitVersion: YouTubeKitPin.version))
        if items.count > 200 { items.removeFirst(items.count - 200) }
        cached = items
        let data = try? JSONEncoder.archive.encode(items)
        lock.unlock()
        if let data { try? data.write(to: fileURL(), options: .atomic) }
    }

    static func clear() {
        lock.lock()
        cached = []
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL())
    }

    static func text() -> String {
        let formatter = ISO8601DateFormatter()
        return entries().map { entry in
            "\(formatter.string(from: entry.date)) \(entry.stage) \(entry.videoID) \(entry.url) \(entry.message) YouTubeKit \(entry.kitVersion)"
        }.joined(separator: "\n")
    }
}
