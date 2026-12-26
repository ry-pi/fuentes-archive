import XCTest
@testable import FuentesArchive

final class ArchiveTests: XCTestCase {
    func testLiveThumbnailFixtureMatchesTheVideosTab() throws {
        let page = ListingParser.parse(html: try fixture("videos-tab-live.html"), pageURL: Channel.videosPage)
        XCTAssertFalse(page.challenged)
        XCTAssertEqual(page.canonical, Channel.videosPage.absoluteString)
        XCTAssertEqual(page.nextURL?.absoluteString, "https://rumble.com/c/nickjfuentes/videos?page=2")
        XCTAssertEqual(page.items.count, 25)
        XCTAssertEqual(Set(page.items.map(\.id)).count, 25)
        XCTAssertEqual(page.items.prefix(4).map(\.title), [
            "Nick Fuentes on the Alex Jones Show",
            "Trump CUCKS on Deportations, Embraces AMNESTY",
            "I WAS RIGHT ABOUT EVERYTHING!!!",
            "Trump BLAMES Voters for Crushing Defeat"
        ])
        let first = try XCTUnwrap(page.items.first)
        XCTAssertEqual(first.id, "450098556")
        XCTAssertEqual(first.permalink, "v7i5j76")
        XCTAssertEqual(first.duration, 4023)
        XCTAssertEqual(first.views, 83714)
        XCTAssertEqual(first.published, "2026-11-10T19:43:12+00:00")
        XCTAssertEqual(first.watch, "https://rumble.com/v7i5j76-nick-fuentes-on-the-alex-jones-show.html")
        XCTAssertFalse(first.watch.contains("e9s="))
        XCTAssertEqual(first.channelURL, "https://rumble.com/c/nickjfuentes")
        XCTAssertTrue(page.items.allSatisfy { $0.disposition == .downloadable })
    }

    func testServerJSONDropsShortsLivesAndKeepsMembersAndPremieres() throws {
        let page = ListingParser.parse(html: try fixture("videos-grid-server.html"), pageURL: Channel.videosPage)
        // Compare the fields separately. A tuple does not satisfy XCTAssertEqual's Equatable constraint.
        XCTAssertEqual(page.items.map(\.title), [
            "MAKE THE GOYIM GREAT AGAIN!!!",
            "Governments Tell Citizens to Prepare for DISASTER",
            "Leftist Hackers DOX ICE Agents",
            "Members Only Strategy Stream",
            "Upcoming Premiere Example"
        ])
        XCTAssertEqual(page.items.map(\.disposition), [
            .downloadable, .downloadable, .downloadable, .members, .premiere
        ])
        XCTAssertEqual(page.items[0].id, "449349028")
        XCTAssertEqual(page.items[0].permalink, "v7hpguy")
        XCTAssertEqual(page.items[0].channel, "Nicholas J. Fuentes")
        XCTAssertEqual(page.nextURL?.absoluteString, "https://rumble.com/c/nickjfuentes/videos?page=2")
        let second = ListingParser.parse(html: try fixture("videos-grid-page2.html"), pageURL: URL(string: "https://rumble.com/c/nickjfuentes/videos?page=2")!)
        XCTAssertEqual(second.nextURL?.absoluteString, "https://rumble.com/c/nickjfuentes/videos?page=3")
        XCTAssertEqual(second.items.first?.title, "I'M SICK OF THESE FREAKS!!!")
        XCTAssertEqual(second.items.first?.id, "446564796")
        XCTAssertTrue(Set(page.items.map(\.id)).isDisjoint(with: second.items.map(\.id)))
    }

    func testCloudflareChallengeIsNotAnEmptyLibrary() {
        let page = ListingParser.parse(html: "<html><title>Just a moment...</title>Performing security verification</html>")
        XCTAssertTrue(page.challenged)
        XCTAssertTrue(page.items.isEmpty)
    }

    func testSyncPlanKeepsBackCatalogAndStillCatchesSpill() {
        let new = SyncVideo(id: "new", disposition: .downloadable)
        let old = SyncVideo(id: "old", disposition: .downloadable)
        let member = SyncVideo(id: "member", disposition: .members)
        let spilled = SyncVideo(id: "spilled", disposition: .downloadable)
        let decision = AutoQueue.plan(
            pages: [[new, member], [spilled, old], [old]],
            known: ["old"],
            baseline: false,
            autoOn: true,
            maxPages: 10
        )
        XCTAssertEqual(decision.queue, ["new", "spilled"])
        XCTAssertEqual(decision.seen, ["new", "member", "spilled"])
        let baseline = AutoQueue.plan(pages: [[new]], known: [], baseline: true, autoOn: true, maxPages: 2)
        XCTAssertTrue(baseline.queue.isEmpty)
        XCTAssertEqual(baseline.seen, ["new"])
        let quiet = AutoQueue.plan(pages: [[old]], known: ["old"], baseline: false, autoOn: true, maxPages: 10)
        XCTAssertTrue(quiet.queue.isEmpty)
    }

    func testRemuxesRealSegmentToMP4() throws {
        let source = try XCTUnwrap(Bundle(for: ArchiveTests.self).url(forResource: "segment", withExtension: "ts"))
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("remux-test.mp4")
        let info = try TSRemuxer.remux(files: [source], to: destination)
        XCTAssertEqual(info.width, 640)
        XCTAssertEqual(info.height, 360)
        XCTAssertGreaterThan(info.videoSamples, 50)
        XCTAssertGreaterThan(info.audioSamples, 50)
        let header = try Data(contentsOf: destination).prefix(8)
        XCTAssertEqual(String(decoding: header.dropFirst(4), as: UTF8.self), "ftyp")
        let blob = try Data(contentsOf: destination)
        XCTAssertTrue(blob.range(of: Data("avc1".utf8)) != nil)
        XCTAssertTrue(blob.range(of: Data("mp4a".utf8)) != nil)
        try? FileManager.default.removeItem(at: destination)
    }

