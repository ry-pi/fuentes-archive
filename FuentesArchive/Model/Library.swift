import Foundation

enum Quality: String, Codable, CaseIterable, Identifiable {
    case best, p1080, p720, p480, p360
    var id: String { rawValue }
    var capHeight: Int? {
        switch self {
        case .best: return nil
        case .p1080: return 1080
        case .p720: return 720
        case .p480: return 480
        case .p360: return 360
        }
    }
    var label: String {
        switch self {
        case .best: return "Best available"
        case .p1080: return "Up to 1080p"
        case .p720: return "Up to 720p"
        case .p480: return "Up to 480p"
        case .p360: return "Up to 360p"
        }
    }
}

enum DownloadStatus: String, Codable {
    case catalogued
    case queued
    case waitingForWiFi
    case downloading
    case paused
    case downloaded
    case failed
    case waiting
    case skipped

    var label: String {
        switch self {
        case .catalogued: return "Not downloaded"
        case .queued: return "Queued"
        case .waitingForWiFi: return "Waiting for Wi-Fi"
        case .downloading: return "Downloading"
        case .paused: return "Paused"
        case .downloaded: return "Saved"
        case .failed: return "Failed"
        case .waiting: return "Waiting"
        case .skipped: return "Skipped"
        }
    }
}

struct DownloadRequest: Codable, Equatable {
    var url: String
    var kind: String
    var height: Int
    var audioOnly: Bool
    var container: String
    var bytes: Int64
    var label: String
    /// Bits per second when the source published one. Missing on older library files.
    var bitrate: Int? = nil
}

struct SavedQuality: Codable, Equatable {
    static let rumbleProgressive = "Rumble progressive MP4"
    static let rumbleHLS = "Rumble HLS"
    static let youtube = "YouTube"

    var height: Int?
    /// Display height such as "1080p", or "Audio".
    var label: String
    var source: String
    var container: String
    var bitrate: Int?
    var fileBytes: Int64
    var downloadedAt: Date

    static func captured(record: VideoRecord, fileBytes: Int64, qualityText: String, now: Date = Date()) -> SavedQuality {
        let ext = ((record.relativePath as NSString?)?.pathExtension ?? record.request?.container ?? "mp4").lowercased()
        let source = sourceName(record: record, qualityText: qualityText, container: ext)
        let height = record.request?.height ?? height(in: qualityText)
        let label = QualityLabel.display(qualityText) ?? height.map { "\($0)p" } ?? (record.request?.audioOnly == true ? "Audio" : "Video")
        let bitrate = record.request?.bitrate
        return SavedQuality(
            height: (height ?? 0) > 0 ? height : nil,
            label: label,
            source: source,
            container: ext.isEmpty ? "mp4" : ext,
            bitrate: (bitrate ?? 0) > 0 ? bitrate : nil,
            fileBytes: max(fileBytes, 0),
            downloadedAt: now
        )
    }

    private static func sourceName(record: VideoRecord, qualityText: String, container: String) -> String {
        let watch = record.watchURL.lowercased()
        if record.id.hasPrefix("yt-") || watch.contains("youtube.com") || watch.contains("youtu.be") {
            return youtube
        }
        let kind = record.request?.kind ?? ""
        if kind == "hls" || kind == "tar" || container == "ts" || qualityText.localizedCaseInsensitiveContains("mpeg-ts") || record.segmentTotal > 1 {
            return rumbleHLS
        }
        return rumbleProgressive
    }

    private static func height(in text: String) -> Int? {
        guard let display = QualityLabel.display(text), display.hasSuffix("p"), let value = Int(display.dropLast()), value > 0 else { return nil }
        return value
    }
}

struct VideoRecord: Codable, Identifiable, Equatable {
    var id: String
    var permalink: String
    var title: String
    var watchURL: String
    var thumbnailURL: String?
    var published: Date?
    var duration: Double?
    var views: Int?
    var channelName: String?
    var disposition: Disposition
    var status: DownloadStatus
    var progress: Double
    var bytesWritten: Int64
    var bytesExpected: Int64
    var relativePath: String?
    var qualityLabel: String?
    var errorMessage: String?
    var attemptCount: Int
    var nextRetryAt: Date?
    var segmentTotal: Int
    var segmentDone: Int
    var updatedAt: Date
    var request: DownloadRequest? = nil
    var bytesPerSecond: Double = 0
    var playbackSeconds: Double = 0
    /// Pasted from a link. Sync and automatic cleanup leave it alone.
    var manuallyAdded: Bool = false
    /// Set once playback finishes or gets within two minutes of the end. Nothing clears this.
    var watched: Bool = false
    /// Present after a finished download. Older library files omit it.
    var savedQuality: SavedQuality? = nil
    /// When this download was queued. Progress updates must not change it.
    var queuedAt: Date? = nil
    /// Listed from the channel livestreams tab.
    var isStream: Bool = false

