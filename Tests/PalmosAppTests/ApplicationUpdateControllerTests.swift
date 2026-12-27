import Foundation
import XCTest
@testable import PalmosApp

@MainActor
final class ApplicationUpdateControllerTests: XCTestCase {
    func testDisabledUpdaterDefaultsToWeeklyAndAutoInstallOff() {
        let suiteName = "Palmos.UpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = ApplicationUpdateController(
            updaterEnabled: false,
            updateChannel: "stable",
            userDefaults: defaults
        )

        XCTAssertFalse(controller.canCheckForUpdates)
        XCTAssertEqual(controller.updateCheckSchedule, .weekly)
        XCTAssertFalse(controller.automaticallyInstallsUpdates)
    }

    func testMigratesLegacyPreferencesAndPersistsChanges() {
        let suiteName = "Palmos.UpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(false, forKey: "SUEnableAutomaticChecks")

        let controller = ApplicationUpdateController(
            updaterEnabled: false,
            updateChannel: "stable",
            userDefaults: defaults
        )
        XCTAssertEqual(controller.updateCheckSchedule, .never)

        controller.setUpdateCheckSchedule(.daily)
        controller.setAutomaticallyInstallsUpdates(true)

        let reloaded = ApplicationUpdateController(
            updaterEnabled: false,
            updateChannel: "stable",
            userDefaults: defaults
        )
        XCTAssertEqual(reloaded.updateCheckSchedule, .daily)
        XCTAssertTrue(reloaded.automaticallyInstallsUpdates)
    }

    func testConfigurationTiesBackgroundDownloadToAutoInstall() {
        XCTAssertFalse(
            ApplicationUpdateController.configuration(for: .onLaunch, automaticallyInstallsUpdates: false)
                .automaticallyDownloadsUpdates
        )
        XCTAssertFalse(
            ApplicationUpdateController.configuration(for: .weekly, automaticallyInstallsUpdates: false)
                .automaticallyDownloadsUpdates
        )
        XCTAssertTrue(
            ApplicationUpdateController.configuration(for: .weekly, automaticallyInstallsUpdates: true)
                .automaticallyDownloadsUpdates
        )
        XCTAssertFalse(
            ApplicationUpdateController.configuration(for: .never, automaticallyInstallsUpdates: true)
                .automaticallyDownloadsUpdates
        )
    }

    func testSilentScheduleMigrationPersistsAndRespectsExplicitAutoInstallChoice() {
        let suiteName = "Palmos.UpdateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("silent", forKey: ApplicationUpdateController.scheduleDefaultsKey)

        let migrated = ApplicationUpdateController.loadInitialPreferences(from: defaults)
        XCTAssertEqual(migrated.schedule, .weekly)
        XCTAssertTrue(migrated.autoInstall)
        XCTAssertEqual(
            defaults.string(forKey: ApplicationUpdateController.scheduleDefaultsKey),
            UpdateCheckSchedule.weekly.rawValue
        )
        XCTAssertTrue(defaults.bool(forKey: ApplicationUpdateController.autoInstallDefaultsKey))

        // After user disables auto-install, reloading must stay false.
        defaults.set(false, forKey: ApplicationUpdateController.autoInstallDefaultsKey)
        defaults.set("silent", forKey: ApplicationUpdateController.scheduleDefaultsKey)
        let afterOptOut = ApplicationUpdateController.loadInitialPreferences(from: defaults)
        XCTAssertEqual(afterOptOut.schedule, .weekly)
        XCTAssertFalse(afterOptOut.autoInstall)
    }

    func testConfigurationMatrixMapsAllSchedules() {
        let onLaunchOff = ApplicationUpdateController.configuration(for: .onLaunch, automaticallyInstallsUpdates: false)
        XCTAssertFalse(onLaunchOff.automaticallyChecksForUpdates)
        XCTAssertFalse(onLaunchOff.automaticallyDownloadsUpdates)
        XCTAssertFalse(onLaunchOff.automaticallyInstallsUpdates)
        XCTAssertNil(onLaunchOff.updateCheckInterval)
        XCTAssertTrue(onLaunchOff.checksInBackgroundOnLaunch)

        let onLaunchOn = ApplicationUpdateController.configuration(for: .onLaunch, automaticallyInstallsUpdates: true)
        XCTAssertFalse(onLaunchOn.automaticallyChecksForUpdates)
        XCTAssertTrue(onLaunchOn.automaticallyDownloadsUpdates)
        XCTAssertTrue(onLaunchOn.automaticallyInstallsUpdates)
        XCTAssertTrue(onLaunchOn.checksInBackgroundOnLaunch)

        let daily = ApplicationUpdateController.configuration(for: .daily, automaticallyInstallsUpdates: true)
        XCTAssertTrue(daily.automaticallyChecksForUpdates)
        XCTAssertEqual(daily.updateCheckInterval, 86_400)
        XCTAssertFalse(daily.checksInBackgroundOnLaunch)

        let weekly = ApplicationUpdateController.configuration(for: .weekly, automaticallyInstallsUpdates: false)
        XCTAssertTrue(weekly.automaticallyChecksForUpdates)
        XCTAssertEqual(weekly.updateCheckInterval, 604_800)

        let monthly = ApplicationUpdateController.configuration(for: .monthly, automaticallyInstallsUpdates: true)
        XCTAssertTrue(monthly.automaticallyChecksForUpdates)
        XCTAssertEqual(monthly.updateCheckInterval, 2_592_000)

        let never = ApplicationUpdateController.configuration(for: .never, automaticallyInstallsUpdates: true)
        XCTAssertFalse(never.automaticallyChecksForUpdates)
        XCTAssertFalse(never.automaticallyDownloadsUpdates)
        XCTAssertFalse(never.automaticallyInstallsUpdates)
        XCTAssertNil(never.updateCheckInterval)
        XCTAssertFalse(never.checksInBackgroundOnLaunch)
    }

    func testStableBuildUsesOnlyTheDefaultChannel() {
        XCTAssertEqual(ApplicationUpdateController.allowedChannels(for: "stable"), [])
    }

    func testBetaBuildAlsoReceivesBetaUpdates() {
        XCTAssertEqual(ApplicationUpdateController.allowedChannels(for: "beta"), ["beta"])
    }

    func testAlphaBuildReceivesAlphaAndBetaUpdates() {
        XCTAssertEqual(ApplicationUpdateController.allowedChannels(for: "alpha"), ["alpha", "beta"])
    }
}
