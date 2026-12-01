import BackgroundTasks
import Foundation
import Photos
import UIKit

enum BackgroundTaskIDs {
    static let refreshSuffix = "refresh"
    static let processingSuffix = "processing"
    static let continuedSuffix = "continued"

    struct Resolved: Equatable {
        var refresh: String?
        var processing: String?
        var continued: String?
        var permitted: [String]

        var missingSuffixes: [String] {
            var missing: [String] = []
            if refresh == nil { missing.append(refreshSuffix) }
            if processing == nil { missing.append(processingSuffix) }
            if continued == nil { missing.append(continuedSuffix) }
            return missing
        }

        var report: String {
            let parts = [
                "refresh=\(refresh ?? "missing")",
                "processing=\(processing ?? "missing")",
                "continued=\(continued ?? "missing")"
            ]
            return parts.joined(separator: ", ")
        }
    }

    static func current(bundle: Bundle = .main) -> Resolved {
        let permitted = permittedIdentifiers(bundle: bundle)
        return Resolved(
            refresh: identifier(withSuffix: refreshSuffix, in: permitted),
            processing: identifier(withSuffix: processingSuffix, in: permitted),
            continued: identifier(withSuffix: continuedSuffix, in: permitted),
            permitted: permitted
        )
    }

    /// SideStore rewrites `com.local.fuentesarchive.refresh` to `com.local.fuentesarchive.<TEAM>.refresh`.
    static func identifier(withSuffix suffix: String, in identifiers: [String]) -> String? {
        let dotted = "." + suffix
        return identifiers.first { $0 == suffix || $0.hasSuffix(dotted) }
    }

    static func permittedIdentifiers(bundle: Bundle = .main) -> [String] {
        let fromObject = stringList(bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers"))
        if !fromObject.isEmpty { return fromObject }
        guard let url = bundle.url(forResource: "Info", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        return stringList(plist["BGTaskSchedulerPermittedIdentifiers"])
    }

    private static func stringList(_ value: Any?) -> [String] {
        if let values = value as? [String] { return values }
        if let values = value as? [Any] { return values.compactMap { $0 as? String } }
        if let text = value as? String, !text.isEmpty { return [text] }
        return []
    }
}

enum BackgroundScheduler {
    static var refreshID: String { BackgroundTaskIDs.current().refresh ?? "com.local.fuentesarchive.refresh" }
    static var processingID: String { BackgroundTaskIDs.current().processing ?? "com.local.fuentesarchive.processing" }
    static private(set) var registered = BackgroundTaskIDs.Resolved(refresh: nil, processing: nil, continued: nil, permitted: [])

    static func register() {
        let ids = BackgroundTaskIDs.current()
        registered = ids
        DebugLog.event("background tasks \(ids.report)")
        ContinuedDownloads.register()
        if let refresh = ids.refresh {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: refresh, using: nil) { task in
                guard let task = task as? BGAppRefreshTask else { return }
                handle(task, trigger: "background-refresh")
            }
        }
        if let processing = ids.processing {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: processing, using: nil) { task in
                guard let task = task as? BGProcessingTask else { return }
                handle(task, trigger: "background-processing")
            }
        }
    }

    static func scheduleAll() {
        scheduleRefresh()
        scheduleProcessing()
    }

    private static func handle(_ task: BGTask, trigger: String) {
        DebugLog.event("background \(trigger) started")
        let work = Task { @MainActor in
            await AppModel.shared.syncAndWait(trigger: trigger)
        }
        task.expirationHandler = {
            DebugLog.event("background \(trigger) expired")
            work.cancel()
        }
        Task {
            _ = await work.value
            DebugLog.event("background \(trigger) finished cancelled=\(work.isCancelled)")
            task.setTaskCompleted(success: !work.isCancelled)
            scheduleAll()
        }
    }

    private static func earliest() -> Date {
        let minutes = max(15, LibraryStore.shared.snapshot().settings.checkIntervalMinutes)
        return Date(timeIntervalSinceNow: TimeInterval(minutes * 60))
    }