    var isAudio: Bool {
        if request?.audioOnly == true { return true }
        let ext = (relativePath as NSString?)?.pathExtension.lowercased() ?? ""
        return ext == "m4a" || ext == "aac"
    }

    enum CodingKeys: String, CodingKey {
        case id, permalink, title, watchURL, thumbnailURL, published, duration, views, channelName
        case disposition, status, progress, bytesWritten, bytesExpected, relativePath, qualityLabel
        case errorMessage, attemptCount, nextRetryAt, segmentTotal, segmentDone, updatedAt
        case request, bytesPerSecond, playbackSeconds, manuallyAdded, watched, savedQuality, queuedAt, isStream
    }

    init(id: String, permalink: String, title: String, watchURL: String, thumbnailURL: String?, published: Date?, duration: Double?, views: Int?, channelName: String?, disposition: Disposition, status: DownloadStatus, progress: Double, bytesWritten: Int64, bytesExpected: Int64, relativePath: String?, qualityLabel: String?, errorMessage: String?, attemptCount: Int, nextRetryAt: Date?, segmentTotal: Int, segmentDone: Int, updatedAt: Date, request: DownloadRequest? = nil, bytesPerSecond: Double = 0, playbackSeconds: Double = 0, manuallyAdded: Bool = false, watched: Bool = false, savedQuality: SavedQuality? = nil, queuedAt: Date? = nil, isStream: Bool = false) {
        self.id = id
        self.permalink = permalink
        self.title = title
        self.watchURL = watchURL
        self.thumbnailURL = thumbnailURL
        self.published = published
        self.duration = duration
        self.views = views
        self.channelName = channelName
        self.disposition = disposition
        self.status = status
        self.progress = progress
        self.bytesWritten = bytesWritten
        self.bytesExpected = bytesExpected
        self.relativePath = relativePath
        self.qualityLabel = qualityLabel
        self.errorMessage = errorMessage
        self.attemptCount = attemptCount
        self.nextRetryAt = nextRetryAt
        self.segmentTotal = segmentTotal
        self.segmentDone = segmentDone
        self.updatedAt = updatedAt
        self.request = request
        self.bytesPerSecond = bytesPerSecond
        self.playbackSeconds = playbackSeconds
        self.manuallyAdded = manuallyAdded
        self.watched = watched
        self.savedQuality = savedQuality
        self.queuedAt = queuedAt
        self.isStream = isStream
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        permalink = try container.decode(String.self, forKey: .permalink)
        title = try container.decode(String.self, forKey: .title)
        watchURL = try container.decode(String.self, forKey: .watchURL)
        thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        published = try container.decodeIfPresent(Date.self, forKey: .published)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        views = try container.decodeIfPresent(Int.self, forKey: .views)
        channelName = try container.decodeIfPresent(String.self, forKey: .channelName)
        disposition = try container.decode(Disposition.self, forKey: .disposition)
        status = try container.decode(DownloadStatus.self, forKey: .status)
        progress = try container.decode(Double.self, forKey: .progress)
        bytesWritten = try container.decode(Int64.self, forKey: .bytesWritten)
        bytesExpected = try container.decode(Int64.self, forKey: .bytesExpected)
        relativePath = try container.decodeIfPresent(String.self, forKey: .relativePath)
        qualityLabel = try container.decodeIfPresent(String.self, forKey: .qualityLabel)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        attemptCount = try container.decode(Int.self, forKey: .attemptCount)
        nextRetryAt = try container.decodeIfPresent(Date.self, forKey: .nextRetryAt)
        segmentTotal = try container.decode(Int.self, forKey: .segmentTotal)
        segmentDone = try container.decode(Int.self, forKey: .segmentDone)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        request = try container.decodeIfPresent(DownloadRequest.self, forKey: .request)
        bytesPerSecond = try container.decodeIfPresent(Double.self, forKey: .bytesPerSecond) ?? 0
        playbackSeconds = try container.decodeIfPresent(Double.self, forKey: .playbackSeconds) ?? 0
        manuallyAdded = try container.decodeIfPresent(Bool.self, forKey: .manuallyAdded) ?? false
        watched = try container.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        savedQuality = try container.decodeIfPresent(SavedQuality.self, forKey: .savedQuality)
        queuedAt = try container.decodeIfPresent(Date.self, forKey: .queuedAt)
        isStream = try container.decodeIfPresent(Bool.self, forKey: .isStream) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(permalink, forKey: .permalink)
        try container.encode(title, forKey: .title)
        try container.encode(watchURL, forKey: .watchURL)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encodeIfPresent(published, forKey: .published)
        try container.encodeIfPresent(duration, forKey: .duration)
        try container.encodeIfPresent(views, forKey: .views)
        try container.encodeIfPresent(channelName, forKey: .channelName)
        try container.encode(disposition, forKey: .disposition)
        try container.encode(status, forKey: .status)
        try container.encode(progress, forKey: .progress)
        try container.encode(bytesWritten, forKey: .bytesWritten)
        try container.encode(bytesExpected, forKey: .bytesExpected)
        try container.encodeIfPresent(relativePath, forKey: .relativePath)
        try container.encodeIfPresent(qualityLabel, forKey: .qualityLabel)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encode(attemptCount, forKey: .attemptCount)
        try container.encodeIfPresent(nextRetryAt, forKey: .nextRetryAt)
        try container.encode(segmentTotal, forKey: .segmentTotal)
        try container.encode(segmentDone, forKey: .segmentDone)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(request, forKey: .request)
        try container.encode(bytesPerSecond, forKey: .bytesPerSecond)
        try container.encode(playbackSeconds, forKey: .playbackSeconds)
        try container.encode(manuallyAdded, forKey: .manuallyAdded)
        try container.encode(watched, forKey: .watched)
        try container.encodeIfPresent(savedQuality, forKey: .savedQuality)
        try container.encodeIfPresent(queuedAt, forKey: .queuedAt)
        if isStream { try container.encode(isStream, forKey: .isStream) }
    }
}

