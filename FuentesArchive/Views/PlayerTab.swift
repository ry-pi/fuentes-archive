import AVKit
import SwiftUI

struct PlayerTab: View {
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var sort: LibrarySort = .newest
    @State private var selected: VideoRecord?
    @State private var shareURL: URL?
    @AppStorage("playerGrid") private var grid = false

    private var rows: [VideoRecord] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = model.playable().filter { video in
            needle.isEmpty || video.title.localizedCaseInsensitiveContains(needle)
        }
        return LibrarySort.ordered(filtered, sort)
    }

    var body: some View {
        Group {
            if grid {
                gridBody
            } else {
                listBody
            }
        }
        .navigationTitle("Player")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search titles")
        .archiveChrome()
        .toolbar(content: playerToolbar)
        .fullScreenCover(item: $selected) { video in
            ArchivePlayer(video: video)
        }
        .onChange(of: selected?.id) { _, id in
            PlaybackCenter.shared.playerPresented = id != nil
        }
        .onChange(of: model.pendingPlayID) { _, id in
            guard let id else { return }
            guard let video = model.video(id) else {
                model.pendingPlayID = nil
                PlaybackCenter.shared.stopAndClear()
                return
            }
            selected = video
            model.pendingPlayID = nil
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                ShareSheet(url: shareURL)
            }
        }
    }

    private var listBody: some View {
        List {
            if rows.isEmpty {
                emptyPlayer
                    .listRowBackground(Color.clear)
            } else {
                ForEach(rows) { video in
                    PlayerRow(video: video) { selected = video }
                        .contextMenu { completedMenu(video, model: model) }
                        .listRowBackground(Theme.card)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { model.deleteFile(video.id) } label: {
                                Label("Delete file", systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if video.fileURL != nil {
                                Button { shareURL = video.fileURL } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                                .tint(Theme.gold)
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
    }

    private var gridBody: some View {
        ScrollView {
            if rows.isEmpty {
                emptyPlayer
                    .padding(.top, 48)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 16) {
                    ForEach(rows) { video in
                        Button { selected = video } label: {
                            PlayerGridCell(video: video)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { completedMenu(video, model: model) }
                    }
                }
                .padding(16)
            }
        }
        .background(Theme.background)
    }

    private var emptyPlayer: some View {
        ContentUnavailableView(
            "Nothing to play yet",
            systemImage: "headphones",
            description: Text("Finished downloads show up here. Queued, partial, and failed items stay on the Downloads tab.")
        )
    }

    @ToolbarContentBuilder
    private func playerToolbar() -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { grid.toggle() } label: {
                Image(systemName: grid ? "list.bullet" : "square.grid.2x2")
            }
            .accessibilityLabel(grid ? "List view" : "Grid view")
            SortMenu(sort: $sort)
        }
    }
}

struct PlayerGridCell: View {
    @EnvironmentObject private var model: AppModel
    let video: VideoRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                AsyncImage(url: video.thumbnailURL.flatMap(URL.init(string:))) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    default: Theme.line
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 6) {
                    Text(video.isAudio ? "Audio" : "Video")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.gold.opacity(0.18))
                        .foregroundStyle(Theme.gold)
                        .clipShape(Capsule())
                    if video.watched && model.settings.showsCompleted(on: .player) {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.gold)
                            .accessibilityLabel("Completed")
                    }
                }
                .padding(6)
            }
            Text(video.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(playerMeta(video))
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .lineLimit(3)
        }
    }
}

struct PlayerLayerHost: UIViewRepresentable {
    var player: AVPlayer
    var pip: PiPController
    var automatic: Bool
    var displayToken: Int

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.isOpaque = true
        attach(view)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        _ = displayToken
        attach(view)
    }

    private func attach(_ view: PlayerLayerView) {
        guard let layer = view.playerLayer else { return }
        view.boundPlayer = player
        layer.player = player
        layer.videoGravity = .resizeAspect
        layer.frame = view.bounds
        VideoPresentation.enableTracks(on: player)
        view.setNeedsLayout()
        view.onAttachPiP = { [pip, automatic] ready in
            pip.attach(layer: ready, automatic: automatic)
        }
        if view.window != nil {
            pip.attach(layer: layer, automatic: automatic)
        }
    }
}

