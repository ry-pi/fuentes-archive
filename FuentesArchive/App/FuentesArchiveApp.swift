import SwiftUI
import Foundation

enum WidgetSnapshotSelfTest {
    static func run() {
        var snapshot = ArchiveSnapshot.empty
        snapshot.updatedAt = Date()
        snapshot.videoCount = 3
        snapshot.activeTitle = "Widget self test"
        SnapshotStore.save(snapshot)
        let read = SnapshotStore.loadRead()
        let ok = read.available && read.snapshot.videoCount == 3 && read.snapshot.activeTitle == "Widget self test"
        let text = ok ? "pass" : "fail available=\(read.available) count=\(read.snapshot.videoCount) group=\(AppGroup.inspect(force: true).chosen ?? "none")"
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("widget-self-test.txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        exit(ok ? 0 : 1)
    }
}

@main
struct FuentesArchiveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .onAppear {
                    if ProcessInfo.processInfo.arguments.contains("-widgetSnapshotSelfTest") {
                        WidgetSnapshotSelfTest.run()
                        return
                    }
                    model.syncIfStale()
                }
                .onOpenURL { url in model.open(url) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.syncIfStale()
                WidgetBridge.shared.refreshSnapshot(force: true)
                WidgetBridge.shared.syncActivity(force: true)
                BackgroundScheduler.scheduleAll()
            } else if phase == .background {
                WidgetBridge.shared.refreshSnapshot(force: true)
            }
        }
    }
}