enum FuentesFeed {
    /// Manual downloads stay on Downloads and Player. The Fuentes tab keeps feed items and manual items whose channel is Fuentes.
    static func shows(_ record: VideoRecord) -> Bool {
        guard record.manuallyAdded else { return true }
        let channel = (record.channelName ?? "").lowercased()
        if channel.contains("fuentes") { return true }
        return record.watchURL.lowercased().contains("nickjfuentes")
    }
}

struct LogEntry: Codable, Identifiable, Equatable {
    var id: String
    var date: Date
    var source: String
    var message: String
    var level: String
}

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case light, dark, oled
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .oled: return "OLED"
        }
    }
}

struct Settings: Codable, Equatable {
    var autoDownload: Bool = false
    /// Off unless the user turns it on. Missing keys stay off, including on upgrade.
    var autoDownloadVideos: Bool = false
    var autoDownloadStreams: Bool = false
    var wifiOnly: Bool = true
    var quality: Quality = .p720
    var saveToPhotos: Bool = false
    var notify: Bool = true
    var maxPages: Int = 2
    var backfillCount: Int = 0
    var dismissedIntro: Bool = false
    var verboseLog: Bool = false
    var checkIntervalMinutes: Int = 15
    var autoAudioOnly: Bool = false
    var autoNewerThan: Date? = nil
    var autoNewestCount: Int = 0
    var maxConcurrent: Int = 2
    var deleteWatched: Bool = false
    var deleteAfterDays: Int = 0
    var storageCapGB: Int = 0
    var notifyOnNew: Bool = true
    var backgroundAudio: Bool = true
    var autoPictureInPicture: Bool = true
    var skipSeconds: Int = 15
    var pauseOnDisconnect: Bool = true
    var resumeAfterInterruption: Bool = true
    var rememberPlayback: Bool = true
    var playbackSpeed: Double = 1
    var appearance: Appearance = .dark
    /// When true, completed checkmarks are hidden on every tab.
    var completedHidden: Bool = false
    var completedOnVideos: Bool = true
    var completedOnDownloads: Bool = true
    var completedOnPlayer: Bool = true

