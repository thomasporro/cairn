import Foundation
import Observation
import Sparkle

/// Checks for, downloads and installs new versions with Sparkle. Only builds made by `tools/release.sh`
/// have an update feed, so a copy you built yourself is never replaced by a release.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    /// False during a check.
    private(set) var canCheck = false

    var isAvailable: Bool { controller != nil }

    var checksAutomatically: Bool {
        didSet { controller?.updater.automaticallyChecksForUpdates = checksAutomatically }
    }

    var installsAutomatically: Bool {
        didSet { controller?.updater.automaticallyDownloadsUpdates = installsAutomatically }
    }

    private init() {
        let hasFeed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = hasFeed && !TestRun.isActive
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            : nil
        checksAutomatically = controller?.updater.automaticallyChecksForUpdates ?? false
        installsAutomatically = controller?.updater.automaticallyDownloadsUpdates ?? false
        observation = controller?.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.canCheck = updater.canCheckForUpdates
                // Sparkle asks about automatic checks itself on the second launch.
                if self.checksAutomatically != updater.automaticallyChecksForUpdates {
                    self.checksAutomatically = updater.automaticallyChecksForUpdates
                }
            }
        }
    }

    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    func check() { controller?.checkForUpdates(nil) }
}
