import BackgroundTasks
import Foundation

/// Overnight scanning. iOS decides when this runs (usually while charging, on Wi-Fi, phone idle).
enum BackgroundScanner {
    static let identifier = "com.photoorganizer.scan"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            handle(task)
        }
    }

    static func schedule() {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGProcessingTask) {
        schedule() // always queue the next run
        let work = Task { @MainActor in
            let store = OrganizerStore.shared
            await store.start(scanNow: false) // first launch work, or a no-op if already started
            await store.catchUp()
            await store.scanUnanalysed(timeBudget: 25 * 60)
        }
        task.expirationHandler = { work.cancel() }
        Task {
            _ = await work.result
            task.setTaskCompleted(success: !work.isCancelled)
        }
    }
}