    enum CodingKeys: String, CodingKey {
        case autoDownload, autoDownloadVideos, autoDownloadStreams, wifiOnly, quality, saveToPhotos, notify, maxPages, backfillCount, dismissedIntro, verboseLog
        case checkIntervalMinutes, autoAudioOnly, autoNewerThan, autoNewestCount, maxConcurrent
        case deleteWatched, deleteAfterDays, storageCapGB, notifyOnNew
        case backgroundAudio, autoPictureInPicture, skipSeconds, pauseOnDisconnect
        case resumeAfterInterruption, rememberPlayback, playbackSpeed, appearance
        case completedHidden, completedOnVideos, completedOnDownloads, completedOnPlayer
    }

    func showsCompleted(on surface: CompletedSurface) -> Bool {
        if completedHidden { return false }
        switch surface {
        case .videos: return completedOnVideos
        case .downloads: return completedOnDownloads
        case .player: return completedOnPlayer
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        autoDownload = try container.decodeIfPresent(Bool.self, forKey: .autoDownload) ?? false
        autoDownloadVideos = try container.decodeIfPresent(Bool.self, forKey: .autoDownloadVideos) ?? false
        autoDownloadStreams = try container.decodeIfPresent(Bool.self, forKey: .autoDownloadStreams) ?? false
        wifiOnly = try container.decodeIfPresent(Bool.self, forKey: .wifiOnly) ?? true
        quality = try container.decodeIfPresent(Quality.self, forKey: .quality) ?? .p720
        saveToPhotos = try container.decodeIfPresent(Bool.self, forKey: .saveToPhotos) ?? false
        notify = try container.decodeIfPresent(Bool.self, forKey: .notify) ?? true
        maxPages = try container.decodeIfPresent(Int.self, forKey: .maxPages) ?? 2
        backfillCount = try container.decodeIfPresent(Int.self, forKey: .backfillCount) ?? 0
        dismissedIntro = try container.decodeIfPresent(Bool.self, forKey: .dismissedIntro) ?? false
        verboseLog = try container.decodeIfPresent(Bool.self, forKey: .verboseLog) ?? false
        checkIntervalMinutes = try container.decodeIfPresent(Int.self, forKey: .checkIntervalMinutes) ?? 15
        autoAudioOnly = try container.decodeIfPresent(Bool.self, forKey: .autoAudioOnly) ?? false
        autoNewerThan = try container.decodeIfPresent(Date.self, forKey: .autoNewerThan)
        autoNewestCount = try container.decodeIfPresent(Int.self, forKey: .autoNewestCount) ?? 0
        maxConcurrent = try container.decodeIfPresent(Int.self, forKey: .maxConcurrent) ?? 2
        deleteWatched = try container.decodeIfPresent(Bool.self, forKey: .deleteWatched) ?? false
        deleteAfterDays = try container.decodeIfPresent(Int.self, forKey: .deleteAfterDays) ?? 0
        storageCapGB = try container.decodeIfPresent(Int.self, forKey: .storageCapGB) ?? 0
        notifyOnNew = try container.decodeIfPresent(Bool.self, forKey: .notifyOnNew) ?? true
        backgroundAudio = try container.decodeIfPresent(Bool.self, forKey: .backgroundAudio) ?? true
        autoPictureInPicture = try container.decodeIfPresent(Bool.self, forKey: .autoPictureInPicture) ?? true
        let storedSkip = try container.decodeIfPresent(Int.self, forKey: .skipSeconds) ?? 15
        skipSeconds = [10, 15, 30].contains(storedSkip) ? storedSkip : 15
        pauseOnDisconnect = try container.decodeIfPresent(Bool.self, forKey: .pauseOnDisconnect) ?? true
        resumeAfterInterruption = try container.decodeIfPresent(Bool.self, forKey: .resumeAfterInterruption) ?? true
        rememberPlayback = try container.decodeIfPresent(Bool.self, forKey: .rememberPlayback) ?? true
        let storedSpeed = try container.decodeIfPresent(Double.self, forKey: .playbackSpeed) ?? 1
        playbackSpeed = [1, 1.25, 1.5, 2].contains(storedSpeed) ? storedSpeed : 1
        if let stored = try? container.decode(Appearance.self, forKey: .appearance) {
            appearance = stored
        } else {
            appearance = .dark
        }
        completedHidden = try container.decodeIfPresent(Bool.self, forKey: .completedHidden) ?? false
        completedOnVideos = try container.decodeIfPresent(Bool.self, forKey: .completedOnVideos) ?? true
        completedOnDownloads = try container.decodeIfPresent(Bool.self, forKey: .completedOnDownloads) ?? true
        completedOnPlayer = try container.decodeIfPresent(Bool.self, forKey: .completedOnPlayer) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(autoDownload, forKey: .autoDownload)
        try container.encode(autoDownloadVideos, forKey: .autoDownloadVideos)
        try container.encode(autoDownloadStreams, forKey: .autoDownloadStreams)
        try container.encode(wifiOnly, forKey: .wifiOnly)
        try container.encode(quality, forKey: .quality)
        try container.encode(saveToPhotos, forKey: .saveToPhotos)
        try container.encode(notify, forKey: .notify)
        try container.encode(maxPages, forKey: .maxPages)
        try container.encode(backfillCount, forKey: .backfillCount)
        try container.encode(dismissedIntro, forKey: .dismissedIntro)
        try container.encode(verboseLog, forKey: .verboseLog)
        try container.encode(checkIntervalMinutes, forKey: .checkIntervalMinutes)
        try container.encode(autoAudioOnly, forKey: .autoAudioOnly)
        try container.encodeIfPresent(autoNewerThan, forKey: .autoNewerThan)
        try container.encode(autoNewestCount, forKey: .autoNewestCount)
        try container.encode(maxConcurrent, forKey: .maxConcurrent)
        try container.encode(deleteWatched, forKey: .deleteWatched)
        try container.encode(deleteAfterDays, forKey: .deleteAfterDays)
        try container.encode(storageCapGB, forKey: .storageCapGB)
        try container.encode(notifyOnNew, forKey: .notifyOnNew)
        try container.encode(backgroundAudio, forKey: .backgroundAudio)
        try container.encode(autoPictureInPicture, forKey: .autoPictureInPicture)
        try container.encode(skipSeconds, forKey: .skipSeconds)
        try container.encode(pauseOnDisconnect, forKey: .pauseOnDisconnect)
        try container.encode(resumeAfterInterruption, forKey: .resumeAfterInterruption)
        try container.encode(rememberPlayback, forKey: .rememberPlayback)
        try container.encode(playbackSpeed, forKey: .playbackSpeed)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(completedHidden, forKey: .completedHidden)
        try container.encode(completedOnVideos, forKey: .completedOnVideos)
        try container.encode(completedOnDownloads, forKey: .completedOnDownloads)
        try container.encode(completedOnPlayer, forKey: .completedOnPlayer)
    }
}

enum CompletedSurface {
    case videos, downloads, player
}

struct LibraryState: Codable, Equatable {
    var videos: [String: VideoRecord] = [:]
    var settings: Settings = Settings()
    var watermark: Date?
    var baselineReady: Bool = false
    var lastSync: Date?
    var lastError: String?
    var log: [LogEntry] = []
    var ignoredIDs: [String] = []
    /// Ids ever seen, including ones the user hid. Stops a restore or a later
    /// page scan from treating the back catalog as brand new.
    var knownIDs: [String] = []