final class PlayerLayerView: UIView {
    weak var boundPlayer: AVPlayer?
    var onAttachPiP: ((AVPlayerLayer) -> Void)?
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let playerLayer else { return }
        playerLayer.frame = bounds
        if let boundPlayer, playerLayer.player !== boundPlayer {
            playerLayer.player = boundPlayer
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let playerLayer else { return }
        if let boundPlayer { playerLayer.player = boundPlayer }
        playerLayer.frame = bounds
        VideoPresentation.enableTracks(on: boundPlayer)
        onAttachPiP?(playerLayer)
    }

    override var intrinsicContentSize: CGSize { CGSize(width: 320, height: 180) }
}

struct PiPButton: View {
    @ObservedObject var pip: PiPController

    var body: some View {
        Button { pip.toggle() } label: {
            Image(systemName: pip.active ? "pip.exit" : "pip.enter")
                .padding(10)
                .background(.black.opacity(0.55))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture in Picture")
    }
}

struct PlayerRow: View {
    @EnvironmentObject private var model: AppModel
    let video: VideoRecord
    var play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Text(playerMeta(video))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                        if video.watched && model.settings.showsCompleted(on: .player) {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Theme.gold)
                                .accessibilityLabel("Completed")
                        }
                    }
                }
                Spacer(minLength: 8)
                Text(video.isAudio ? "Audio" : "Video")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.gold.opacity(0.18))
                    .foregroundStyle(Theme.gold)
                    .clipShape(Capsule())
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

func playerMeta(_ video: VideoRecord) -> String {
    var parts = [Format.relative(video.published), Format.clock(video.duration)]
    if let quality = QualityLabel.display(video.qualityLabel) ?? video.savedQuality?.label {
        parts.append(quality)
    }
    if let url = video.fileURL, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        parts.append(Format.bytes(Int64(size)))
    }
    if video.manuallyAdded { parts.append("Added") }
    if video.playbackSeconds > 3 { parts.append("Resume \(Format.clock(video.playbackSeconds))") }
    return parts.filter { !$0.isEmpty }.joined(separator: " · ")
}

