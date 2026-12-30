import AppKit
import Combine
import Foundation
import Sparkle
import SwiftUI

enum UpdateCheckSchedule: String, CaseIterable, Identifiable, Sendable {
    case onLaunch
    case daily
    case weekly
    case monthly
    case never

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .onLaunch: "At startup"
        case .daily: "Once per day"
        case .weekly: "Once per week"
        case .monthly: "Once per month"
        case .never: "Never"
        }
    }

    var localizedTitle: String {
        switch self {
        case .onLaunch: String(localized: "At startup")
        case .daily: String(localized: "Once per day")
        case .weekly: String(localized: "Once per week")
        case .monthly: String(localized: "Once per month")
        case .never: String(localized: "Never")
        }
    }
}

struct UpdateCheckConfiguration: Equatable, Sendable {
    let automaticallyChecksForUpdates: Bool
    let automaticallyDownloadsUpdates: Bool
    let automaticallyInstallsUpdates: Bool
    let updateCheckInterval: TimeInterval?
    let checksInBackgroundOnLaunch: Bool
}

@MainActor
final class ApplicationUpdateController: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let scheduleDefaultsKey = "PalmosUpdateCheckSchedule"
    static let autoInstallDefaultsKey = "PalmosUpdateAutomaticallyInstalls"
    private static let dailyInterval: TimeInterval = 86_400
    private static let weeklyInterval: TimeInterval = 604_800
    private static let monthlyInterval: TimeInterval = 2_592_000

    private let allowedUpdateChannels: Set<String>
    private let userDefaults: UserDefaults
    private var updaterController: SPUStandardUpdaterController?
    private var canCheckForUpdatesObservation: NSKeyValueObservation?
    private var automaticallyDownloadsObservation: NSKeyValueObservation?
    private var isApplyingPreferences = false

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var updateCheckSchedule: UpdateCheckSchedule
    @Published private(set) var automaticallyInstallsUpdates: Bool

    init(
        updaterEnabled: Bool = (Bundle.main.object(
            forInfoDictionaryKey: "PalmosUpdaterEnabled"
        ) as? String)?.localizedCaseInsensitiveCompare("YES") == .orderedSame,
        updateChannel: String = Bundle.main.object(
            forInfoDictionaryKey: "PalmosUpdateChannel"
        ) as? String ?? "stable",
        userDefaults: UserDefaults = .standard
    ) {
        allowedUpdateChannels = Self.allowedChannels(for: updateChannel)
        self.userDefaults = userDefaults
        let initial = Self.loadInitialPreferences(from: userDefaults)
        updateCheckSchedule = initial.schedule
        automaticallyInstallsUpdates = initial.autoInstall
        super.init()
        if updaterEnabled {
            let controller = SPUStandardUpdaterController(
                startingUpdater: false,
                updaterDelegate: self,
                userDriverDelegate: nil
            )
            applyPreferences(to: controller.updater)
            controller.startUpdater()
            updaterController = controller
            canCheckForUpdatesObservation = controller.updater.observe(
                \.canCheckForUpdates,
                options: [.initial, .new]
            ) { [weak self] updater, _ in
                let isReady = updater.canCheckForUpdates
                Task { @MainActor [weak self] in
                    self?.canCheckForUpdates = isReady
                }
            }
            automaticallyDownloadsObservation = controller.updater.observe(
                \.automaticallyDownloadsUpdates,
                options: [.new]
            ) { [weak self] _, change in
                guard let enabled = change.newValue else { return }
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        self?.handleUpdaterAutomaticallyDownloadsChange(enabled)
                    }
                } else {
                    Task { @MainActor [weak self] in
                        self?.handleUpdaterAutomaticallyDownloadsChange(enabled)
                    }
                }
            }
            if Self.configuration(
                for: updateCheckSchedule,
                automaticallyInstallsUpdates: automaticallyInstallsUpdates
            ).checksInBackgroundOnLaunch {
                controller.updater.checkForUpdatesInBackground()
            }
        }
    }

    func checkForUpdates() {
        guard let updaterController else { return }
        NSApplication.shared.activate()
        updaterController.checkForUpdates(nil)
    }

    func setUpdateCheckSchedule(_ schedule: UpdateCheckSchedule) {
        updateCheckSchedule = schedule
        userDefaults.set(schedule.rawValue, forKey: Self.scheduleDefaultsKey)
        if let updater = updaterController?.updater {
            applyPreferences(to: updater)
        }
    }

    func setAutomaticallyInstallsUpdates(_ enabled: Bool) {
        automaticallyInstallsUpdates = enabled
        userDefaults.set(enabled, forKey: Self.autoInstallDefaultsKey)
        if let updater = updaterController?.updater {
            applyPreferences(to: updater)
        }
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        allowedUpdateChannels
    }

    static func configuration(
        for schedule: UpdateCheckSchedule,
        automaticallyInstallsUpdates: Bool
    ) -> UpdateCheckConfiguration {
        let effectiveInstall = schedule != .never && automaticallyInstallsUpdates
        switch schedule {
        case .onLaunch:
            return UpdateCheckConfiguration(
                automaticallyChecksForUpdates: false,
                automaticallyDownloadsUpdates: effectiveInstall,
                automaticallyInstallsUpdates: effectiveInstall,
                updateCheckInterval: nil,
                checksInBackgroundOnLaunch: true
            )
        case .daily:
            return UpdateCheckConfiguration(
                automaticallyChecksForUpdates: true,
                automaticallyDownloadsUpdates: effectiveInstall,
                automaticallyInstallsUpdates: effectiveInstall,
                updateCheckInterval: dailyInterval,
                checksInBackgroundOnLaunch: false
            )
        case .weekly:
            return UpdateCheckConfiguration(
                automaticallyChecksForUpdates: true,
                automaticallyDownloadsUpdates: effectiveInstall,
                automaticallyInstallsUpdates: effectiveInstall,
                updateCheckInterval: weeklyInterval,
                checksInBackgroundOnLaunch: false
            )
        case .monthly:
            return UpdateCheckConfiguration(
                automaticallyChecksForUpdates: true,
                automaticallyDownloadsUpdates: effectiveInstall,
                automaticallyInstallsUpdates: effectiveInstall,
                updateCheckInterval: monthlyInterval,
                checksInBackgroundOnLaunch: false
            )
        case .never:
            return UpdateCheckConfiguration(
                automaticallyChecksForUpdates: false,
                automaticallyDownloadsUpdates: false,
                automaticallyInstallsUpdates: false,
                updateCheckInterval: nil,
                checksInBackgroundOnLaunch: false
            )
        }
    }

    static func loadInitialPreferences(
        from defaults: UserDefaults
    ) -> (schedule: UpdateCheckSchedule, autoInstall: Bool) {
        let rawSchedule = defaults.string(forKey: scheduleDefaultsKey)
        let migratedFromSilent = rawSchedule == "silent"

        let schedule: UpdateCheckSchedule
        if migratedFromSilent {
            schedule = .weekly
        } else if let rawSchedule, let parsed = UpdateCheckSchedule(rawValue: rawSchedule) {
            schedule = parsed
        } else if let automaticChecks = defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool,
                  !automaticChecks {
            schedule = .never
        } else {
            schedule = .weekly
        }

        // SUAutomaticallyUpdate is intentionally not migrated because auto-install is opt-in (default false).
        let autoInstall: Bool
        if defaults.object(forKey: autoInstallDefaultsKey) != nil {
            autoInstall = defaults.bool(forKey: autoInstallDefaultsKey)
        } else if migratedFromSilent {
            autoInstall = true
        } else {
            autoInstall = false
        }

        if migratedFromSilent {
            defaults.set(schedule.rawValue, forKey: scheduleDefaultsKey)
            if defaults.object(forKey: autoInstallDefaultsKey) == nil {
                defaults.set(autoInstall, forKey: autoInstallDefaultsKey)
            }
        }

        return (schedule, autoInstall)
    }

    private func handleUpdaterAutomaticallyDownloadsChange(_ enabled: Bool) {
        guard !isApplyingPreferences else { return }
        if updateCheckSchedule == .never {
            if enabled, let updater = updaterController?.updater {
                isApplyingPreferences = true
                defer { isApplyingPreferences = false }
                updater.automaticallyDownloadsUpdates = false
            }
            return
        }
        guard enabled != automaticallyInstallsUpdates else { return }
        automaticallyInstallsUpdates = enabled
        userDefaults.set(enabled, forKey: Self.autoInstallDefaultsKey)
    }

    private func applyPreferences(to updater: SPUUpdater) {
        isApplyingPreferences = true
        defer { isApplyingPreferences = false }
        let config = Self.configuration(
            for: updateCheckSchedule,
            automaticallyInstallsUpdates: automaticallyInstallsUpdates
        )
        updater.automaticallyChecksForUpdates = config.automaticallyChecksForUpdates
        updater.automaticallyDownloadsUpdates = config.automaticallyDownloadsUpdates
        if let interval = config.updateCheckInterval {
            updater.updateCheckInterval = interval
        }
    }

    static func allowedChannels(for updateChannel: String) -> Set<String> {
        switch updateChannel {
        case "stable": []
        case "beta": ["beta"]
        case "alpha": ["alpha", "beta"]
        default:
            preconditionFailure("Unsupported Palmos update channel: \(updateChannel)")
        }
    }
}
