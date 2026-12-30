import SwiftUI
import UniformTypeIdentifiers

enum SettingsAccess {
    static func binding<Value>(_ model: AppModel, _ keyPath: WritableKeyPath<Settings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { newValue in model.updateSettings { $0[keyPath: keyPath] = newValue } }
        )
    }
}

struct AppearanceSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: SettingsAccess.binding(model, \.appearance)) {
                    ForEach(Appearance.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
            }
            Section {
                Toggle("Hide everywhere", isOn: SettingsAccess.binding(model, \.completedHidden))
                Toggle("Fuentes", isOn: SettingsAccess.binding(model, \.completedOnVideos))
                    .disabled(model.settings.completedHidden)
                Toggle("Downloads", isOn: SettingsAccess.binding(model, \.completedOnDownloads))
                    .disabled(model.settings.completedHidden)
                Toggle("Player", isOn: SettingsAccess.binding(model, \.completedOnPlayer))
                    .disabled(model.settings.completedHidden)
            } header: {
                Text("Completed checkmark")
            } footer: {
                Text("Choose which tabs show the red checkmark on a video you have finished or marked completed. Hide everywhere turns them all off.")
            }
            .listRowBackground(Theme.card)
        }
        .navigationTitle("Appearance")
        .archiveChrome()
    }
}

struct PlaybackSettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Background audio", isOn: SettingsAccess.binding(model, \.backgroundAudio))
                Toggle("Picture in Picture", isOn: SettingsAccess.binding(model, \.autoPictureInPicture))
                    .disabled(!model.settings.backgroundAudio)
                Picker("Skip interval", selection: SettingsAccess.binding(model, \.skipSeconds)) {
                    Text("10 seconds").tag(10 as Int)
                    Text("15 seconds").tag(15 as Int)
                    Text("30 seconds").tag(30 as Int)
                }
                Toggle("Pause when headphones disconnect", isOn: SettingsAccess.binding(model, \.pauseOnDisconnect))
                Toggle("Resume after interruptions", isOn: SettingsAccess.binding(model, \.resumeAfterInterruption))
                Toggle("Remember playback position", isOn: SettingsAccess.binding(model, \.rememberPlayback))
                Picker("Default speed", selection: SettingsAccess.binding(model, \.playbackSpeed)) {
                    Text("1×").tag(1.0 as Double)
                    Text("1.25×").tag(1.25 as Double)
                    Text("1.5×").tag(1.5 as Double)
                    Text("2×").tag(2.0 as Double)
                }
            }
            .listRowBackground(Theme.card)
        }
        .navigationTitle("Playback")
        .archiveChrome()
    }
}

struct LibrarySettings: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                NavigationLink("Storage") { StorageView() }
                Toggle("Delete after watching", isOn: SettingsAccess.binding(model, \.deleteWatched))
                Stepper(value: SettingsAccess.binding(model, \.deleteAfterDays), in: 0...365) {
                    Text(model.settings.deleteAfterDays == 0 ? "Keep files regardless of age" : "Delete files older than \(model.settings.deleteAfterDays) days")
                }
                Picker("Storage cap", selection: SettingsAccess.binding(model, \.storageCapGB)) {
                    Text("Off").tag(0)
                    Text("5 GB").tag(5)
                    Text("10 GB").tag(10)
                    Text("25 GB").tag(25)
                    Text("50 GB").tag(50)
                }
            } header: {
                Text("Storage")
            } footer: {
                Text("Watched, age, and cap rules do not remove videos you added from a link.")
            }
            .listRowBackground(Theme.card)
        }
        .navigationTitle("Library")
        .archiveChrome()
    }
}

