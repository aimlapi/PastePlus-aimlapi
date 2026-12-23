import AppKit

@MainActor
final class ExternalApplicationTracker {
    private(set) var lastApplication: NSRunningApplication?
    private var observer: NSObjectProtocol?

    init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication,
                  application.bundleIdentifier != Bundle.main.bundleIdentifier,
                  !application.isTerminated else {
                return
            }
            MainActor.assumeIsolated {
                self?.lastApplication = application
            }
        }
    }

    func currentExternalApplication() -> NSRunningApplication? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.bundleIdentifier != Bundle.main.bundleIdentifier,
              !frontmost.isTerminated else {
            return lastApplication?.isTerminated == false ? lastApplication : nil
        }
        lastApplication = frontmost
        return frontmost
    }
}
