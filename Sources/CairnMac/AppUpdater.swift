import Foundation
import GitCore
import Observation
import Sparkle

/// Sends people who chose nightly builds to that feed. Nil means the release feed in Info.plist.
private final class FeedChoice: NSObject, SPUUpdaterDelegate {
    static let key = "getsNightlyBuilds"

    func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.bool(forKey: Self.key) ? AppInfo.nightlyFeedURL.absoluteString : nil
    }
}

/// Checks for, downloads and installs new versions with Sparkle. Only builds made by `tools/release.sh`
/// have an update feed, so a copy you built yourself is never replaced by a release.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    /// Sparkle does not keep its delegate alive.
    @ObservationIgnored private let feedChoice = FeedChoice()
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

    private(set) var getsNightlyBuilds = UserDefaults.standard.bool(forKey: FeedChoice.key)
    /// Why nightly builds could not be turned on.
    private(set) var nightlyError: String?

    /// Joining copies the settings first, because nightly builds write to the same files.
    func setGetsNightlyBuilds(_ on: Bool) {
        nightlyError = nil
        if on {
            do {
                try SettingsBackup.make()
            } catch {
                nightlyError = "Nightly builds are still off, because your settings could not be backed up: \(error.localizedDescription)"
                return
            }
        }
        getsNightlyBuilds = on
        UserDefaults.standard.set(on, forKey: FeedChoice.key)
        if on { check() } else { controller?.updater.resetUpdateCycleAfterShortDelay() }
    }

    private init() {
        let hasFeed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        controller = hasFeed && !TestRun.isActive
            ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: feedChoice, userDriverDelegate: nil)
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
