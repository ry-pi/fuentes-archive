import AVFoundation
import Foundation
import Network
import UserNotifications

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var snapshot = LibraryState()
    @Published private(set) var syncing = false
    @Published private(set) var onWiFi = false
    @Published var sort: LibrarySort = .newest
    @Published var filter: LibraryFilter = .all
    @Published var search = ""
    @Published var section: ArchiveSection = .videos
    @Published var pendingVideoID: String?
    @Published var pendingPlayID: String?

    func open(_ url: URL) {
        guard url.scheme == "fuentesarchive" else { return }
        let host = url.host ?? ""
        if host == "downloads" {
            section = .downloads
            return
        }
        if host == "player" {
            section = .player
            return
        }
        if host == "video" {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !id.isEmpty else { section = .videos; return }
            if snapshot.videos[id]?.status == .downloaded {
                section = .player
                pendingPlayID = id
            } else {
                section = .videos
                pendingVideoID = id
            }
            return
        }
        section = .videos
    }

    private let client = RumbleClient()
    private let monitor = NWPathMonitor()
    private var activeSync: Task<Void, Never>?
    private var lastProgressWrite: [String: Date] = [:]
    private var lastDebugSample: [String: Date] = [:]
    private var pathReady = false
    private var retryWork: DispatchWorkItem?

    private init() {
        snapshot = LibraryStore.shared.snapshot()
        LibraryStore.shared.onChange = { [weak self] in
            let apply = {
                MainActor.assumeIsolated {
                    self?.snapshot = LibraryStore.shared.snapshot()
                    WidgetBridge.shared.syncActivity(force: false)
                }
            }
            if Thread.isMainThread {
                apply()
            } else {
                DispatchQueue.main.async(execute: apply)
            }
        }
        DownloadManager.shared.onEvent = { [weak self] id, event in
            let work = {
                MainActor.assumeIsolated {
                    _ = self?.handle(id, event)
                }
            }
            DispatchQueue.main.async(execute: work)
        }
        DownloadManager.shared.reconnect()
        WidgetBridge.shared.refreshSnapshot(force: true)
        WidgetBridge.shared.syncActivity(force: true)
        monitor.pathUpdateHandler = { [weak self] path in
            let unmetered = path.status == .satisfied && !path.isExpensive && !path.isConstrained
            Task { @MainActor in
                guard let self else { return }
                let first = !self.pathReady
                self.pathReady = true
                self.onWiFi = unmetered
                if first {
                    self.resumeInterrupted()
                } else if self.snapshot.settings.wifiOnly && !unmetered {
                    self.pauseForNetwork()
                } else {
                    self.pump()
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "archive.network"))
        scheduleRetries()
        backfillSavedQuality()
        backfillQueueOrder()
    }

    /// Freezes the Downloads order for rows that were already active before queuedAt existed.
    private func backfillQueueOrder() {
        let active: Set<DownloadStatus> = [.downloading, .queued, .paused, .waitingForWiFi, .failed]
        let missing = snapshot.videos.values.contains { $0.queuedAt == nil && active.contains($0.status) }
        guard missing else { return }
        LibraryStore.shared.update { state in
            for id in state.videos.keys {
                guard var record = state.videos[id], record.queuedAt == nil, active.contains(record.status) else { continue }
                record.queuedAt = record.updatedAt
                state.videos[id] = record
            }
        }
    }

    var settings: Settings { snapshot.settings }

    func videos() -> [VideoRecord] {
        let ignored = Set(snapshot.ignoredIDs)
        var items = snapshot.videos.values.filter { !ignored.contains($0.id) && FuentesFeed.shows($0) }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            items = items.filter {
                $0.title.lowercased().contains(query) || $0.permalink.lowercased().contains(query)
            }
        }
        switch filter {
        case .all: break
        case .videos: items = items.filter { !$0.isStream }
        case .streams: items = items.filter(\.isStream)
        case .saved: items = items.filter { $0.status == .downloaded }
        case .unsaved: items = items.filter { $0.status != .downloaded }
        case .failed: items = items.filter { $0.status == .failed }
        }
        return LibrarySort.ordered(items, sort)
    }

    func video(_ id: String) -> VideoRecord? { snapshot.videos[id] }

    func reconcileMissingFiles() {
        let active: Set<DownloadStatus> = [.downloading, .queued, .paused, .waitingForWiFi]
        let stale = snapshot.videos.values.filter { record in
            if active.contains(record.status) { return false }
            let fileOK = record.fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            if fileOK && record.status == .downloaded { return false }
            return record.status == .downloaded || record.qualityLabel != nil || record.relativePath != nil
        }
        guard !stale.isEmpty else { return }
        LibraryStore.shared.update { state in
            for record in stale {
                LibraryEdit.update(&state.videos, record.id) { item in
                    item.qualityLabel = nil
                    item.relativePath = nil
                    item.bytesExpected = 0
                    item.bytesWritten = 0
                    item.progress = 0
                    if item.status == .downloaded { item.status = .catalogued }
                }
            }
        }
        WidgetBridge.shared.refreshSnapshot(force: true)
    }

    /// Fills saved quality for files downloaded before the field existed. Does not block launch.
    private func backfillSavedQuality() {
        let pending = snapshot.videos.values.filter { $0.status == .downloaded && $0.savedQuality == nil && $0.relativePath != nil }
        guard !pending.isEmpty else { return }
        Task { @MainActor in
            for record in pending {
                guard let current = LibraryStore.shared.snapshot().videos[record.id],
                      current.savedQuality == nil,
                      current.status == .downloaded,
                      let url = current.fileURL else { continue }
                let measured = await Self.videoHeight(url)
                let bytes = DiskUsage.fileBytes(url)
                LibraryStore.shared.update { state in
                    guard var item = state.videos[record.id], item.savedQuality == nil, item.status == .downloaded else { return }
                    var saved = SavedQuality.captured(record: item, fileBytes: bytes > 0 ? bytes : item.bytesWritten, qualityText: item.qualityLabel ?? "")
                    if saved.height == nil, let measured, measured > 0 {
                        saved.height = measured
                        saved.label = "\(measured)p"
                        if item.qualityLabel == nil { item.qualityLabel = saved.label }
                    }
                    item.savedQuality = saved
                    state.videos[record.id] = item
                }
            }
        }
    }

    private static func videoHeight(_ url: URL) async -> Int? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize) else { return nil }
        let height = Int(min(abs(size.width), abs(size.height)).rounded())
        return height > 0 ? height : nil
    }

    func syncIfStale() {
        reconcileMissingFiles()
        let last = snapshot.lastSync ?? .distantPast
        let minutes = max(15, snapshot.settings.checkIntervalMinutes)
        if Date().timeIntervalSince(last) < TimeInterval(minutes * 60), snapshot.baselineReady { return }
        sync(trigger: "launch")
    }

    func sync(trigger: String) {
        guard activeSync == nil, !syncing else { return }
        activeSync = Task { [weak self] in
            await self?.performSync(trigger: trigger)
            await MainActor.run { self?.activeSync = nil }
        }
    }

    func syncAndWait(trigger: String) async {
        if syncing || activeSync != nil {
            if let activeSync { await activeSync.value }
            return
        }
        await performSync(trigger: trigger)
    }

    func download(_ id: String, resetAttempts: Bool = false, automatic: Bool = false) {
        guard let record = snapshot.videos[id] else { return }
        guard record.disposition == .downloadable else { return }
        let audioOnly = automatic && snapshot.settings.autoAudioOnly
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            if resetAttempts { record.attemptCount = 0 }
            record.errorMessage = nil
            if audioOnly {
                record.request = DownloadRequest(url: "", kind: "audio", height: 0, audioOnly: true, container: "m4a", bytes: 0, label: "Audio only")
            } else {
                record.request = nil
            }
            record.status = .queued
            record.queuedAt = Date()
            record.updatedAt = Date()
            state.videos[id] = record
        }
        pump()
    }

    func download(_ id: String, choice: DownloadChoice) {
        guard let record = snapshot.videos[id], record.disposition == .downloadable else { return }
        DownloadManager.shared.cancel(videoID: id)
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.request = DownloadRequest(
                url: choice.url,
                kind: choice.kind,
                height: choice.height,
                audioOnly: choice.audioOnly,
                container: choice.container,
                bytes: choice.bytes,
                label: choice.title + " · " + choice.detail,
                bitrate: choice.bitrate > 0 ? choice.bitrate : nil
            )
            record.qualityLabel = record.request?.label
            record.bytesExpected = choice.bytes
            record.errorMessage = nil
            record.attemptCount = 0
            record.progress = 0
            record.bytesWritten = 0
            record.segmentDone = 0
            record.segmentTotal = 0
            record.status = .queued
            record.queuedAt = Date()
            record.updatedAt = Date()
            state.videos[id] = record
        }
        pump()
    }

    var activeDownloadCount: Int {
        snapshot.videos.values.filter { $0.status == .downloading || $0.status == .queued }.count
    }

    func playable() -> [VideoRecord] {
        snapshot.videos.values.filter { record in
            guard record.status == .downloaded, let url = record.fileURL else { return false }
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 0
        }.sorted { left, right in
            (left.published ?? left.updatedAt) > (right.published ?? right.updatedAt)
        }
    }

    func setCompleted(_ id: String, _ completed: Bool) {
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.watched = completed
            record.updatedAt = Date()
            state.videos[id] = record
        }
    }

    func resetProgress(_ id: String) {
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.playbackSeconds = 0
            record.updatedAt = Date()
            state.videos[id] = record
        }
    }

    func rememberPlayback(_ id: String, seconds: Double, duration: Double = 0, finished: Bool = false) {
        var shouldDelete = false
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            if state.settings.rememberPlayback {
                record.playbackSeconds = seconds
            }
            if WatchMark.reached(seconds: seconds, itemDuration: duration, catalogDuration: record.duration, finished: finished) {
                record.watched = true
            }
            let playbackDuration = duration > 0 ? duration : (record.duration ?? 0)
            shouldDelete = state.settings.deleteWatched && !record.manuallyAdded && playbackDuration > 30 && seconds >= playbackDuration * 0.9
            state.videos[id] = record
        }
        if shouldDelete { deleteFile(id) }
    }

    func queuePosition(_ id: String) -> Int? {
        let queued = downloadRows().filter { $0.status == .queued }
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return nil }
        return index + 1
    }

    func downloadRows() -> [VideoRecord] {
        let order: [DownloadStatus] = [.downloading, .queued, .paused, .waitingForWiFi, .failed, .downloaded]
        return snapshot.videos.values.filter { order.contains($0.status) }.sorted { left, right in
            let leftIndex = order.firstIndex(of: left.status) ?? 0
            let rightIndex = order.firstIndex(of: right.status) ?? 0
            if leftIndex != rightIndex { return leftIndex < rightIndex }
            let leftQueued = left.queuedAt ?? .distantPast
            let rightQueued = right.queuedAt ?? .distantPast
            if leftQueued != rightQueued { return leftQueued < rightQueued }
            return left.id < right.id
        }
    }

    func pauseDownload(_ id: String) {
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            guard record.status == .downloading || record.status == .queued || record.status == .waitingForWiFi else { return }
            record.status = .paused
            record.bytesPerSecond = 0
            record.errorMessage = nil
            record.updatedAt = Date()
            state.videos[id] = record
        }
        DownloadManager.shared.pause(videoID: id, user: true)
    }

    func resumeDownload(_ id: String) {
        guard let record = snapshot.videos[id] else { return }
        guard record.status == .paused || record.status == .waitingForWiFi || record.status == .failed else { return }
        if settings.wifiOnly && pathReady && !onWiFi {
            LibraryStore.shared.update { state in
                guard var record = state.videos[id] else { return }
                record.status = .waitingForWiFi
                record.errorMessage = "Waiting for Wi-Fi."
                record.updatedAt = Date()
                state.videos[id] = record
            }
            return
        }
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.status = .downloading
            record.errorMessage = nil
            record.updatedAt = Date()
            state.videos[id] = record
        }
        let resumed = DownloadManager.shared.resume(videoID: id, allowCellular: !settings.wifiOnly)
        if !resumed {
            LibraryStore.shared.update { state in
                guard var record = state.videos[id] else { return }
                record.status = .queued
                state.videos[id] = record
            }
            start(id)
        }
    }

    func offers(for video: VideoRecord) async throws -> [DownloadChoice] {
        guard let watch = URL(string: video.watchURL) else { throw RumbleError.noStream }
        let variants = try await client.variants(for: watch)
        var choices = DownloadOffers.build(variants: variants, duration: video.duration)
        for index in choices.indices where choices[index].estimated && DownloadOffers.isDirectFile(choices[index].url) {
            let choice = choices[index]
            guard let url = URL(string: choice.url) else { continue }
            if let length = await client.contentLength(url) {
                choices[index] = DownloadOffers.applyingPlaylistBytes(choice, playlistBytes: length)
            }
        }
        let summary = choices.map { item in
            let mark = item.estimated ? "~" : ""
            return "\(item.title) \(item.detail) \(item.kind) \(mark)\(item.bytes)"
        }.joined(separator: "; ")
        DebugLog.event("formats \(video.id) \(summary)")
        return choices
    }

    func pauseAll() {
        for record in snapshot.videos.values where record.status == .downloading || record.status == .queued {
            pauseDownload(record.id)
        }
    }

    func resumeAll() {
        let ids = snapshot.videos.values.filter { $0.status == .paused || $0.status == .waitingForWiFi }.map(\.id)
        for id in ids { resumeDownload(id) }
    }

    func stopDownload(_ id: String) {
        let saved = snapshot.videos[id]?.relativePath
        DownloadManager.shared.cancel(videoID: id)
        try? FileManager.default.removeItem(at: LibraryStore.shared.partialURL(id))
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.progress = saved == nil ? 0 : 1
            record.bytesWritten = 0
            record.bytesPerSecond = 0
            record.segmentDone = 0
            record.segmentTotal = 0
            record.errorMessage = nil
            record.status = saved == nil ? .catalogued : .downloaded
            record.updatedAt = Date()
            state.videos[id] = record
        }
        noteContinued()
        WidgetBridge.shared.refreshSnapshot(force: true)
        WidgetBridge.shared.syncActivity(force: true)
    }

    func downloadNewest(_ count: Int, automatic: Bool = false) {
        let ignored = Set(snapshot.ignoredIDs)
        var records = snapshot.videos.values.filter {
            !ignored.contains($0.id) && $0.disposition == .downloadable && $0.status != .downloaded && $0.status != .downloading && FuentesFeed.shows($0)
        }
        if automatic {
            records = records.filter { record in
                record.isStream ? snapshot.settings.autoDownloadStreams : snapshot.settings.autoDownloadVideos
            }
        }
        if automatic, let cutoff = snapshot.settings.autoNewerThan {
            records = records.filter { ($0.published ?? .distantPast) >= cutoff }
        }
        let ids = records
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
            .prefix(count)
            .map(\.id)
        ids.forEach { download($0, resetAttempts: true, automatic: automatic) }
        log(source: automatic ? "auto" : "manual", message: "Queued \(ids.count) videos from the catalog.", level: "info")
    }

    func deleteFile(_ id: String) {
        guard let record = snapshot.videos[id] else { return }
        DownloadManager.shared.cancel(videoID: id)
        if let path = record.relativePath {
            try? FileManager.default.removeItem(at: LibraryStore.shared.fileURL(relativePath: path))
        }
        try? FileManager.default.removeItem(at: LibraryStore.shared.partialURL(id))
        LibraryStore.shared.update { state in
            LibraryEdit.update(&state.videos, id) { record in
                record.status = .catalogued
                record.relativePath = nil
                record.progress = 0
                record.bytesWritten = 0
                record.segmentDone = 0
                record.segmentTotal = 0
                record.errorMessage = nil
                record.updatedAt = Date()
            }
        }
        noteContinued()
        WidgetBridge.shared.refreshSnapshot(force: true)
        WidgetBridge.shared.syncActivity(force: true)
    }

    func hide(_ id: String) {
        deleteFile(id)
        LibraryStore.shared.update { state in
            if !state.ignoredIDs.contains(id) { state.ignoredIDs.append(id) }
            state.videos[id] = nil
        }
        WidgetBridge.shared.refreshSnapshot(force: true)
    }

    func restoreHidden() {
        LibraryStore.shared.update { $0.ignoredIDs = [] }
        sync(trigger: "restore")
    }

    func deleteAllFiles() {
        for id in snapshot.videos.keys { deleteFile(id) }
    }

    func exportData() -> Data {
        (try? ArchiveTransfer.exportData(snapshot)) ?? Data()
    }

    func importArchive(_ payload: ArchiveTransfer.Payload, replace: Bool) {
        LibraryStore.shared.update { state in
            state.settings = payload.settings
            state.lastSync = payload.lastSync
            state.watermark = payload.watermark
            state.baselineReady = payload.baselineReady
            state.ignoredIDs = payload.ignoredIDs
            if replace {
                state.log = payload.log
                state.knownIDs = payload.knownIDs
                var videos: [String: VideoRecord] = [:]
                for video in payload.videos {
                    videos[video.id] = Self.prepared(video)
                }
                state.videos = videos
            } else {
                for id in payload.knownIDs where !state.knownIDs.contains(id) {
                    state.knownIDs.append(id)
                }
                for video in payload.videos {
                    if var existing = state.videos[video.id] {
                        existing = Self.prepared(existing)
                        existing.playbackSeconds = max(existing.playbackSeconds, video.playbackSeconds)
                        existing.watched = existing.watched || video.watched
                        existing.title = video.title
                        existing.published = video.published ?? existing.published
                        if existing.savedQuality == nil { existing.savedQuality = video.savedQuality }
                        state.videos[video.id] = existing
                    } else {
                        state.videos[video.id] = Self.prepared(video)
                    }
                }
            }
        }
        BackgroundScheduler.scheduleAll()
        WidgetBridge.shared.refreshSnapshot(force: true)
        WidgetBridge.shared.syncActivity(force: true)
        restoreMissingDownloads(from: payload)
    }

    func missingRedownloadCount(_ payload: ArchiveTransfer.Payload, replace: Bool) -> Int {
        payload.videos.filter { video in
            let recorded = video.status == .downloaded || video.savedQuality != nil
            guard recorded, video.disposition == .downloadable else { return false }
            if !replace, let current = snapshot.videos[video.id], let url = current.fileURL, FileManager.default.fileExists(atPath: url.path) {
                return false
            }
            if replace, let path = video.relativePath, FileManager.default.fileExists(atPath: LibraryStore.shared.fileURL(relativePath: path).path) {
                return false
            }
            return true
        }.count
    }

    /// Re-queues videos the backup recorded as downloaded when the file is not on this phone.
    private func restoreMissingDownloads(from payload: ArchiveTransfer.Payload) {
        let missing = payload.videos.filter { video in
            let recorded = video.status == .downloaded || video.savedQuality != nil
            guard recorded, video.disposition == .downloadable else { return false }
            guard let current = snapshot.videos[video.id] else { return false }
            if let url = current.fileURL, FileManager.default.fileExists(atPath: url.path) { return false }
            return current.status != .downloading && current.status != .queued
        }
        guard !missing.isEmpty else { return }
        let stamp = Date()
        LibraryStore.shared.update { state in
            for (index, video) in missing.enumerated() {
                guard var record = state.videos[video.id] else { continue }
                record.savedQuality = video.savedQuality ?? record.savedQuality
                if record.id.hasPrefix("yt-") {
                    record.request = nil
                } else if let height = video.savedQuality?.height, height > 0 {
                    record.request = DownloadRequest(url: "", kind: "mp4", height: height, audioOnly: video.savedQuality?.label == "Audio", container: video.savedQuality?.container ?? "mp4", bytes: 0, label: video.savedQuality?.label ?? "\(height)p")
                } else {
                    record.request = nil
                }
                record.status = .queued
                record.errorMessage = nil
                record.queuedAt = stamp.addingTimeInterval(Double(index) * 0.001)
                record.updatedAt = stamp
                state.videos[video.id] = record
            }
        }
        pump()
        log(source: "import", message: "Queued \(missing.count) missing downloads from the backup.", level: "info")
    }

    private static func prepared(_ video: VideoRecord) -> VideoRecord {
        let fileOnDisk = video.relativePath.map {
            FileManager.default.fileExists(atPath: LibraryStore.shared.fileURL(relativePath: $0).path)
        } ?? false
        let partialOnDisk = FileManager.default.fileExists(atPath: LibraryStore.shared.partialURL(video.id).path)
        return ArchiveTransfer.imported(video, fileOnDisk: fileOnDisk, partialOnDisk: partialOnDisk)
    }

    func updateSettings(_ body: (inout Settings) -> Void) {
        LibraryStore.shared.update { body(&$0.settings) }
        NowPlayingController.shared.applySkip(snapshot.settings.skipSeconds)
        BackgroundScheduler.scheduleAll()
        if snapshot.settings.wifiOnly && pathReady && !onWiFi {
            pauseForNetwork()
        } else {
            pump()
        }
        enforceRetention()
    }

    func dismissIntro() {
        updateSettings { $0.dismissedIntro = true }
    }

    func exportFeed() -> URL? {
        let items = videos().map(listed)
        let xml = FeedBuilder.rss(items: items, generatedAt: ISO8601DateFormatter().string(from: Date()))
        let url = Paths.documents.appendingPathComponent("nickjfuentes-videos.xml")
        do {
            try xml.data(using: .utf8)?.write(to: url, options: .atomic)
            log(source: "rss", message: "Wrote a local Videos-tab feed to Files.", level: "info")
            return url
        } catch {
            log(source: "rss", message: error.localizedDescription, level: "error")
            return nil
        }
    }

    func clearLog() {
        LibraryStore.shared.update { $0.log = [] }
    }

    func storageBytes() -> Int64 {
        snapshot.videos.values.reduce(0) { total, record in
            guard let path = record.relativePath else { return total }
            let url = LibraryStore.shared.fileURL(relativePath: path)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    func performSync(trigger: String) async {
        syncing = true
        defer { syncing = false }
        log(source: trigger, message: "Looking for new videos on the Videos tab.", level: "info")
        let baseline = !snapshot.baselineReady
        DebugLog.event("sync \(trigger) start baseline=\(baseline)")
        var pageURL = Channel.videosPage
        var maxPublished: Date?
        let pageLimit = min(10, max(1, snapshot.settings.maxPages))
        var known = Set(snapshot.knownIDs)
        do {
            var pages: [[ListedVideo]] = []
            while pages.count < pageLimit {
                if Task.isCancelled { return }
                let html = try await client.fetchListing(pageURL)
                let page = ListingParser.parse(html: html, pageURL: pageURL)
                if page.challenged { throw RumbleError.cloudflare }
                if page.items.isEmpty { break }
                pages.append(page.items)
                let seen = known.union(pages.dropLast().flatMap { $0.map(\.id) })
                if page.items.allSatisfy({ seen.contains($0.id) }) { break }
                guard let next = page.nextURL else { break }
                pageURL = next
            }
            for item in pages.flatMap({ $0 }) {
                if ArchiveMatch.existingID(in: snapshot.videos, id: item.id, permalink: item.permalink, watch: item.watch) != nil {
                    known.insert(item.id)
                }
            }
            let decision = AutoQueue.plan(
                pages: pages.map { $0.map { SyncVideo(id: $0.id, disposition: $0.disposition) } },
                known: known,
                baseline: baseline,
                autoOn: snapshot.settings.autoDownloadVideos,
                maxPages: pageLimit
            )
            let ignored = Set(snapshot.ignoredIDs)
            var automaticIDs: [String] = []
            for item in pages.flatMap({ $0 }) where !ignored.contains(item.id) {
                let previous = snapshot.videos[item.id]
                upsert(item)
                if item.disposition == .downloadable, let date = AutoQueue.parse(item.published ?? "") {
                    maxPublished = max(maxPublished ?? date, date)
                }
                if previous?.status == .waiting, item.disposition == .downloadable, !baseline, snapshot.settings.autoDownloadVideos,
                   !decision.queue.contains(item.id) {
                    automaticIDs.append(item.id)
                }
            }
            for id in decision.queue where !ignored.contains(id) {
                automaticIDs.append(id)
            }
            queueAutomatic(automaticIDs)
            let videoIDs = Set(pages.flatMap { $0.map(\.id) })
            await syncStreams(baseline: baseline, pageLimit: pageLimit, videoIDs: videoIDs)
            LibraryStore.shared.update { state in
                if !state.baselineReady {
                    state.baselineReady = true
                    state.watermark = max(maxPublished ?? Date(), Date())
                } else if let maxPublished {
                    state.watermark = max(state.watermark ?? maxPublished, maxPublished)
                }
                state.lastSync = Date()
                state.lastError = nil
            }
            if baseline, snapshot.settings.backfillCount > 0,
               snapshot.settings.autoDownloadVideos || snapshot.settings.autoDownloadStreams {
                downloadNewest(snapshot.settings.backfillCount, automatic: true)
            }
            enforceRetention()
            retryDue()
            log(source: trigger, message: "Sync finished.", level: "info")
            DebugLog.event("sync \(trigger) finished pages=\(pages.count) queued=\(decision.queue.count)")
        } catch {
            LibraryStore.shared.update { $0.lastError = error.localizedDescription }
            log(source: trigger, message: error.localizedDescription, level: "error")
            DebugLog.event("sync \(trigger) error \(error.localizedDescription)")
        }
        BackgroundScheduler.scheduleAll()
        WidgetBridge.shared.refreshSnapshot(force: true)
    }

    /// Livestreams are optional. A failed streams fetch must not fail the Videos sync or the debug feed step.
    private func syncStreams(baseline: Bool, pageLimit: Int, videoIDs: Set<String>) async {
        var pageURL = Channel.livePage
        var pages = 0
        var found: [ListedVideo] = []
        do {
            while pages < pageLimit {
                if Task.isCancelled { return }
                let html = try await client.fetchListing(pageURL)
                let page = ListingParser.parse(html: html, pageURL: pageURL)
                if page.challenged { throw RumbleError.cloudflare }
                if page.items.isEmpty { break }
                found.append(contentsOf: page.items)
                pages += 1
                guard let next = page.nextURL else { break }
                pageURL = next
            }
        } catch {
            log(source: "streams", message: "Streams were not updated. \(error.localizedDescription)", level: "info")
            DebugLog.event("streams skipped \(error.localizedDescription)")
            return
        }
        let ignored = Set(snapshot.ignoredIDs)
        let known = Set(snapshot.knownIDs)
        var fresh: [String] = []
        for var item in found where !ignored.contains(item.id) {
            if videoIDs.contains(item.id) { item.isStream = false }
            let existed = known.contains(item.id) || snapshot.videos[item.id] != nil
            upsert(item)
            if !baseline, !existed, item.disposition == .downloadable {
                fresh.append(item.id)
            }
        }
        queueAutomatic(fresh)
    }

    private func upsert(_ item: ListedVideo) {
        LibraryStore.shared.update { state in
            let matched = ArchiveMatch.existingID(in: state.videos, id: item.id, permalink: item.permalink, watch: item.watch)
            var record = matched.flatMap { state.videos[$0] } ?? VideoRecord(
                id: item.id,
                permalink: item.permalink,
                title: item.title,
                watchURL: item.watch,
                thumbnailURL: item.thumb,
                published: AutoQueue.parse(item.published ?? ""),
                duration: item.duration,
                views: item.views,
                channelName: item.channel,
                disposition: item.disposition,
                status: status(for: item.disposition),
                progress: 0,
                bytesWritten: 0,
                bytesExpected: 0,
                relativePath: nil,
                qualityLabel: nil,
                errorMessage: nil,
                attemptCount: 0,
                nextRetryAt: nil,
                segmentTotal: 0,
                segmentDone: 0,
                updatedAt: Date()
            )
            record.title = item.title
            record.permalink = item.permalink
            record.watchURL = item.watch
            record.thumbnailURL = item.thumb ?? record.thumbnailURL
            record.published = AutoQueue.parse(item.published ?? "") ?? record.published
            record.duration = item.duration ?? record.duration
            record.views = item.views ?? record.views
            record.channelName = item.channel ?? record.channelName
            record.isStream = item.isStream
            if !record.manuallyAdded {
                record.disposition = item.disposition
                if record.status == .catalogued || record.status == .waiting || record.status == .skipped {
                    record.status = status(for: item.disposition)
                }
            }
            record.updatedAt = Date()
            state.videos[record.id] = record
            if record.id != item.id {
                state.videos[item.id] = nil
            }
            if !state.knownIDs.contains(item.id) {
                state.knownIDs.append(item.id)
            }
            if !state.knownIDs.contains(record.id) {
                state.knownIDs.append(record.id)
            }
            if !state.knownIDs.contains(item.permalink) {
                state.knownIDs.append(item.permalink)
            }
        }
    }

    private func status(for disposition: Disposition) -> DownloadStatus {
        switch disposition {
        case .downloadable: return .catalogued
        case .members: return .skipped
        case .premiere, .processing: return .waiting
        case .live, .short, .ignored: return .skipped
        }
    }

    private func queueAutomatic(_ ids: [String]) {
        var seen = Set<String>()
        let unique = ids.filter { id in
            guard seen.insert(id).inserted, let record = snapshot.videos[id] else { return false }
            return record.isStream ? snapshot.settings.autoDownloadStreams : snapshot.settings.autoDownloadVideos
        }
        let chosen = AutoPolicy.choose(
            unique.map { AutoPolicy.Candidate(id: $0, published: snapshot.videos[$0]?.published) },
            newerThan: snapshot.settings.autoNewerThan,
            newestCount: snapshot.settings.autoNewestCount
        )
        for id in chosen {
            guard snapshot.videos[id] != nil else { continue }
            let title = snapshot.videos[id]?.title ?? "New video"
            download(id, automatic: true)
            if snapshot.settings.notifyOnNew {
                NotificationService.notify(title: "New download", body: title)
            }
        }
    }

    private func enforceRetention() {
        let settings = snapshot.settings
        let now = Date()
        let remove = Retention.removable(Array(snapshot.videos.values), settings: settings, now: now)
        for id in remove { deleteFile(id) }
        guard settings.storageCapGB > 0 else { return }
        let cap = Int64(settings.storageCapGB) * 1024 * 1024 * 1024
        var used = DiskUsage.current().downloads
        if used <= cap { return }
        let oldest = snapshot.videos.values
            .filter { $0.status == .downloaded && $0.relativePath != nil && !$0.manuallyAdded && !remove.contains($0.id) }
            .sorted { $0.updatedAt < $1.updatedAt }
        for record in oldest {
            if used <= cap { break }
            let size = record.relativePath.flatMap { path -> Int64? in
                let url = LibraryStore.shared.fileURL(relativePath: path)
                return DiskUsage.fileBytes(url)
            } ?? record.bytesWritten
            deleteFile(record.id)
            used -= max(size, 0)
        }
    }

    func refreshContinuedProgress() {
        noteContinued()
    }

    private func noteContinued() {
        let active = snapshot.videos.values.filter { $0.status == .downloading || $0.status == .queued }
        if active.isEmpty {
            ContinuedDownloads.finish()
            return
        }
        let written = active.reduce(Int64(0)) { $0 + $1.bytesWritten }
        let expected = active.reduce(Int64(0)) { $0 + max($1.bytesExpected, $1.bytesWritten) }
        let title = active.count == 1 ? (active.first?.title ?? "Downloading") : "Downloading \(active.count) videos"
        ContinuedDownloads.update(title: title, completed: written, total: max(expected, 1))
    }

    private func pump() {
        guard pathReady else { return }
        let allow = !snapshot.settings.wifiOnly || onWiFi
        let candidates = snapshot.videos.values.filter {
            ($0.status == .waitingForWiFi && allow) || $0.status == .queued
        }.sorted { left, right in
            let leftQueued = left.queuedAt ?? .distantPast
            let rightQueued = right.queuedAt ?? .distantPast
            if leftQueued != rightQueued { return leftQueued < rightQueued }
            return left.id < right.id
        }
        for record in candidates {
            let active = snapshot.videos.values.filter { $0.status == .downloading }.count
            let limit = min(4, max(1, snapshot.settings.maxConcurrent))
            if active >= limit { break }
            start(record.id)
        }
        noteContinued()
    }

    private func start(_ id: String) {
        guard var record = snapshot.videos[id], record.disposition == .downloadable else { return }
        let allow = !snapshot.settings.wifiOnly || onWiFi
        if !allow {
            LibraryStore.shared.update { state in
                LibraryEdit.update(&state.videos, id) { record in
                    record.status = .waitingForWiFi
                    record.errorMessage = "Waiting for Wi-Fi."
                }
            }
            return
        }
        if record.status == .downloading { return }
        LibraryStore.shared.update { state in
            LibraryEdit.update(&state.videos, id) { record in
                record.status = .downloading
                record.errorMessage = nil
                record.updatedAt = Date()
            }
        }
        record.status = .downloading
        DownloadManager.shared.allowStart(id)
        let savedCap = record.savedQuality?.height
        let requestCap = (record.request?.url.isEmpty == true && (record.request?.height ?? 0) > 0) ? record.request?.height : nil
        let cap = requestCap ?? savedCap ?? snapshot.settings.quality.capHeight
        Task {
            do {
                var request = record.request
                if id.hasPrefix("yt-") {
                    LibraryStore.shared.update { state in
                        LibraryEdit.update(&state.videos, id) { item in
                            item.errorMessage = "Refreshing link"
                        }
                    }
                    let resolved = try await YouTubeArchive.resolve(raw: record.watchURL, capHeight: cap)
                    request = DownloadRequest(
                        url: resolved.streamURL.absoluteString,
                        kind: "mp4",
                        height: resolved.height,
                        audioOnly: false,
                        container: "mp4",
                        bytes: 0,
                        label: resolved.height > 0 ? "\(resolved.height)p" : "Video"
                    )
                    LibraryStore.shared.update { state in
                        LibraryEdit.update(&state.videos, id) { item in
                            item.request = request
                        }
                    }
                }
                let variant: Variant
                let audioOnly: Bool
                let container: String
                if let request, !request.url.isEmpty {
                    variant = Variant(kind: request.kind, height: request.height, bitrate: 0, size: request.bytes, url: request.url, timeline: false, audioOnly: request.audioOnly)
                    audioOnly = request.audioOnly
                    container = request.container
                } else if request?.audioOnly == true {
                    guard let watch = URL(string: record.watchURL) else { throw RumbleError.noStream }
                    let variants = try await client.variants(for: watch)
                    guard let audio = variants.filter({ $0.audioOnly && !$0.timeline && !$0.url.isEmpty }).max(by: { $0.bitrate < $1.bitrate }) else {
                        throw RumbleError.noStream
                    }
                    variant = audio
                    audioOnly = true
                    container = "m4a"
                } else {
                    guard let watch = URL(string: record.watchURL) else { throw RumbleError.noStream }
                    variant = try await client.resolve(watch: watch, capHeight: cap)
                    audioOnly = false
                    container = "mp4"
                }
                LibraryStore.shared.update { state in
                    LibraryEdit.update(&state.videos, id) { item in
                        if item.errorMessage == "Refreshing link" { item.errorMessage = nil }
                    }
                }
                guard self.snapshot.videos[id]?.status != .paused else { return }
                DebugLog.event("chosen \(id) \(variant.kind) \(variant.height)p bytes=\(variant.size) direct=\(DownloadOffers.isDirectFile(variant.url))")
                DownloadManager.shared.begin(
                    videoID: id,
                    title: record.title,
                    variant: variant,
                    capHeight: cap,
                    allowCellular: !self.snapshot.settings.wifiOnly,
                    audioOnly: audioOnly,
                    container: container
                )
                let rawLabel = audioOnly ? "Audio" : (request?.label ?? (variant.height > 0 ? "\(variant.height)p" : ""))
                let label = QualityLabel.display(rawLabel)
                let bytes = request?.bytes ?? variant.size
                LibraryStore.shared.update { state in
                    guard var record = state.videos[id] else { return }
                    if let label, record.qualityLabel == nil || QualityLabel.display(record.qualityLabel) == nil {
                        record.qualityLabel = label
                    }
                    if bytes > 0 { record.bytesExpected = bytes }
                    state.videos[id] = record
                }
            } catch let error as RumbleError {
                if case .members = error {
                    LibraryStore.shared.update { state in
                        LibraryEdit.update(&state.videos, id) { record in
                            record.status = .skipped
                            record.disposition = .members
                            record.errorMessage = error.localizedDescription
                        }
                    }
                } else {
                    fail(id, message: error.localizedDescription, status: nil)
                }
            } catch {
                fail(id, message: error.localizedDescription, status: nil)
            }
        }
    }

    private func handle(_ id: String, _ event: DownloadEvent) {
        switch event {
        case let .progress(fraction, written, expected, done, total):
            let now = Date()
            let shownWritten = expected > 0 ? min(max(written, 0), expected) : max(written, 0)
            let shownFraction: Double
            if expected > 0 {
                shownFraction = min(1, Double(shownWritten) / Double(expected))
            } else {
                shownFraction = min(1, max(fraction, 0))
            }
            if shownFraction < 0.999, let last = lastProgressWrite[id], now.timeIntervalSince(last) < 0.5 { return }
            lastProgressWrite[id] = now
            LibraryStore.shared.update { state in
                guard var record = state.videos[id] else { return }
                if record.status == .paused { return }
                let previousBytes = record.bytesWritten
                let elapsed = Date().timeIntervalSince(record.updatedAt)
                record.status = .downloading
                record.progress = shownFraction
                if shownWritten > 0 { record.bytesWritten = shownWritten }
                if expected > 0 { record.bytesExpected = expected }
                record.segmentDone = done
                record.segmentTotal = total
                if written > previousBytes, elapsed > 0.3 {
                    record.bytesPerSecond = Double(written - previousBytes) / elapsed
                }
                record.updatedAt = Date()
                state.videos[id] = record
            }
            if written > 0, lastDebugSample[id].map({ now.timeIntervalSince($0) >= 3 }) ?? true {
                lastDebugSample[id] = now
                let megabytes = (snapshot.videos[id]?.bytesPerSecond ?? 0) / (1024 * 1024)
                DebugLog.detail(String(format: "progress %@ %.2f MB/s written %lld/%lld segments %d/%d", id, megabytes, written, expected, done, total))
            }
            noteContinued()
        case let .finished(url, quality):
            let relative = "Videos/" + url.lastPathComponent
            LibraryStore.shared.update { state in
                guard var record = state.videos[id] else { return }
                record.status = .downloaded
                record.progress = 1
                record.relativePath = relative
                if let pretty = QualityLabel.display(quality) { record.qualityLabel = pretty }
                let size = DiskUsage.fileBytes(url)
                if size > 0 {
                    record.bytesWritten = size
                    record.bytesExpected = max(record.bytesExpected, size)
                }
                record.savedQuality = SavedQuality.captured(record: record, fileBytes: size > 0 ? size : record.bytesWritten, qualityText: quality)
                record.errorMessage = nil
                record.attemptCount = 0
                record.segmentDone = record.segmentTotal
                record.updatedAt = Date()
                state.videos[id] = record
            }
            log(source: "download", message: "Saved \(snapshot.videos[id]?.title ?? id).", level: "info")
            DebugLog.event("download finished \(id) \(quality) \(url.lastPathComponent)")
            pump()
            if snapshot.settings.notify {
                NotificationService.notify(title: "Video saved", body: snapshot.videos[id]?.title ?? "Download finished")
            }
            enforceRetention()
            noteContinued()
            if snapshot.settings.saveToPhotos {
                if url.pathExtension.lowercased() == "mp4" {
                    PhotosSaver.save(url) { result in
                        Task { @MainActor in
                            if case let .failure(error) = result {
                                self.log(source: "photos", message: error.localizedDescription, level: "error")
                            }
                        }
                    }
                } else {
                    log(source: "photos", message: "Photos only receives an MP4. This copy is in Files and plays in the app.", level: "error")
                }
            }
        case let .paused(user):
            LibraryStore.shared.update { state in
                guard var record = state.videos[id] else { return }
                if record.status == .paused { return }
                if user {
                    record.status = .paused
                    record.errorMessage = nil
                } else if record.status == .downloading || record.status == .queued {
                    record.status = .waitingForWiFi
                    record.errorMessage = "Waiting for Wi-Fi."
                } else {
                    return
                }
                record.bytesPerSecond = 0
                record.updatedAt = Date()
                state.videos[id] = record
            }
        case let .failed(message, status):
            fail(id, message: message, status: status)
            return
        }
        WidgetBridge.shared.handle(videoID: id, event: event)
    }

    private func fail(_ id: String, message: String, status: Int?) {
        LibraryStore.shared.update { state in
            guard var record = state.videos[id] else { return }
            record.attemptCount += 1
            record.errorMessage = message
            if RetryPolicy.shouldRetry(httpStatus: status, attempt: record.attemptCount) {
                record.status = .failed
                record.nextRetryAt = Date().addingTimeInterval(RetryPolicy.delay(for: record.attemptCount - 1))
            } else {
                record.status = .failed
                record.nextRetryAt = nil
            }
            record.updatedAt = Date()
            state.videos[id] = record
        }
        log(source: "download", message: "\(snapshot.videos[id]?.title ?? id): \(message)", level: "error")
        DebugLog.event("download error \(id) \(message)")
        scheduleRetries()
        pump()
        noteContinued()
        WidgetBridge.shared.handle(videoID: id, event: .failed(message, status))
    }

    private func retryDue() {
        let now = Date()
        for record in snapshot.videos.values where record.status == .failed {
            if let when = record.nextRetryAt, when <= now {
                download(record.id)
            }
        }
    }

    private func pauseForNetwork() {
        for record in snapshot.videos.values where record.status == .downloading || record.status == .queued {
            DownloadManager.shared.pause(videoID: record.id, user: false)
        }
    }

    private func resumeInterrupted() {
        let allow = !snapshot.settings.wifiOnly || onWiFi
        DownloadManager.shared.liveTasks { [weak self] live in
            Task { @MainActor in
                guard let self else { return }
                let grouped = Dictionary(grouping: live, by: \.videoID)
                for record in self.snapshot.videos.values where record.status == .downloading {
                    if !allow {
                        if grouped[record.id] == nil {
                            LibraryStore.shared.update { state in
                                LibraryEdit.update(&state.videos, record.id) { item in
                                    item.status = .waitingForWiFi
                                    item.errorMessage = "Waiting for Wi-Fi."
                                }
                            }
                        }
                        continue
                    }
                    if !DownloadManager.shared.resume(videoID: record.id, allowCellular: !self.snapshot.settings.wifiOnly, adopted: grouped[record.id] ?? []) {
                        LibraryStore.shared.update { state in
                            LibraryEdit.update(&state.videos, record.id) { item in
                                item.status = .queued
                            }
                        }
                    }
                }
                self.pump()
                WidgetBridge.shared.refreshSnapshot(force: true)
                WidgetBridge.shared.syncActivity(force: true)
            }
        }
    }

    private func scheduleRetries() {
        retryWork?.cancel()
        let next = snapshot.videos.values.compactMap { record -> Date? in
            guard record.status == .failed, let when = record.nextRetryAt else { return nil }
            return when
        }.min()
        guard let next else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.retryDue() }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, next.timeIntervalSinceNow), execute: work)
    }

    private func listed(_ record: VideoRecord) -> ListedVideo {
        ListedVideo(
            id: record.id,
            permalink: record.permalink,
            title: record.title,
            watch: record.watchURL,
            thumb: record.thumbnailURL,
            published: record.published.map { ISO8601DateFormatter().string(from: $0) },
            duration: record.duration,
            views: record.views,
            disposition: record.disposition,
            channel: record.channelName,
            channelURL: Channel.videosPage.absoluteString
        )
    }

    private func log(source: String, message: String, level: String) {
        LibraryStore.shared.update { state in
            state.log.append(LogEntry(id: UUID().uuidString, date: Date(), source: source, message: message, level: level))
        }
    }

    func fetchYouTubeLink(_ raw: String) async -> Result<LinkFetch, LinkFetchError> {
        do {
            let catalog = try await YouTubeArchive.catalog(raw: raw)
            if catalog.choices.isEmpty {
                let message = "No progressive MP4 with audio is available for this video."
                YouTubeLog.append(url: raw, videoID: catalog.videoID, stage: YouTubeArchive.Stage.select.rawValue, message: message)
                return .success(LinkFetch(title: catalog.title, videoID: catalog.videoID, watch: catalog.watch, thumbnail: catalog.thumbnail, author: "YouTube", choices: [], note: message))
            }
            return .success(LinkFetch(title: catalog.title, videoID: catalog.videoID, watch: catalog.watch, thumbnail: catalog.thumbnail, author: "YouTube", choices: catalog.choices, note: nil))
        } catch let failure as YouTubeArchive.Failure {
            YouTubeLog.append(url: raw, videoID: failure.videoID, stage: failure.stage.rawValue, message: failure.message)
            return .failure(LinkFetchError(message: failure.message))
        } catch {
            let message = YouTubeErrors.describe(error)
            YouTubeLog.append(url: raw, videoID: YouTubeLink.videoID(in: raw) ?? "", stage: "streams", message: message)
            return .failure(LinkFetchError(message: message))
        }
    }

    func fetchRumbleLink(_ raw: String) async -> Result<LinkFetch, LinkFetchError> {
        let parsed: RumbleLink.Parsed
        switch RumbleLink.parse(raw) {
        case let .failure(error):
            return .failure(LinkFetchError(message: error.localizedDescription))
        case let .success(value):
            parsed = value
        }
        do {
            let info = try await client.describe(watch: parsed.watch)
            let variants = try await client.variants(for: info.watch)
            var choices = DownloadOffers.build(variants: variants, duration: nil)
            for index in choices.indices where choices[index].estimated && DownloadOffers.isDirectFile(choices[index].url) {
                let choice = choices[index]
                guard let url = URL(string: choice.url) else { continue }
                if let length = await client.contentLength(url) {
                    choices[index] = DownloadOffers.applyingPlaylistBytes(choice, playlistBytes: length)
                }
            }
            choices.sort { $0.height > $1.height }
            if choices.isEmpty {
                return .failure(LinkFetchError(message: "No public quality was published for this video."))
            }
            return .success(LinkFetch(title: info.title, videoID: info.embedID, watch: info.watch.absoluteString, thumbnail: info.thumbnail, author: info.author, choices: choices, note: nil))
        } catch {
            return .failure(LinkFetchError(message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
    }

    func downloadFetched(_ item: LinkFetch, choice: DownloadChoice, youtube: Bool) -> String? {
        let id = youtube ? "yt-\(item.videoID)" : item.videoID
        if let existing = snapshot.videos[id] {
            if existing.status == .downloaded, let url = existing.fileURL, FileManager.default.fileExists(atPath: url.path) {
                return "Already in the archive."
            }
            if existing.status == .downloading || existing.status == .queued {
                section = .downloads
                return "That video is already downloading."
            }
        }
        LibraryStore.shared.update { state in
            var record = state.videos[id] ?? VideoRecord(
                id: id,
                permalink: item.videoID,
                title: item.title,
                watchURL: item.watch,
                thumbnailURL: item.thumbnail,
                published: Date(),
                duration: nil,
                views: nil,
                channelName: item.author,
                disposition: .downloadable,
                status: .catalogued,
                progress: 0,
                bytesWritten: 0,
                bytesExpected: 0,
                relativePath: nil,
                qualityLabel: nil,
                errorMessage: nil,
                attemptCount: 0,
                nextRetryAt: nil,
                segmentTotal: 0,
                segmentDone: 0,
                updatedAt: Date(),
                manuallyAdded: true
            )
            record.title = item.title
            record.watchURL = item.watch
            record.thumbnailURL = item.thumbnail ?? record.thumbnailURL
            record.channelName = item.author ?? record.channelName
            record.manuallyAdded = true
            record.disposition = .downloadable
            state.videos[id] = record
            if !state.knownIDs.contains(id) { state.knownIDs.append(id) }
        }
        download(id, choice: choice)
        section = .downloads
        log(source: "link", message: "Added \(item.title).", level: "info")
        return nil
    }

    func addLink(_ raw: String) async -> String? {
        if YouTubeLink.videoID(in: raw) != nil {
            return await addYouTube(raw)
        }
        let parsed: RumbleLink.Parsed
        switch RumbleLink.parse(raw) {
        case let .failure(error):
            return error.localizedDescription
        case let .success(value):
            parsed = value
        }
        do {
            let info = try await client.describe(watch: parsed.watch)
            if let id = ArchiveMatch.existingID(in: snapshot.videos, id: info.embedID, permalink: info.embedID, watch: info.watch.absoluteString),
               let record = snapshot.videos[id] {
                if record.status == .downloaded, let url = record.fileURL, FileManager.default.fileExists(atPath: url.path) {
                    return "Already in the archive."
                }
                if record.status == .downloading || record.status == .queued {
                    section = .downloads
                    return "That video is already downloading."
                }
                download(id, resetAttempts: true)
                section = .downloads
                return nil
            }
            let id = info.embedID
            LibraryStore.shared.update { state in
                state.videos[id] = VideoRecord(
                    id: id,
                    permalink: id,
                    title: info.title,
                    watchURL: info.watch.absoluteString,
                    thumbnailURL: info.thumbnail,
                    published: Date(),
                    duration: nil,
                    views: nil,
                    channelName: info.author,
                    disposition: .downloadable,
                    status: .catalogued,
                    progress: 0,
                    bytesWritten: 0,
                    bytesExpected: 0,
                    relativePath: nil,
                    qualityLabel: nil,
                    errorMessage: nil,
                    attemptCount: 0,
                    nextRetryAt: nil,
                    segmentTotal: 0,
                    segmentDone: 0,
                    updatedAt: Date(),
                    manuallyAdded: true
                )
                if !state.knownIDs.contains(id) {
                    state.knownIDs.append(id)
                }
            }
            download(id, resetAttempts: true)
            section = .downloads
            log(source: "link", message: "Added \(info.title).", level: "info")
            return nil
        } catch let error as LocalizedError {
            return error.errorDescription ?? error.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }

    private func addYouTube(_ raw: String) async -> String? {
        do {
            let resolved = try await YouTubeArchive.resolve(raw: raw, capHeight: snapshot.settings.quality.capHeight)
            let libraryID = "yt-\(resolved.videoID)"
            if let existing = snapshot.videos[libraryID] {
                if existing.status == .downloaded, let url = existing.fileURL, FileManager.default.fileExists(atPath: url.path) {
                    return "Already in the archive."
                }
                if existing.status == .downloading || existing.status == .queued {
                    section = .downloads
                    return "That video is already downloading."
                }
            }
            let height = resolved.height
            let label = height > 0 ? "\(height)p" : "Video"
            LibraryStore.shared.update { state in
                var record = state.videos[libraryID] ?? VideoRecord(
                    id: libraryID,
                    permalink: resolved.videoID,
                    title: resolved.title,
                    watchURL: resolved.watch,
                    thumbnailURL: resolved.thumbnail,
                    published: Date(),
                    duration: nil,
                    views: nil,
                    channelName: "YouTube",
                    disposition: .downloadable,
                    status: .catalogued,
                    progress: 0,
                    bytesWritten: 0,
                    bytesExpected: 0,
                    relativePath: nil,
                    qualityLabel: nil,
                    errorMessage: nil,
                    attemptCount: 0,
                    nextRetryAt: nil,
                    segmentTotal: 0,
                    segmentDone: 0,
                    updatedAt: Date(),
                    manuallyAdded: true
                )
                record.title = resolved.title
                record.thumbnailURL = resolved.thumbnail ?? record.thumbnailURL
                record.watchURL = resolved.watch
                record.manuallyAdded = true
                record.request = DownloadRequest(
                    url: resolved.streamURL.absoluteString,
                    kind: "mp4",
                    height: height,
                    audioOnly: false,
                    container: "mp4",
                    bytes: 0,
                    label: label
                )
                record.qualityLabel = label
                record.status = .queued
                record.queuedAt = Date()
                record.errorMessage = nil
                record.updatedAt = Date()
                state.videos[libraryID] = record
                if !state.knownIDs.contains(libraryID) { state.knownIDs.append(libraryID) }
            }
            pump()
            section = .downloads
            log(source: "link", message: "Added \(resolved.title).", level: "info")
            return nil
        } catch let failure as YouTubeArchive.Failure {
            YouTubeLog.append(url: raw, videoID: failure.videoID, stage: failure.stage.rawValue, message: failure.message)
            return failure.message
        } catch {
            let message = YouTubeErrors.describe(error)
            YouTubeLog.append(url: raw, videoID: YouTubeLink.videoID(in: raw) ?? "", stage: "download", message: message)
            return message
        }
    }
}

struct LinkFetchError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

struct LinkFetch: Equatable {
    var title: String
    var videoID: String
    var watch: String
    var thumbnail: String?
    var author: String?
    var choices: [DownloadChoice]
    var note: String?
}

enum ArchiveSection: String, Hashable {
    case videos, downloads, player, settings
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case newest, oldest, title, duration, size, status
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .title: return "Title"
        case .duration: return "Duration"
        case .size: return "Size"
        case .status: return "Status"
        }
    }

    static func ordered(_ items: [VideoRecord], _ sort: LibrarySort) -> [VideoRecord] {
        var items = items
        switch sort {
        case .newest: items.sort { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        case .oldest: items.sort { ($0.published ?? .distantFuture) < ($1.published ?? .distantFuture) }
        case .title: items.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .duration: items.sort { ($0.duration ?? 0) > ($1.duration ?? 0) }
        case .size: items.sort { $0.bytesExpected > $1.bytesExpected }
        case .status: items.sort { $0.status.rawValue < $1.status.rawValue }
        }
        return items
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, videos, streams, saved, unsaved, failed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "All"
        case .videos: return "Videos"
        case .streams: return "Streams"
        case .saved: return "Saved"
        case .unsaved: return "Unsaved"
        case .failed: return "Failed"
        }
    }
}

enum NotificationService {
    static func request() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum PhotosSaver {
    static func save(_ url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        PhotosLibrary.addVideo(url, completion: completion)
    }
}