    func testAudioOnlyRemuxIsAACInAnM4A() throws {
        let source = try XCTUnwrap(Bundle(for: ArchiveTests.self).url(forResource: "segment", withExtension: "ts"))
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("audio-only-test.m4a")
        let info = try TSRemuxer.remux(files: [source], to: destination, audioOnly: true)
        XCTAssertEqual(info.videoSamples, 0)
        XCTAssertGreaterThan(info.audioSamples, 50)
        let blob = try Data(contentsOf: destination)
        XCTAssertTrue(blob.range(of: Data("M4A ".utf8)) != nil)
        let four = Data("mp4a".utf8)
        let start = try XCTUnwrap(blob.range(of: four)?.upperBound)
        let bytes = [UInt8](blob[start..<blob.endIndex])
        XCTAssertGreaterThan(bytes.count, 28)
        XCTAssertEqual(Int(bytes[16]) << 8 | Int(bytes[17]), 1)
        let rate = (UInt32(bytes[24]) << 24) | (UInt32(bytes[25]) << 16) | (UInt32(bytes[26]) << 8) | UInt32(bytes[27])
        XCTAssertEqual(rate, 44100 << 16)
        try? FileManager.default.removeItem(at: destination)
    }

    func testSavedAudioFlagAndPlaybackPosition() throws {
        let json = """
        {"id":"1","permalink":"v1","title":"T","watchURL":"https://rumble.com/v1","disposition":"downloadable","status":"downloaded","progress":1,"bytesWritten":10,"bytesExpected":10,"relativePath":"Videos/talk.m4a","attemptCount":0,"segmentTotal":0,"segmentDone":0,"updatedAt":"2026-11-11T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(VideoRecord.self, from: Data(json.utf8))
        XCTAssertTrue(record.isAudio)
        XCTAssertEqual(record.playbackSeconds, 0)
        XCTAssertFalse(record.watched)
        let video = """
        {"id":"2","permalink":"v2","title":"T","watchURL":"https://rumble.com/v2","disposition":"downloadable","status":"downloaded","progress":1,"bytesWritten":10,"bytesExpected":10,"relativePath":"Videos/talk.mp4","attemptCount":0,"segmentTotal":0,"segmentDone":0,"updatedAt":"2026-11-11T00:00:00Z","playbackSeconds":12.5}
        """
        let movie = try decoder.decode(VideoRecord.self, from: Data(video.utf8))
        XCTAssertFalse(movie.isAudio)
        XCTAssertEqual(movie.playbackSeconds, 12.5)
    }

    func testPlaylistRelativeURLKeepsTheTarQuery() {
        let base = URL(string: "https://hugh.cdn.rumble.cloud/video/a/A6eaB.oaa.tar?r_file=chunklist.m3u8&r_range=1-2")!
        let resolved = HLSPlaylist.resolve("A6eaB.oaa.tar?r_file=media-0.ts&r_type=video%2Fmp2t&r_range=512-296423", base: base)
        XCTAssertEqual(
            resolved?.absoluteString,
            "https://hugh.cdn.rumble.cloud/video/a/A6eaB.oaa.tar?r_file=media-0.ts&r_type=video%2Fmp2t&r_range=512-296423"
        )
    }

    func testProgressiveMP4BeatsWebM() throws {
        let player = try json("player-progressive.json")
        let variants = StreamResolver.variants(from: player)
        let best = try XCTUnwrap(StreamResolver.select(variants, capHeight: nil))
        XCTAssertEqual(best.kind, "mp4")
        XCTAssertEqual(best.height, 720)
        XCTAssertTrue(best.url.contains("5Mz1a.gaa.1.mp4"))
        let capped = try XCTUnwrap(StreamResolver.select(variants, capHeight: 480))
        XCTAssertEqual(capped.kind, "mp4")
        XCTAssertEqual(capped.height, 480)
        XCTAssertTrue(capped.url.contains("5Mz1a.caa.2.mp4"))
        XCTAssertFalse(capped.url.contains(".webm"))
    }

    func testCurrentVideoIgnoresTimelinePreview() throws {
        let player = try json("player-alex.json")
        XCTAssertEqual(player["title"] as? String, "Nick Fuentes on the Alex Jones Show")
        let variants = StreamResolver.variants(from: player)
        XCTAssertTrue(variants.contains { $0.timeline && $0.url.hasSuffix(".mp4") })
        let best = try XCTUnwrap(StreamResolver.select(variants, capHeight: nil))
        XCTAssertEqual(best.kind, "hls")
        XCTAssertTrue(best.url.contains("playlist.m3u8"))
        XCTAssertFalse(best.timeline)
        XCTAssertFalse(best.url.contains("Faa.mp4"))
        XCTAssertFalse(best.url.contains(".tar"))
        let capped = try XCTUnwrap(StreamResolver.select(variants, capHeight: 180))
        XCTAssertEqual(capped.kind, "hls")
        XCTAssertFalse(capped.timeline)
    }

    func testProgressiveFileBeatsTarPlaylist() {
        let mp4 = Variant(kind: "mp4", height: 720, bitrate: 2000, size: 50_000_000, url: "https://cdn.example/a.gaa.mp4", timeline: false, audioOnly: false)
        let tar = Variant(kind: "tar", height: 1080, bitrate: 4000, size: 90_000_000, url: "https://cdn.example/a.haa.tar?r_file=chunklist.m3u8", timeline: false, audioOnly: false)
        let chosen = StreamResolver.select([tar, mp4], capHeight: nil)
        XCTAssertEqual(chosen?.kind, "mp4")
        XCTAssertEqual(chosen?.height, 720)
        XCTAssertTrue(DownloadOffers.isDirectFile(mp4.url))
        XCTAssertFalse(DownloadOffers.isDirectFile(tar.url))
    }

    func testOEmbedAndPlaylists() throws {
        let payload = try json("oembed-alex.json")
        XCTAssertEqual(StreamResolver.embedID(fromOEmbed: payload), "v7fz69o")
        let base = URL(string: "https://hugh.cdn.rumble.cloud/video/fww1/05/s8/2/A/6/e/a/A6eaB.oaa.tar?r_file=chunklist.m3u8&r_range=1-2")!
        let media = HLSPlaylist.parse(try fixture("media-playlist.m3u8"), baseURL: base)
        XCTAssertFalse(media.master)
        XCTAssertEqual(media.segments.count, 3)
        XCTAssertFalse(media.encrypted)
        XCTAssertTrue(media.segments[0].url.absoluteString.contains("r_file=media-0.ts"))
        XCTAssertEqual(HLSPlaylist.byteLength(of: media.segments[0].url), 296423 - 512 + 1)
        let master = HLSPlaylist.parse(try fixture("master-playlist.m3u8"), baseURL: URL(string: "https://rumble.com/hls-vod/cLbBwPVzWHE/playlist.m3u8")!)
        XCTAssertTrue(master.master)
        XCTAssertEqual(HLSPlaylist.select(master.variants, capHeight: 720)?.height, 720)
        XCTAssertTrue(HLSPlaylist.select(master.variants, capHeight: 720)?.url.absoluteString.contains("A6eaB.gaa.tar") == true)
    }

    func testFeedNamesAndRetries() throws {
        let page = ListingParser.parse(html: try fixture("videos-tab-live.html"))
        let xml = FeedBuilder.rss(items: Array(page.items.prefix(2)), generatedAt: "2026-11-11T02:50:00Z")
        XCTAssertTrue(xml.contains("<link>https://rumble.com/c/nickjfuentes/videos</link>"))
        XCTAssertTrue(xml.contains("Nick Fuentes on the Alex Jones Show"))
        XCTAssertFalse(xml.contains("/livestreams"))
        XCTAssertEqual(FileNames.safe(title: "A/B: C?", id: "450098556", ext: "ts"), "AB C [450098556].ts")
        XCTAssertEqual(RetryPolicy.delay(for: 0), 30)
        XCTAssertEqual(RetryPolicy.delay(for: 4), 7200)
        XCTAssertFalse(RetryPolicy.shouldRetry(httpStatus: 404, attempt: 0))
        XCTAssertTrue(RetryPolicy.shouldRetry(httpStatus: 403, attempt: 1))
        XCTAssertFalse(RetryPolicy.shouldRetry(httpStatus: 503, attempt: 5))
    }

    func testDownloadOffersUseExactSizesAndKeepEveryHeight() throws {
        let player = try json("player-alex.json")
        let choices = DownloadOffers.build(variants: StreamResolver.variants(from: player), duration: 4023)
        let video = choices.filter { !$0.audioOnly }
        XCTAssertEqual(video.map(\.height), [360, 480, 720, 1080])
        XCTAssertEqual(video.map(\.estimated), [false, false, false, false])
        XCTAssertEqual(video.map(\.detail), ["HLS", "HLS", "HLS", "HLS"])
        XCTAssertEqual(video.map(\.bytes), [341_995_520, 532_541_440, 1_076_561_920, 2_070_835_200])
        XCTAssertTrue(video.allSatisfy { $0.bytes > 1_000_000 })
        let progressive = DownloadOffers.build(variants: StreamResolver.variants(from: try json("player-progressive.json")), duration: 234)
        let files = progressive.filter { !$0.audioOnly }
        XCTAssertEqual(files.map(\.height), [360, 480, 720])
        XCTAssertEqual(files.map(\.kind), ["mp4", "mp4", "mp4"])
        XCTAssertEqual(files.map(\.bytes), [18_488_017, 23_720_936, 57_283_801])
        XCTAssertFalse(files.contains { $0.detail == "MPEG-TS" })
        let audio = choices.filter(\.audioOnly)
        XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(audio.map(\.bytes), [96_550_801])
        XCTAssertEqual(audio.map(\.estimated), [false])
        XCTAssertEqual(audio.map(\.container), ["m4a"])
        let exact = DownloadOffers.estimate(exact: 50, bitrateKbps: 1000, duration: 8)
        XCTAssertEqual(exact.bytes, 50)
        XCTAssertFalse(exact.estimated)
        let guessed = DownloadOffers.estimate(exact: 0, bitrateKbps: 1000, duration: 8)
        XCTAssertEqual(guessed.bytes, 1_000_000)
        XCTAssertTrue(guessed.estimated)
        let unknown = DownloadOffers.estimate(exact: 0, bitrateKbps: 0, duration: nil)
        XCTAssertEqual(unknown.bytes, 0)
        XCTAssertTrue(unknown.estimated)
    }

    func testPlaylistByteSumReplacesAnEstimate() throws {
        let playlist = try fixture("media-playlist.m3u8")
        let summed = DownloadOffers.summedRangeBytes(playlist)
        XCTAssertEqual(summed, 295_912 + 298_168 + 290_460)
        let seed = DownloadChoice(
            id: "video-360-mp4", title: "360p", detail: "MP4", height: 360, audioOnly: false,
            container: "mp4", kind: "tar", url: "https://example.invalid/a", bitrate: 680,
            bytes: 1, estimated: true
        )
        let applied = DownloadOffers.applyingPlaylistBytes(seed, playlistBytes: summed)
        XCTAssertEqual(applied.bytes, summed)
        XCTAssertFalse(applied.estimated)
        XCTAssertEqual(DownloadOffers.applyingPlaylistBytes(seed, playlistBytes: 0).estimated, true)
    }

    func testSavedLibraryWithoutRequestStillDecodes() throws {
        let json = """
        {"id":"1","permalink":"v1","title":"T","watchURL":"https://rumble.com/v1","disposition":"downloadable","status":"paused","progress":0.25,"bytesWritten":10,"bytesExpected":40,"attemptCount":0,"segmentTotal":4,"segmentDone":1,"updatedAt":"2026-11-11T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(VideoRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.status, .paused)
        XCTAssertNil(record.request)
        XCTAssertEqual(record.bytesPerSecond, 0)
        XCTAssertEqual(record.segmentDone, 1)
        XCTAssertNil(record.savedQuality)
        XCTAssertFalse(record.watched)
        XCTAssertNil(record.queuedAt)
        XCTAssertFalse(record.isStream)
    }

    func testFuentesTabHidesManualDownloadsFromOtherChannels() throws {
        var feed = try sampleRecord(status: "catalogued")
        XCTAssertTrue(FuentesFeed.shows(feed))
        feed.manuallyAdded = true
        feed.channelName = "Nicholas J. Fuentes"
        XCTAssertTrue(FuentesFeed.shows(feed))
        feed.channelName = "Someone Else"
        feed.watchURL = "https://rumble.com/vother.html"
        XCTAssertFalse(FuentesFeed.shows(feed))
        feed.channelName = "YouTube"
        feed.watchURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
        XCTAssertFalse(FuentesFeed.shows(feed))
        feed.manuallyAdded = false
        XCTAssertTrue(FuentesFeed.shows(feed))
    }

    func testLivestreamPageKeepsALiveStream() {
        let html = """
        <html><head><link rel="canonical" href="https://rumble.com/c/nickjfuentes/livestreams"></head>
        <body><script type="application/json">{"items":[{"object_type":"video","id":"99","permalink_id":"vlive1","title":"Live Stream","url":"https://rumble.com/vlive1.html","live":true,"livestream_status":"live","by":{"name":"Nicholas J. Fuentes","url":"https://rumble.com/c/nickjfuentes"}}]}</script></body></html>
        """
        let live = ListingParser.parse(html: html, pageURL: Channel.livePage)
        XCTAssertEqual(live.items.map(\.title), ["Live Stream"])
        XCTAssertEqual(live.items.first?.disposition, .live)
        XCTAssertEqual(live.items.first?.isStream, true)
        let videos = ListingParser.parse(html: html, pageURL: Channel.videosPage)
        XCTAssertTrue(videos.items.isEmpty)
    }

    func testQualityAndCompletedRoundTrip() throws {
        var record = try sampleRecord(status: "downloaded")
        record.watched = true
        record.playbackSeconds = 40
        record.savedQuality = SavedQuality(
            height: 1080,
            label: "1080p",
            source: SavedQuality.rumbleProgressive,
            container: "mp4",
            bitrate: 4_000_000,
            fileBytes: 80_000_000,
            downloadedAt: Date(timeIntervalSince1970: 1_764_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let again = try decoder.decode(VideoRecord.self, from: encoder.encode(record))
        XCTAssertTrue(again.watched)
        XCTAssertEqual(again.playbackSeconds, 40)
        XCTAssertEqual(again.savedQuality?.height, 1080)
        XCTAssertEqual(again.savedQuality?.label, "1080p")
        XCTAssertEqual(again.savedQuality?.source, SavedQuality.rumbleProgressive)
        XCTAssertEqual(again.savedQuality?.container, "mp4")
        XCTAssertEqual(again.savedQuality?.bitrate, 4_000_000)
        XCTAssertEqual(again.savedQuality?.fileBytes, 80_000_000)
        var hidden = Settings()
        hidden.completedOnPlayer = false
        XCTAssertFalse(hidden.showsCompleted(on: .player))
        XCTAssertTrue(hidden.showsCompleted(on: .videos))
        hidden.completedHidden = true
        XCTAssertFalse(hidden.showsCompleted(on: .videos))
    }

    func testAppGroupCleansTrailingDotAndDetectsHostProfile() {
        XCTAssertEqual(AppGroup.clean("group.com.local.fuentesarchive."), "group.com.local.fuentesarchive")
        XCTAssertNil(AppGroup.clean("group.com.local.fuentesarchive.$(TEAM_ID)"))
        XCTAssertNil(AppGroup.clean("group.com.SideStore.SideStore.3RXRHWMP6P"))
        XCTAssertEqual(AppGroup.tidy("group.com.SideStore.SideStore.3RXRHWMP6P."), "group.com.SideStore.SideStore.3RXRHWMP6P")
        XCTAssertEqual(
            AppGroup.hostInstallNote(profileGroups: ["group.com.SideStore.SideStore.3RXRHWMP6P"], applicationIDs: []),
            "Profile grants SideStore's group. The app and widget try that container before group.com.local.fuentesarchive.<team>."
        )
        XCTAssertNil(AppGroup.hostInstallNote(profileGroups: ["group.com.local.fuentesarchive"], applicationIDs: ["TEAM.com.local.fuentesarchive"]))
    }

    func testTransferTextAndQualityLabel() {
        XCTAssertEqual(SnapshotBytes.progress(written: 35 * 1024 * 1024, expected: 102 * 1024 * 1024), "35/102 MB")
        XCTAssertEqual(SnapshotBytes.progress(written: 12 * 1024 * 1024, expected: 0), "12 MB")
        XCTAssertEqual(SnapshotBytes.progress(written: 0, expected: 0), "")
        XCTAssertEqual(QualityLabel.display("0p MP4"), nil)
        XCTAssertEqual(QualityLabel.display("720p MP4"), "720p")
        XCTAssertEqual(QualityLabel.display("Audio only"), "Audio")
    }

    func testLibraryEditWritesTheStructBack() throws {
        let record = try sampleRecord(status: "downloaded")
        var videos = [record.id: record]
        LibraryEdit.update(&videos, record.id) { $0.status = .catalogued }
        XCTAssertEqual(videos[record.id]?.status, .catalogued)
        XCTAssertEqual(videos[record.id]?.title, "T")
    }

    func testBackupRoundTripKeepsPlaybackAndDropsMissingFiles() throws {
        var state = LibraryState()
        state.lastSync = Date(timeIntervalSince1970: 1_700_000_000)
        state.settings.autoAudioOnly = true
        state.settings.maxConcurrent = 3
        let saved = try sampleRecord(status: "downloaded")
        var withPlayback = saved
        withPlayback.playbackSeconds = 42.5
        withPlayback.watched = true
        withPlayback.relativePath = "Videos/one.mp4"
        state.videos[saved.id] = withPlayback
        let payload = try ArchiveTransfer.parse(try ArchiveTransfer.exportData(state))
        XCTAssertEqual(payload.schema, 1)
        XCTAssertEqual(payload.lastSync, state.lastSync)
        XCTAssertTrue(payload.settings.autoAudioOnly)
        XCTAssertEqual(payload.videos.first?.playbackSeconds, 42.5)
        XCTAssertEqual(payload.videos.first?.watched, true)
        XCTAssertTrue(ArchiveTransfer.imported(withPlayback, fileOnDisk: false, partialOnDisk: false).watched)
        let missing = ArchiveTransfer.imported(withPlayback, fileOnDisk: false, partialOnDisk: false)
        XCTAssertEqual(missing.status, .catalogued)
        XCTAssertNil(missing.relativePath)
        var active = withPlayback
        active.status = .downloading
        active.relativePath = nil
        XCTAssertEqual(ArchiveTransfer.imported(active, fileOnDisk: false, partialOnDisk: true).status, .paused)
        XCTAssertEqual(ArchiveTransfer.imported(active, fileOnDisk: false, partialOnDisk: false).status, .catalogued)
    }

    private func sampleRecord(status: String) throws -> VideoRecord {
        let json = """
        {"id":"1","permalink":"v1","title":"T","watchURL":"https://rumble.com/v1","disposition":"downloadable","status":"\(status)","progress":1,"bytesWritten":10,"bytesExpected":10,"attemptCount":0,"segmentTotal":0,"segmentDone":0,"updatedAt":"2026-11-11T00:00:00Z","playbackSeconds":0}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(VideoRecord.self, from: Data(json.utf8))
    }

    func testRumbleLinkAcceptsVideosAndRejectsChannels() {
        let watch = RumbleLink.parse("https://rumble.com/v7i5j76-nick-fuentes.html?e9s=src")
        guard case let .success(parsed) = watch else {
            XCTFail("expected a video link")
            return
        }
        XCTAssertEqual(parsed.permalink, "v7i5j76")
        XCTAssertEqual(parsed.watch.host, "rumble.com")
        let embed = RumbleLink.parse("rumble.com/embed/v7i5j76/")
        guard case let .success(embedded) = embed else {
            XCTFail("expected an embed link")
            return
        }
        XCTAssertEqual(embedded.permalink, "v7i5j76")
        XCTAssertTrue(embedded.watch.absoluteString.hasSuffix("/embed/v7i5j76/"), embedded.watch.absoluteString)
        XCTAssertEqual(Self.linkFailure(RumbleLink.parse("")), .empty)
        XCTAssertEqual(Self.linkFailure(RumbleLink.parse("https://example.com/v1")), .notRumble)
        XCTAssertEqual(Self.linkFailure(RumbleLink.parse("https://rumble.com/c/nickjfuentes/videos")), .notVideo)
    }

    private static func linkFailure(_ result: Result<RumbleLink.Parsed, RumbleLink.LinkError>) -> RumbleLink.LinkError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    func testManualVideosAreNotDuplicatesOrAutoDeleted() throws {
        var channel = try sampleRecord(status: "downloaded")
        channel.permalink = "v7i5j76"
        channel.watchURL = "https://rumble.com/v7i5j76-nick.html"
        channel.relativePath = "Videos/channel.mp4"
        channel.updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        var videos = [channel.id: channel]
        XCTAssertEqual(ArchiveMatch.existingID(in: videos, id: "v7i5j76", permalink: "v7i5j76", watch: "https://rumble.com/embed/v7i5j76/"), channel.id)
        var manual = channel
        manual.id = "manual"
        manual.manuallyAdded = true
        manual.relativePath = "Videos/one.mp4"
        manual.duration = 100
        manual.playbackSeconds = 95
        var settings = Settings()
        settings.deleteWatched = true
        settings.deleteAfterDays = 1
        let remove = Retention.removable([channel, manual], settings: settings, now: Date(timeIntervalSince1970: 1_760_000_000))
        XCTAssertEqual(remove, [channel.id])
        XCTAssertFalse(remove.contains(manual.id))
    }

    func testPlaybackSettingsSurviveExportAndOldBackups() throws {
        let old = try JSONDecoder().decode(Settings.self, from: Data("{\"wifiOnly\":false}".utf8))
        XCTAssertFalse(old.wifiOnly)
        XCTAssertTrue(old.backgroundAudio)
        XCTAssertTrue(old.autoPictureInPicture)
        XCTAssertEqual(old.skipSeconds, 15)
        XCTAssertTrue(old.pauseOnDisconnect)
        XCTAssertTrue(old.resumeAfterInterruption)
        XCTAssertTrue(old.rememberPlayback)
        XCTAssertEqual(old.playbackSpeed, 1)
        var changed = old
        changed.backgroundAudio = false
        changed.autoPictureInPicture = false
        changed.skipSeconds = 30
        changed.pauseOnDisconnect = false
        changed.resumeAfterInterruption = false
        changed.rememberPlayback = false
        changed.playbackSpeed = 1.5
        let data = try JSONEncoder().encode(changed)
        let again = try JSONDecoder().decode(Settings.self, from: data)
        XCTAssertFalse(again.backgroundAudio)
        XCTAssertFalse(again.autoPictureInPicture)
        XCTAssertEqual(again.skipSeconds, 30)
        XCTAssertFalse(again.pauseOnDisconnect)
        XCTAssertFalse(again.resumeAfterInterruption)
        XCTAssertFalse(again.rememberPlayback)
        XCTAssertEqual(again.playbackSpeed, 1.5)
        let odd = try JSONDecoder().decode(Settings.self, from: Data("{\"skipSeconds\":7,\"playbackSpeed\":9}".utf8))
        XCTAssertEqual(odd.skipSeconds, 15)
        XCTAssertEqual(odd.playbackSpeed, 1)
    }

    func testYouTubeLinksAndProgressiveChoice() {
        XCTAssertEqual(YouTubeLink.videoID(in: "https://www.youtube.com/watch?v=jNQXAC9IVRw"), "jNQXAC9IVRw")
        XCTAssertEqual(YouTubeLink.videoID(in: "https://youtu.be/jNQXAC9IVRw"), "jNQXAC9IVRw")
        XCTAssertEqual(YouTubeLink.videoID(in: "https://www.youtube.com/shorts/jNQXAC9IVRw"), "jNQXAC9IVRw")
        XCTAssertNil(YouTubeLink.videoID(in: "https://rumble.com/v7i5j76-nick.html"))
        let offers = [
            YouTubeOffer(height: 1080, progressive: true, hasAudio: true, hasVideo: true, ext: "mp4", native: true),
            YouTubeOffer(height: 720, progressive: true, hasAudio: true, hasVideo: true, ext: "mp4", native: true),
            YouTubeOffer(height: 1080, progressive: false, hasAudio: false, hasVideo: true, ext: "webm", native: false)
        ]
        XCTAssertEqual(YouTubePicker.index(of: offers, capHeight: 720), 1)
        XCTAssertEqual(YouTubePicker.index(of: offers, capHeight: nil), 0)
        let choices = [
            sampleChoice(height: 1080),
            sampleChoice(height: 720),
            sampleChoice(height: 360)
        ]
        XCTAssertEqual(QualityDefault.closestID(in: choices, capHeight: 720), "720")
        XCTAssertEqual(QualityDefault.closestID(in: choices, capHeight: 480), "360")
        XCTAssertEqual(QualityDefault.closestID(in: choices, capHeight: nil), "1080")
        XCTAssertNil(QualityDefault.closestID(in: [], capHeight: 720))
    }

    func testShortRumbleSamplePicksOneProgressiveFile() {
        let small = Variant(kind: "mp4", height: 360, bitrate: 400, size: 80_000_000, url: "https://example.com/short.mp4", timeline: false, audioOnly: false)
        let huge = Variant(kind: "mp4", height: 1080, bitrate: 4000, size: 800_000_000, url: "https://example.com/long.mp4", timeline: false, audioOnly: false)
        let playlist = Variant(kind: "hls", height: 360, bitrate: 400, size: 1_000_000, url: "https://example.com/playlist.m3u8", timeline: false, audioOnly: false)
        XCTAssertEqual(RumbleSamplePick.progressiveFile(in: [huge, playlist, small])?.url ?? "", small.url)
        let tar = Variant(kind: "tar", height: 240, bitrate: 200, size: 0, url: "https://example.com/clip.mp4", timeline: false, audioOnly: false)
        XCTAssertEqual(RumbleSamplePick.progressiveFile(in: [playlist, tar])?.url ?? "", tar.url)
        XCTAssertNil(RumbleSamplePick.progressiveFile(in: [playlist]))
        XCTAssertEqual(RumbleSamplePick.playlist(in: [playlist])?.url ?? "", playlist.url)
        var header = Data([0, 0, 0, 0x18])
        header.append(Data("ftypisom".utf8))
        XCTAssertTrue(RumbleSamplePick.containsFtyp(header))
        XCTAssertFalse(RumbleSamplePick.containsFtyp(Data("not a movie".utf8)))
    }

    func testResumedTransferDoesNotDoubleCountOrPassOneHundredPercent() {
        let resumed = TransferProgress.reconcile(taskWritten: 400, taskExpected: 600, status: 206, contentLength: 600, contentRange: "bytes 1000-1599/2000")
        XCTAssertEqual(resumed.expected, 2000)
        XCTAssertEqual(resumed.written, 1400)
        let alreadyIncluded = TransferProgress.reconcile(taskWritten: 1500, taskExpected: 2000, status: 206, contentLength: 500, contentRange: "bytes 1000-1499/2000")
        XCTAssertEqual(alreadyIncluded.written, 1500)
        let full = TransferProgress.reconcile(taskWritten: 2500, taskExpected: 2000, status: 200, contentLength: 2000, contentRange: nil)
        XCTAssertEqual(full.written, 2000)
        XCTAssertEqual(full.expected, 2000)
    }

    func testYouTubeSizeEstimateUsesBitrateAndAdaptivePair() {
        XCTAssertEqual(YouTubeByteEstimate.fromBitrate(bitsPerSecond: 800_000, duration: 10), 1_000_000)
        XCTAssertEqual(YouTubeByteEstimate.pair(videoBitsPerSecond: 800_000, audioBitsPerSecond: 128_000, duration: 10), 1_160_000)
        XCTAssertNil(YouTubeByteEstimate.fromBitrate(bitsPerSecond: 0, duration: 10))
        XCTAssertEqual(YouTubeArchive.lengthSeconds(in: "{\"lengthSeconds\":\"19\"}"), 19)
    }

    func testLogRedactionDropsSignedQuery() {
        XCTAssertEqual(LogRedaction.url("https://cdn.example/file.mp4?sig=secret"), "https://cdn.example/file.mp4")
        XCTAssertFalse(LogRedaction.text("GET https://cdn.example/a?token=1 done").contains("token"))
    }

    func testVisiblePlaybackKeepsVideoTracksEnabled() {
        XCTAssertTrue(VideoPresentation.shouldEnable(mediaType: .video))
        XCTAssertTrue(VideoPresentation.shouldEnable(mediaType: .muxed))
        XCTAssertTrue(VideoPresentation.shouldEnable(mediaType: nil))
        XCTAssertFalse(VideoPresentation.shouldEnable(mediaType: .audio))
    }

    func testWatchedMarkStaysInsideTheLastTwoMinutes() {
        XCTAssertFalse(WatchMark.reached(seconds: 10, itemDuration: 3600, catalogDuration: nil, finished: false))
        XCTAssertTrue(WatchMark.reached(seconds: 3500, itemDuration: 3600, catalogDuration: nil, finished: false))
        XCTAssertTrue(WatchMark.reached(seconds: 1, itemDuration: 0, catalogDuration: 90, finished: false))
        XCTAssertTrue(WatchMark.reached(seconds: 12, itemDuration: 0, catalogDuration: nil, finished: true))
        XCTAssertFalse(WatchMark.reached(seconds: 0, itemDuration: 30, catalogDuration: nil, finished: false))
    }

    func testAppGroupCandidatesIncludeSignedGroupIDs() {
        let binary = Data("entitlement group.ABCDE12345.com.local.fuentesarchive end".utf8)
        let ids = AppGroup.candidateIDs(provisionData: [], binaryData: [binary], plistGroups: [AppGroup.fallback])
        XCTAssertEqual(ids.first ?? "", "group.ABCDE12345.com.local.fuentesarchive")
        XCTAssertTrue(ids.contains(AppGroup.fallback))
        XCTAssertTrue(ids.contains("group.ABCDE12345.com.local.fuentesarchive"))
        let sidestore = AppGroup.candidateIDs(
            provisionData: [],
            binaryData: [],
            plistGroups: [],
            bundleIDs: ["com.local.fuentesarchive.3RXRHWMP6P"]
        )
        XCTAssertTrue(sidestore.contains("group.com.local.fuentesarchive"))
        XCTAssertTrue(sidestore.contains("group.3RXRHWMP6P.com.local.fuentesarchive"))
        XCTAssertTrue(sidestore.contains("group.com.local.fuentesarchive.3RXRHWMP6P"))
        let profile = """
        junk<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Entitlements</key>
          <dict>
            <key>com.apple.security.application-groups</key>
            <array><string>group.com.SideStore.SideStore.3RXRHWMP6P</string></array>
          </dict>
        </dict></plist>tail
        """
        let granted = AppGroup.candidateIDs(
            provisionData: [Data(profile.utf8)],
            binaryData: [Data("signed group.com.SideStore.SideStore.3RXRHWMP6P end".utf8)],
            plistGroups: [AppGroup.fallback],
            bundleIDs: ["com.local.fuentesarchive.3RXRHWMP6P"]
        )
        XCTAssertEqual(granted.first, "group.com.SideStore.SideStore.3RXRHWMP6P")
        XCTAssertTrue(granted.contains("group.com.local.fuentesarchive"))
        XCTAssertTrue(granted.contains("group.com.local.fuentesarchive.3RXRHWMP6P"))
        XCTAssertLessThan(granted.firstIndex(of: "group.com.SideStore.SideStore.3RXRHWMP6P") ?? 99, granted.firstIndex(of: AppGroup.fallback) ?? 0)
        let permitted = [
            "com.local.fuentesarchive.3RXRHWMP6P.refresh",
            "com.local.fuentesarchive.3RXRHWMP6P.processing",
            "com.local.fuentesarchive.3RXRHWMP6P.continued"
        ]
        XCTAssertEqual(BackgroundTaskIDs.identifier(withSuffix: "refresh", in: permitted), permitted[0])
        XCTAssertEqual(BackgroundTaskIDs.identifier(withSuffix: "continued", in: permitted), permitted[2])
        XCTAssertNil(BackgroundTaskIDs.identifier(withSuffix: "refresh", in: ["com.example.other"]))
    }

    func testCodeSignatureEntitlementsGroup() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>com.apple.security.application-groups</key>
        <array><string>group.com.local.fuentesarchive.3RXRHWMP6P</string></array>
        </dict></plist>
        """
        let plist = Data(xml.utf8)
        var entitlements = Data([0xfa, 0xde, 0x71, 0x71])
        var length = UInt32(8 + plist.count).bigEndian
        entitlements.append(Data(bytes: &length, count: 4))
        entitlements.append(plist)
        var blob = Data([0xfa, 0xde, 0x0c, 0xc0])
        var total = UInt32(20 + entitlements.count).bigEndian
        blob.append(Data(bytes: &total, count: 4))
        var count = UInt32(1).bigEndian
        blob.append(Data(bytes: &count, count: 4))
        var slot = UInt32(5).bigEndian
        blob.append(Data(bytes: &slot, count: 4))
        var offset = UInt32(20).bigEndian
        blob.append(Data(bytes: &offset, count: 4))
        blob.append(entitlements)
        XCTAssertEqual(AppGroup.groupsInSignature(blob) ?? [], ["group.com.local.fuentesarchive.3RXRHWMP6P"])
    }

    func testYouTubeDecodeErrorIncludesTheMissingKey() {
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        let error = DecodingError.keyNotFound(
            Key(stringValue: "streamingData")!,
            DecodingError.Context(codingPath: [] as [any CodingKey], debugDescription: "No value associated")
        )
        let text = YouTubeErrors.describe(error)
        XCTAssertTrue(text.contains("streamingData"))
        XCTAssertTrue(text.contains("No value associated"))
    }

    private func sampleChoice(height: Int) -> DownloadChoice {
        DownloadChoice(
            id: "\(height)",
            title: "\(height)p",
            detail: "MP4",
            height: height,
            audioOnly: false,
            container: "mp4",
            kind: "mp4",
            url: "https://example.com/\(height).mp4",
            bitrate: 0,
            bytes: 0,
            estimated: false
        )
    }

    func testMissingFileDropsStaleQualityAndThemeDefaults() throws {
        var saved = try sampleRecord(status: "downloaded")
        saved.qualityLabel = "480p"
        saved.relativePath = "Videos/missing.mp4"
        let missing = ArchiveTransfer.imported(saved, fileOnDisk: false, partialOnDisk: false)
        XCTAssertNil(missing.qualityLabel)
        XCTAssertNil(missing.relativePath)
        XCTAssertEqual(missing.status, .catalogued)
        let present = ArchiveTransfer.imported(saved, fileOnDisk: true, partialOnDisk: false)
        XCTAssertEqual(present.qualityLabel, "480p")
        XCTAssertEqual(present.status, .downloaded)
        let old = try JSONDecoder().decode(Settings.self, from: Data("{\"wifiOnly\":false}".utf8))
        XCTAssertEqual(old.appearance, .dark)
        XCTAssertFalse(old.wifiOnly)
    }

    func testBackupSchemaRejectsUnknownVersions() throws {
        let bad = Data("{\"schema\":9}".utf8)
        XCTAssertThrowsError(try ArchiveTransfer.parse(bad))
        var state = LibraryState()
        state.settings.autoAudioOnly = true
        state.settings.maxConcurrent = 3
        let data = try ArchiveTransfer.exportData(state)
        let payload = try ArchiveTransfer.parse(data)
        XCTAssertEqual(payload.schema, 1)
        XCTAssertTrue(payload.settings.autoAudioOnly)
        XCTAssertEqual(payload.settings.maxConcurrent, 3)
    }

    func testAutoPolicyKeepsNewestAfterTheCutoff() {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let mid = Date(timeIntervalSince1970: 1_730_000_000)
        let newest = Date(timeIntervalSince1970: 1_760_000_000)
        let items = [
            AutoPolicy.Candidate(id: "old", published: older),
            AutoPolicy.Candidate(id: "mid", published: mid),
            AutoPolicy.Candidate(id: "new", published: newest),
            AutoPolicy.Candidate(id: "undated", published: nil)
        ]
        XCTAssertEqual(
            AutoPolicy.choose(items, newerThan: mid, newestCount: 0),
            ["new", "mid"]
        )
        XCTAssertEqual(
            AutoPolicy.choose(items, newerThan: nil, newestCount: 1),
            ["new"]
        )
        XCTAssertEqual(
            AutoPolicy.choose(items, newerThan: mid, newestCount: 1),
            ["new"]
        )
    }

    func testAbsoluteSyncTimeUsesLocalClockFormat() throws {
        var parts = DateComponents()
        parts.calendar = Calendar(identifier: .gregorian)
        parts.timeZone = TimeZone(secondsFromGMT: 0)
        parts.year = 2026
        parts.month = 11
        parts.day = 11
        parts.hour = 20
        parts.minute = 21
        let date = try XCTUnwrap(parts.date)
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(Format.absolute(date, timeZone: zone), "2026-11-11 8:21 PM")
    }

    func testNewAutoSettingsDefaultWhenMissing() throws {
        let settings = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.checkIntervalMinutes, 15)
        XCTAssertFalse(settings.autoAudioOnly)
        XCTAssertFalse(settings.autoDownload)
        XCTAssertFalse(settings.autoDownloadVideos)
        XCTAssertFalse(settings.autoDownloadStreams)
        let upgraded = try JSONDecoder().decode(Settings.self, from: Data("{\"autoDownload\":true}".utf8))
        XCTAssertTrue(upgraded.autoDownload)
        XCTAssertFalse(upgraded.autoDownloadVideos)
        XCTAssertFalse(upgraded.autoDownloadStreams)
        XCTAssertNil(settings.autoNewerThan)
        XCTAssertEqual(settings.autoNewestCount, 0)
        XCTAssertEqual(settings.maxConcurrent, 2)
        XCTAssertFalse(settings.deleteWatched)
        XCTAssertEqual(settings.deleteAfterDays, 0)
        XCTAssertEqual(settings.storageCapGB, 0)
        XCTAssertTrue(settings.notifyOnNew)
        XCTAssertEqual(settings.appearance, .dark)
        XCTAssertFalse(settings.completedHidden)
        XCTAssertTrue(settings.showsCompleted(on: .videos))
        XCTAssertTrue(settings.showsCompleted(on: .downloads))
        XCTAssertTrue(settings.showsCompleted(on: .player))
    }

    func testAllocatedSizeReadsTheFileOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("disk-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("clip.bin")
        let payload = Data(repeating: 7, count: 2048)
        try payload.write(to: file)
        let measured = DiskUsage.treeBytes(folder)
        XCTAssertGreaterThanOrEqual(measured, 2048)
        try? FileManager.default.removeItem(at: folder)
    }

    func testProvisionGroupIDAndSnapshotRoundTrip() throws {
        let provision = """
        junk<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Entitlements</key>
          <dict>
            <key>com.apple.security.application-groups</key>
            <array><string>group.TEAM.com.local.fuentesarchive</string></array>
          </dict>
        </dict></plist>tail
        """
        XCTAssertEqual(AppGroup.groupIDs(inProvision: Data(provision.utf8)), ["group.TEAM.com.local.fuentesarchive"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var snapshot = ArchiveSnapshot.empty
        snapshot.videoCount = 3
        snapshot.activeTitle = "Alex Jones"
        snapshot.videos = [SnapshotVideo(id: "v1", title: "Alex Jones", published: nil, duration: 10, isAudio: false, hasThumbnail: false)]
        try SnapshotStore.write(snapshot, to: root)
        let loaded = SnapshotStore.read(from: root)
        XCTAssertEqual(loaded.videoCount, 3)
        XCTAssertEqual(loaded.activeTitle, "Alex Jones")
        XCTAssertEqual(loaded.videos.map(\.id), ["v1"])
        try? FileManager.default.removeItem(at: root)
    }

    private func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: ArchiveTests.self).url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func json(_ name: String) throws -> [String: Any] {
        let text = try fixture(name)
        let data = Data(text.utf8)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