    enum CodingKeys: String, CodingKey {
        case videos, settings, watermark, baselineReady, lastSync, lastError, log, ignoredIDs, knownIDs
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        videos = try container.decodeIfPresent([String: VideoRecord].self, forKey: .videos) ?? [:]
        settings = try container.decodeIfPresent(Settings.self, forKey: .settings) ?? Settings()
        watermark = try container.decodeIfPresent(Date.self, forKey: .watermark)
        baselineReady = try container.decodeIfPresent(Bool.self, forKey: .baselineReady) ?? false
        lastSync = try container.decodeIfPresent(Date.self, forKey: .lastSync)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        log = try container.decodeIfPresent([LogEntry].self, forKey: .log) ?? []
        ignoredIDs = try container.decodeIfPresent([String].self, forKey: .ignoredIDs) ?? []
        knownIDs = try container.decodeIfPresent([String].self, forKey: .knownIDs) ?? []
        if baselineReady && knownIDs.isEmpty {
            knownIDs = Array(videos.keys)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(videos, forKey: .videos)
        try container.encode(settings, forKey: .settings)
        try container.encodeIfPresent(watermark, forKey: .watermark)
        try container.encode(baselineReady, forKey: .baselineReady)
        try container.encodeIfPresent(lastSync, forKey: .lastSync)
        try container.encodeIfPresent(lastError, forKey: .lastError)
        try container.encode(log, forKey: .log)
        try container.encode(ignoredIDs, forKey: .ignoredIDs)
        try container.encode(knownIDs, forKey: .knownIDs)
    }
}

final class LibraryStore {
    static let shared = LibraryStore()
    private let lock = NSLock()
    private var state = LibraryState()
    var onChange: (() -> Void)?
    let supportURL: URL
    let documentsURL: URL