struct ArchivePlayer: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let video: VideoRecord
    @StateObject private var engine: PlayingItem

    init(video: VideoRecord) {
        self.video = video
        _engine = StateObject(wrappedValue: PlaybackCenter.shared.adopt(video))
    }

    private var current: VideoRecord { model.video(video.id) ?? video }

    var body: some View {
        Group {
            if current.fileURL == nil {
                missing
            } else if current.isAudio {
                audioBody
            } else {
                videoBody
            }
        }
        .preferredColorScheme(Theme.appearance.colorScheme)
        .onAppear {
            PlaybackCenter.shared.showPlayer()
            engine.interfaceVisible = true
            guard video.fileURL != nil else { return }
            engine.onPosition = { seconds, duration, finished in
                model.rememberPlayback(video.id, seconds: seconds, duration: duration, finished: finished)
            }
            engine.pip.onStop = { [weak engine] in
                guard let engine else { return }
                if !engine.interfaceVisible {
                    PlaybackCenter.shared.stopAndClear()
                }
            }
            engine.pip.onRestore = { [weak engine] in
                engine?.restoreVisibleVideo()
            }
            engine.start()
            engine.restoreVisibleVideo()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                if !model.settings.backgroundAudio {
                    engine.setBackgroundHold(false)
                }
                engine.restoreVisibleVideo()
            } else if phase == .background, !model.settings.backgroundAudio, !engine.pip.active {
                engine.setBackgroundHold(true)
            }
        }
        .onChange(of: model.settings.backgroundAudio) { _, enabled in
            engine.applyBackgroundPolicy(enabled)
        }
        .onDisappear {
            engine.interfaceVisible = false
            if PlaybackCenter.shared.backgrounded { return }
            if scenePhase == .active, !engine.pip.active {
                PlaybackCenter.shared.stopAndClear()
            }
        }
    }

    private var missing: some View {
        VStack(spacing: 12) {
            Text("This file is no longer on the phone.")
            Button("Close") { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private var videoBody: some View {
        VStack(spacing: 16) {
            ZStack(alignment: .top) {
                PlayerLayerHost(
                    player: engine.player,
                    pip: engine.pip,
                    automatic: model.settings.backgroundAudio && model.settings.autoPictureInPicture,
                    displayToken: engine.displayToken
                )
                    .frame(minHeight: 220)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black)
                HStack {
                    backgroundButton
                    PiPButton(pip: engine.pip)
                    Spacer()
                    closeButton
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) {
                Text(current.title)
                    .font(.headline)
                    .lineLimit(2)
                if current.watched && model.settings.showsCompleted(on: .player) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.gold)
                        .accessibilityLabel("Completed")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !engine.message.isEmpty {
                Text(engine.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
            }
            transport
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private var transport: some View {
        VStack(spacing: 12) {
            Slider(value: $engine.current, in: 0...max(engine.duration, 1)) { editing in
                engine.setScrubbing(editing)
            }
            .tint(Theme.gold)
            HStack {
                Text(Format.clock(engine.current))
                Spacer()
                Text(Format.clock(engine.duration > 0 ? engine.duration : video.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.muted)
            HStack(spacing: 28) {
                Button { engine.skip(-engine.skipAmount) } label: { Image(systemName: skipSymbol(seconds: model.settings.skipSeconds, forward: false)).font(.title2) }
                Button { engine.toggle() } label: {
                    Image(systemName: engine.playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Theme.gold)
                }
                Button { engine.skip(engine.skipAmount) } label: { Image(systemName: skipSymbol(seconds: model.settings.skipSeconds, forward: true)).font(.title2) }
            }
            .buttonStyle(.plain)
        }
    }

    private var audioBody: some View {
        VStack(spacing: 22) {
            HStack {
                backgroundButton
                closeButton
                Spacer()
                Button(speedText(engine.speed)) { engine.cycleSpeed() }
                    .buttonStyle(.bordered)
            }
            AsyncImage(url: video.thumbnailURL.flatMap(URL.init(string:))) { phase in
                if case let .success(image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "waveform")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.card)
                }
            }
            .frame(width: 220, height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            HStack(spacing: 8) {
                Text(current.title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                if current.watched && model.settings.showsCompleted(on: .player) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.gold)
                        .accessibilityLabel("Completed")
                }
            }
            if !engine.message.isEmpty {
                Text(engine.message)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
            }
            VStack(spacing: 6) {
                Slider(value: $engine.current, in: 0...max(engine.duration, 1)) { editing in
                    engine.setScrubbing(editing)
                }
                .tint(Theme.gold)
                HStack {
                    Text(Format.clock(engine.current))
                    Spacer()
                    Text(Format.clock(engine.duration > 0 ? engine.duration : video.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 28) {
                Button { engine.skip(-engine.skipAmount) } label: { Image(systemName: skipSymbol(seconds: model.settings.skipSeconds, forward: false)).font(.title2) }
                Button { engine.toggle() } label: {
                    Image(systemName: engine.playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(Theme.gold)
                }
                Button { engine.skip(engine.skipAmount) } label: { Image(systemName: skipSymbol(seconds: model.settings.skipSeconds, forward: true)).font(.title2) }
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private var backgroundButton: some View {
        Button {
            PlaybackCenter.shared.leavePlaying()
            dismiss()
        } label: {
            Image(systemName: "chevron.down")
                .padding(10)
                .background(.black.opacity(0.55))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Keep playing in the background")
    }

    private var closeButton: some View {
        Button {
            PlaybackCenter.shared.stopAndClear()
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .padding(10)
                .background(.black.opacity(0.55))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func speedText(_ speed: Float) -> String {
        if abs(speed - 1) < 0.01 { return "1x" }
        if abs(speed - 2) < 0.01 { return "2x" }
        return String(format: "%.2fx", speed)
    }

    private func skipSymbol(seconds: Int, forward: Bool) -> String {
        let base = forward ? "goforward" : "gobackward"
        switch seconds {
        case 10, 15, 30: return "\(base).\(seconds)"
        default: return base
        }
    }
}