    private static func scheduleRefresh() {
        guard let refresh = BackgroundTaskIDs.current().refresh else { return }
        let request = BGAppRefreshTaskRequest(identifier: refresh)
        request.earliestBeginDate = earliest()
        do {
            try BGTaskScheduler.shared.submit(request)
            DebugLog.detail("scheduled background refresh")
        } catch {
            DebugLog.event("background refresh schedule failed \(error.localizedDescription)")
        }
    }

    private static func scheduleProcessing() {
        guard let processing = BackgroundTaskIDs.current().processing else { return }
        let request = BGProcessingTaskRequest(identifier: processing)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = earliest()
        do {
            try BGTaskScheduler.shared.submit(request)
            DebugLog.detail("scheduled background processing")
        } catch {
            DebugLog.event("background processing schedule failed \(error.localizedDescription)")
        }
    }
}

enum ContinuedDownloads {
    static var identifier: String { BackgroundTaskIDs.current().continued ?? "com.local.fuentesarchive.continued" }

    static func register() {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ContinuedRuntime.register()
        }
        #else
        DebugLog.event("continued processing needs the iOS 26 SDK; background URLSession and refresh stay in use")
        #endif
    }

    static func update(title: String, completed: Int64, total: Int64) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ContinuedRuntime.update(title: title, completed: completed, total: total)
        }
        #endif
    }

    static func finish() {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            ContinuedRuntime.finish()
        }
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private enum ContinuedRuntime {
    static var task: BGContinuedProcessingTask?
    static var submitted = false

    static func register() {
        guard let identifier = BackgroundTaskIDs.current().continued else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { incoming in
            guard let continued = incoming as? BGContinuedProcessingTask else {
                incoming.setTaskCompleted(success: false)
                return
            }
            task = continued
            continued.expirationHandler = {
                DebugLog.event("continued processing expired")
                continued.setTaskCompleted(success: false)
                task = nil
                submitted = false
            }
            DebugLog.event("continued processing started")
            Task { @MainActor in
                AppModel.shared.refreshContinuedProgress()
            }
        }
    }

    static func update(title: String, completed: Int64, total: Int64) {
        if task == nil && !submitted { submit(title: title) }
        task?.updateTitle(title, subtitle: "Fuentes Archive")
        task?.progress.totalUnitCount = max(total, 1)
        task?.progress.completedUnitCount = min(max(completed, 0), max(total, 1))
    }

    static func finish() {
        guard task != nil || submitted else { return }
        task?.setTaskCompleted(success: true)
        task = nil
        submitted = false
        DebugLog.event("continued processing finished")
    }

    private static func submit(title: String) {
        guard let identifier = BackgroundTaskIDs.current().continued else { return }
        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: title,
            subtitle: "Fuentes Archive"
        )
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
            submitted = true
            DebugLog.event("continued processing submitted \(title)")
        } catch {
            DebugLog.event("continued processing submit failed \(error.localizedDescription)")
        }
    }
}
#endif

enum PhotosLibrary {
    static func addVideo(_ url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                completion(.failure(PhotoError.denied))
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { success, error in
                if let error { completion(.failure(error)) }
                else if success { completion(.success(())) }
                else { completion(.failure(PhotoError.failed)) }
            }
        }
    }

    enum PhotoError: LocalizedError {
        case denied, failed
        var errorDescription: String? {
            switch self {
            case .denied: return "Photos access was not allowed. The file is still in the Files app."
            case .failed: return "Photos could not import this file. MPEG-TS downloads stay in Files and play in the app."
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = AppModel.shared
        DownloadManager.shared.reconnect()
        BackgroundScheduler.register()
        BackgroundScheduler.scheduleAll()
        if LibraryStore.shared.snapshot().settings.notify {
            NotificationService.request()
        }
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        _ = AppModel.shared
        if identifier == DownloadManager.sessionID {
            DownloadManager.shared.reconnect()
            DownloadManager.shared.setBackgroundCompletion(completionHandler)
        } else {
            completionHandler()
        }
    }
}