    private init() {
        let fileManager = FileManager.default
        supportURL = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FuentesArchive", isDirectory: true)
        documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fileManager.createDirectory(at: supportURL, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: documentsURL.appendingPathComponent("Videos", isDirectory: true), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: libraryURL),
           let decoded = try? JSONDecoder.archive.decode(LibraryState.self, from: data) {
            state = decoded
            if state.baselineReady && state.knownIDs.isEmpty && !state.videos.isEmpty {
                state.knownIDs = Array(state.videos.keys)
                if let encoded = try? JSONEncoder.archive.encode(state) {
                    try? encoded.write(to: libraryURL, options: .atomic)
                }
            }
        }
    }

    var libraryURL: URL { supportURL.appendingPathComponent("library.json") }
    func partialURL(_ id: String) -> URL { supportURL.appendingPathComponent("Partial", isDirectory: true).appendingPathComponent(id, isDirectory: true) }
    func fileURL(relativePath: String) -> URL { documentsURL.appendingPathComponent(relativePath) }

    func snapshot() -> LibraryState {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func update(_ body: (inout LibraryState) -> Void) {
        lock.lock()
        body(&state)
        if state.log.count > 200 {
            state.log.removeFirst(state.log.count - 200)
        }
        let data: Data?
        do {
            data = try JSONEncoder.archive.encode(state)
        } catch {
            data = nil
            DebugLog.event("library encode failed \(error.localizedDescription)")
        }
        lock.unlock()
        if let data {
            let temporary = libraryURL.appendingPathExtension("tmp")
            do {
                try data.write(to: temporary, options: .atomic)
                if FileManager.default.fileExists(atPath: libraryURL.path) {
                    _ = try FileManager.default.replaceItemAt(libraryURL, withItemAt: temporary)
                } else {
                    try FileManager.default.moveItem(at: temporary, to: libraryURL)
                }
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                DebugLog.event("library save failed \(error.localizedDescription)")
            }
        }
        let callback = onChange
        if Thread.isMainThread {
            callback?()
        } else {
            DispatchQueue.main.async { callback?() }
        }
    }
}

extension JSONEncoder {
    static var archive: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var archive: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

enum Paths {
    static var documents: URL { LibraryStore.shared.documentsURL }
    static var videosDirectory: URL { documents.appendingPathComponent("Videos", isDirectory: true) }
    static func videoFile(title: String, id: String, ext: String) -> URL {
        videosDirectory.appendingPathComponent(FileNames.safe(title: title, id: id, ext: ext))
    }
}

struct DiskFootprint: Equatable {
    var app: Int64
    var downloads: Int64
    var capacity: Int64
}

enum ArchiveTransfer {
    static let schema = 1

    struct Payload: Codable, Equatable {
        var schema: Int
        var exportedAt: Date
        var settings: Settings
        var lastSync: Date?
        var watermark: Date?
        var baselineReady: Bool
        var knownIDs: [String]
        var ignoredIDs: [String]
        var log: [LogEntry]
        var videos: [VideoRecord]
    }

    enum TransferError: LocalizedError {
        case schema(Int)
        case unreadable
        var errorDescription: String? {
            switch self {
            case let .schema(found):
                return "This backup uses schema \(found). This app reads schema \(ArchiveTransfer.schema)."
            case .unreadable:
                return "That file is not a Fuentes Archive backup."
            }
        }
    }