struct SyncBackupSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var feedURL: URL?
    @State private var exportFile: ArchiveFile?
    @State private var exporting = false
    @State private var importing = false
    @State private var pendingImport: ArchiveTransfer.Payload?
    @State private var confirmImport = false
    @State private var importError: String?

    private var importMessage: String {
        let base = "Media files stay on this iPhone. Merge keeps videos already here. Replace swaps the list. Both replace every setting with the backup."
        guard let pendingImport else { return base }
        let mergeCount = model.missingRedownloadCount(pendingImport, replace: false)
        let replaceCount = model.missingRedownloadCount(pendingImport, replace: true)
        if mergeCount == 0 && replaceCount == 0 { return base }
        return base + " Merge will re-download \(mergeCount). Replace will re-download \(replaceCount)."
    }

    var body: some View {
        Form {
            Section {
                Button("Export library data") {
                    exportFile = ArchiveFile(data: model.exportData())
                    exporting = true
                }
                Button("Import library data") { importing = true }
                Button("Write a local RSS file") { feedURL = model.exportFeed() }
            } footer: {
                Text("The JSON keeps settings and video metadata. It does not include media files.")
            }
            .listRowBackground(Theme.card)
        }
        .navigationTitle("Sync & Backup")
        .archiveChrome()
        .sheet(isPresented: Binding(get: { feedURL != nil }, set: { if !$0 { feedURL = nil } })) {
            if let feedURL {
                ShareSheet(url: feedURL)
            }
        }
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: UTType.json, defaultFilename: "FuentesArchive-backup") { (result: Result<URL, Error>) in
            if case let .failure(error) = result { importError = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.json]) { (result: Result<URL, Error>) in
            switch result {
            case let .success(url):
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    pendingImport = try ArchiveTransfer.parse(Data(contentsOf: url))
                    confirmImport = true
                } catch {
                    importError = error.localizedDescription
                }
            case let .failure(error):
                importError = error.localizedDescription
            }
        }
        .confirmationDialog("Import archive data?", isPresented: $confirmImport, titleVisibility: .visible) {
            Button("Merge") {
                if let pendingImport { model.importArchive(pendingImport, replace: false) }
                pendingImport = nil
            }
            Button("Replace metadata", role: .destructive) {
                if let pendingImport { model.importArchive(pendingImport, replace: true) }
                pendingImport = nil
            }
            Button("Cancel", role: .cancel) { pendingImport = nil }
        } message: {
            Text(importMessage)
        }
        .alert("Could not import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }
}

struct DebugSettings: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var run = DebugRun()
    @State private var reports: [URL] = []
    @State private var shareURL: URL?
    @State private var viewing: String?
    @State private var logText = ""

    var body: some View {
        List {
            Section {
                Text("Version \(AppVersion.current)")
            }
            .listRowBackground(Theme.card)
            Section {
                Toggle("Verbose HTTP log", isOn: SettingsAccess.binding(model, \.verboseLog))
                NavigationLink("Background refresh log") { RefreshLogView() }
                NavigationLink("Debug log") { DebugLogView() }
            }
            .listRowBackground(Theme.card)
            Section {
                if logText.isEmpty {
                    Text("No YouTube errors yet.")
                        .foregroundStyle(Theme.muted)
                } else {
                    Text(logText)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
                Button("Copy YouTube log") {
                    UIPasteboard.general.string = YouTubeLog.text()
                }
                Button("Share YouTube log") { shareURL = YouTubeLog.fileURL() }
                Button("Clear YouTube log", role: .destructive) {
                    YouTubeLog.clear()
                    logText = ""
                }
            } header: {
                Text("YouTube errors")
            } footer: {
                Text("Each row is a timestamp, URL, video ID, stage, error, and YouTubeKit \(YouTubeKitPin.version).")
            }
            .listRowBackground(Theme.card)
            Section {
                Button(run.running ? "Running…" : "Run Debug Test") { Task { await run.start(model: model) } }
                    .disabled(run.running)
                ForEach(run.steps) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(step.title).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(step.state.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(step.state.color)
                        }
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Debug test")
            }
            .listRowBackground(Theme.card)
            Section {
                if reports.isEmpty {
                    Text("No reports yet.")
                        .foregroundStyle(Theme.muted)
                }
                ForEach(reports, id: \.path) { url in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(url.lastPathComponent)
                            .font(.subheadline)
                        HStack {
                            Button("View") { viewing = (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
                            Button("Share") { shareURL = url }
                            Button("Delete", role: .destructive) {
                                DebugReports.delete(url)
                                reload()
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            } header: {
                Text("Reports")
            }
            .listRowBackground(Theme.card)
        }
        .navigationTitle("Debug")
        .archiveChrome()
        .onAppear { reload() }
        .onChange(of: run.reportURL) { _, _ in reload() }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ShareSheet(url: shareURL) }
        }
        .sheet(isPresented: Binding(get: { viewing != nil }, set: { if !$0 { viewing = nil } })) {
            NavigationStack {
                ScrollView {
                    Text(viewing ?? "")
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .background(Theme.background)
                .navigationTitle("Report")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { viewing = nil }
                    }
                }
            }
        }
    }

    private func reload() {
        logText = YouTubeLog.text()
        reports = DebugReports.list()
    }
}