    static func exportData(_ state: LibraryState) throws -> Data {
        let payload = Payload(
            schema: schema,
            exportedAt: Date(),
            settings: state.settings,
            lastSync: state.lastSync,
            watermark: state.watermark,
            baselineReady: state.baselineReady,
            knownIDs: state.knownIDs,
            ignoredIDs: state.ignoredIDs,
            log: state.log,
            videos: Array(state.videos.values)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(payload)
    }

    static func parse(_ data: Data) throws -> Payload {
        struct Header: Decodable { var schema: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let header = try? decoder.decode(Header.self, from: data) else { throw TransferError.unreadable }
        guard header.schema == schema else { throw TransferError.schema(header.schema) }
        guard let payload = try? decoder.decode(Payload.self, from: data) else { throw TransferError.unreadable }
        return payload
    }

    /// Import never treats a backup as a live transfer. A missing file drops the saved path.
    static func imported(_ video: VideoRecord, fileOnDisk: Bool, partialOnDisk: Bool) -> VideoRecord {
        var copy = video
        if copy.relativePath != nil && !fileOnDisk {
            copy.relativePath = nil
            if copy.status == .downloaded { copy.status = .catalogued }
        }
        switch copy.status {
        case .downloading, .queued, .waitingForWiFi, .paused:
            copy.bytesPerSecond = 0
            if copy.relativePath != nil && fileOnDisk {
                copy.status = .downloaded
                copy.progress = 1
            } else if partialOnDisk {
                copy.status = .paused
            } else {
                copy.status = .catalogued
                copy.progress = 0
                copy.bytesWritten = 0
            }
        default:
            break
        }
        let saved = copy.status == .downloaded && fileOnDisk
        let transferring = partialOnDisk && [.downloading, .queued, .paused, .waitingForWiFi].contains(copy.status)
        if !saved && !transferring {
            copy.qualityLabel = nil
            copy.bytesExpected = 0
            if !fileOnDisk {
                copy.relativePath = nil
                if copy.status == .downloaded {
                    copy.status = .catalogued
                    copy.progress = 0
                    copy.bytesWritten = 0
                }
            }
        }
        return copy
    }
}

enum LibraryEdit {
    static func update(_ videos: inout [String: VideoRecord], _ id: String, _ body: (inout VideoRecord) -> Void) {
        guard var record = videos[id] else { return }
        body(&record)
        videos[id] = record
    }
}

enum WatchMark {
    static let window: Double = 120

    /// True once playback finishes, or the playhead is inside the last two minutes.
    static func reached(seconds: Double, itemDuration: Double, catalogDuration: Double?, finished: Bool) -> Bool {
        if finished { return true }
        guard seconds.isFinite, seconds > 0 else { return false }
        if itemDuration.isFinite, itemDuration > 0, itemDuration - seconds <= window { return true }
        if let catalogDuration, catalogDuration.isFinite, catalogDuration > 0, catalogDuration - seconds <= window { return true }
        return false
    }
}

enum QualityLabel {
    static func display(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if trimmed.lowercased().contains("audio") { return "Audio" }
        guard let range = trimmed.range(of: #"[1-9]\d*p"#, options: .regularExpression) else { return nil }
        return String(trimmed[range])
    }
}

enum DiskUsage {
    static func current() -> DiskFootprint {
        let files = FileManager.default
        let bundle = treeBytes(Bundle.main.bundleURL)
        let library = files.urls(for: .libraryDirectory, in: .userDomainMask).first
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask).first
        let partials = LibraryStore.shared.supportURL.appendingPathComponent("Partial", isDirectory: true)
        var skip = [partials.standardizedFileURL.path]
        if let cachesPath = caches?.standardizedFileURL.path { skip.append(cachesPath) }
        let libraryBytes = library.map { treeBytes($0, skipping: skip) } ?? 0
        let cacheBytes = caches.map { treeBytes($0) } ?? 0
        let temporary = treeBytes(files.temporaryDirectory)
        return DiskFootprint(
            app: bundle + libraryBytes + cacheBytes + temporary,
            downloads: treeBytes(Paths.videosDirectory) + treeBytes(partials),
            capacity: volumeCapacity()
        )
    }

    static func treeBytes(_ root: URL, skipping prefixes: [String] = []) -> Int64 {
        let path = root.standardizedFileURL.path
        if prefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return 0 }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return 0 }
        if !isDirectory.boolValue { return fileBytes(root) }
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        ) else { return 0 }
        return children.reduce(Int64(0)) { $0 + treeBytes($1, skipping: prefixes) }
    }

    static func fileBytes(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
        if values?.isDirectory == true { return 0 }
        if let allocated = values?.totalFileAllocatedSize { return Int64(allocated) }
        if let allocated = values?.fileAllocatedSize { return Int64(allocated) }
        return Int64(values?.fileSize ?? 0)
    }

    private static func volumeCapacity() -> Int64 {
        let values = try? Paths.documents.resourceValues(forKeys: [.volumeTotalCapacityKey])
        return Int64(values?.volumeTotalCapacity ?? 0)
    }
}
