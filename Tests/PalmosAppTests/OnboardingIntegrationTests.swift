import AppKit
import CoreServices
import Foundation
import ServiceManagement
import XCTest
@testable import PalmosApp
import PalmosCore

@MainActor
final class OnboardingIntegrationTests: XCTestCase {
    func testFreshInstallAutomaticLaunchPresentsOnboarding() {
        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])

            XCTAssertEqual(gate.evaluateAutomaticLaunch(isLoginItem: false), .presentOnboarding)
            XCTAssertFalse(gate.isCompleted)
            XCTAssertFalse(gate.isSkippedForExistingUser)
        }
    }

    func testTestEnvironmentSuppressesAutomaticLaunchWithoutMutatingDefaults() {
        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(
                defaults: defaults,
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"]
            )

            XCTAssertEqual(
                gate.evaluateAutomaticLaunch(isLoginItem: false),
                .suppressForTestEnvironment
            )
            gate.markCompleted()
            XCTAssertFalse(gate.isCompleted)
            XCTAssertFalse(gate.isSkippedForExistingUser)
            XCTAssertNil(defaults.object(forKey: OnboardingLaunchGate.stateDefaultsKey))
        }
    }

    func testLoginItemLaunchSuppressesAutomaticOnboardingWithoutMarkingHandled() {
        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])

            XCTAssertEqual(gate.evaluateAutomaticLaunch(isLoginItem: true), .suppressForLoginItem)
            XCTAssertFalse(gate.isCompleted)
            XCTAssertFalse(gate.isSkippedForExistingUser)

            // A subsequent manual launch should still present onboarding.
            XCTAssertEqual(gate.evaluateAutomaticLaunch(isLoginItem: false), .presentOnboarding)
        }
    }

    func testUpgradedUserWithExistingPersistedStateIsSilentlySkippedAndRecorded() {
        for key in OnboardingLaunchGate.preOnboardingIndicatorKeys {
            withIsolatedDefaults { defaults in
                defaults.set("persisted-value", forKey: key)
                let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])

                XCTAssertEqual(
                    gate.evaluateAutomaticLaunch(isLoginItem: false),
                    .skipForExistingUser,
                    "Expected pre-onboarding key '\(key)' to trigger existing-user skip"
                )
                XCTAssertTrue(gate.isSkippedForExistingUser)

                let nextLaunchGate = OnboardingLaunchGate(defaults: defaults, environment: [:])
                XCTAssertEqual(
                    nextLaunchGate.evaluateAutomaticLaunch(isLoginItem: false),
                    .skipAlreadyHandled
                )
            }
        }
    }

    func testSparkleWritesAfterGateInitDoNotMaskFreshInstall() {
        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])

            defaults.set(true, forKey: "SUHasLaunchedBefore")
            defaults.set(true, forKey: "SUEnableAutomaticChecks")

            XCTAssertEqual(gate.evaluateAutomaticLaunch(isLoginItem: false), .presentOnboarding)
        }
    }

    func testFreshLoginItemLaunchFollowedBySparkleDefaultsStillPresentsOnNextManualLaunch() {
        withIsolatedDefaults { defaults in
            let firstLaunchGate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            XCTAssertEqual(firstLaunchGate.persistedState, .pending)

            // Sparkle initializes and persists automatic check preference during the first launch.
            defaults.set(true, forKey: "SUEnableAutomaticChecks")

            XCTAssertEqual(
                firstLaunchGate.evaluateAutomaticLaunch(isLoginItem: true),
                .suppressForLoginItem
            )
            XCTAssertFalse(firstLaunchGate.isCompleted)
            XCTAssertFalse(firstLaunchGate.isSkippedForExistingUser)

            // A subsequent manual launch creates a new gate instance and must still present onboarding.
            let secondLaunchGate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            XCTAssertEqual(
                secondLaunchGate.evaluateAutomaticLaunch(isLoginItem: false),
                .presentOnboarding
            )
            XCTAssertFalse(secondLaunchGate.isCompleted)
            XCTAssertFalse(secondLaunchGate.isSkippedForExistingUser)
        }
    }

    func testFreshLaunchQuitWithoutDismissingStillPresentsOnNextManualLaunchAfterSparkleWrites() {
        withIsolatedDefaults { defaults in
            let firstLaunchGate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            defaults.set(true, forKey: "SUEnableAutomaticChecks")

            XCTAssertEqual(
                firstLaunchGate.evaluateAutomaticLaunch(isLoginItem: false),
                .presentOnboarding
            )

            // App quits before onboarding is completed or dismissed.
            let secondLaunchGate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            XCTAssertEqual(
                secondLaunchGate.evaluateAutomaticLaunch(isLoginItem: false),
                .presentOnboarding
            )
        }
    }

    func testMarkingCompletedOrDismissedPreventsFutureAutomaticLaunch() {
        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            gate.markCompleted()

            let reloaded = OnboardingLaunchGate(defaults: defaults, environment: [:])
            XCTAssertTrue(reloaded.isCompleted)
            XCTAssertEqual(reloaded.evaluateAutomaticLaunch(isLoginItem: false), .skipAlreadyHandled)
        }

        withIsolatedDefaults { defaults in
            let gate = OnboardingLaunchGate(defaults: defaults, environment: [:])
            gate.markDismissed()

            let reloaded = OnboardingLaunchGate(defaults: defaults, environment: [:])
            XCTAssertTrue(reloaded.isCompleted)
            XCTAssertEqual(reloaded.evaluateAutomaticLaunch(isLoginItem: false), .skipAlreadyHandled)
        }
    }

    func testAppleEventLoginItemDetectionMatchesOnlyOpenApplicationLoginItem() {
        XCTAssertFalse(PalmosAppDelegate.isLaunchedAsLoginItem(currentAppleEvent: nil))

        let plainOpenEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        XCTAssertFalse(PalmosAppDelegate.isLaunchedAsLoginItem(currentAppleEvent: plainOpenEvent))

        let loginItemEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        loginItemEvent.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        XCTAssertTrue(PalmosAppDelegate.isLaunchedAsLoginItem(currentAppleEvent: loginItemEvent))

        let otherPropEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        otherPropEvent.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsServiceItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        XCTAssertFalse(PalmosAppDelegate.isLaunchedAsLoginItem(currentAppleEvent: otherPropEvent))

        let nonOpenEvent = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        nonOpenEvent.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        XCTAssertFalse(PalmosAppDelegate.isLaunchedAsLoginItem(currentAppleEvent: nonOpenEvent))
    }

    func testHelperRowModelMapsEverySMARTHelperStatusAsOptional() {
        let notInstalled = OnboardingHelperRowModel(status: .notInstalled)
        XCTAssertFalse(notInstalled.isRequired)
        XCTAssertEqual(notInstalled.state, .actionRequired(actionTitle: String(localized: "Install")))

        XCTAssertEqual(OnboardingHelperRowModel(status: .checking).state, .checking)
        XCTAssertEqual(OnboardingHelperRowModel(status: .installing).state, .installing)
        XCTAssertEqual(OnboardingHelperRowModel(status: .installed).state, .installed)

        for updateStatus in [
            SMARTHelperStatus.companionUnavailable,
            .monitoringUpdateRequired,
            .updateRequired
        ] {
            let row = OnboardingHelperRowModel(status: updateStatus)
            XCTAssertFalse(row.isRequired)
            XCTAssertEqual(row.state, .actionRequired(actionTitle: String(localized: "Update")))
        }

        XCTAssertEqual(
            OnboardingHelperRowModel(status: .inspectionFailed("verify error")).state,
            .failed(actionTitle: String(localized: "Repair"), reason: "verify error")
        )
        XCTAssertEqual(
            OnboardingHelperRowModel(status: .installationFailed("install error")).state,
            .failed(actionTitle: String(localized: "Try Again"), reason: "install error")
        )
    }

    func testPresentingOnboardingDismissesMenuBarPanelAndSharesActivationPolicy() {
        withIsolatedDefaults { defaults in
            let application = TestOnboardingApplication()
            let coordinator = WindowActivationCoordinator(application: application)
            let controller = makeController(defaults: defaults)
            let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
            var capturedSurface: FakeOnboardingSurface?

            // Default PalmosAppController semantics remain unchanged.
            XCTAssertTrue(controller.isMenuBarPanelPresented)

            var completedCount = 0
            var dismissedCount = 0
            let onboarding = OnboardingWindowController(
                controller: controller,
                updateController: updateController,
                activationCoordinator: coordinator,
                onCompleted: { completedCount += 1 },
                onDismissed: { dismissedCount += 1 },
                makeSurface: { snapshot, callbacks in
                    let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                    capturedSurface = surface
                    return surface
                }
            )

            onboarding.present()
            XCTAssertFalse(controller.isMenuBarPanelPresented)
            XCTAssertEqual(capturedSurface?.presentCount, 1)
            XCTAssertTrue(coordinator.isOpen(.onboarding))
            XCTAssertEqual(application.activationPolicies, [.regular])

            // If settings is also open, closing onboarding keeps .regular.
            coordinator.windowWillOpen(.settings)
            capturedSurface?.simulateDismissed()
            XCTAssertEqual(dismissedCount, 1)
            XCTAssertEqual(completedCount, 0)
            XCTAssertFalse(coordinator.isOpen(.onboarding))
            XCTAssertTrue(coordinator.isOpen(.settings))
            XCTAssertEqual(application.activationPolicies, [.regular, .regular])

            // Closing settings restores .accessory.
            coordinator.windowDidClose(.settings)
            XCTAssertEqual(application.activationPolicies, [.regular, .regular, .accessory])

            // Reopening and completing marks completed and restores .accessory.
            onboarding.present()
            capturedSurface?.simulateCompleted()
            XCTAssertEqual(completedCount, 1)
            XCTAssertEqual(application.activationPolicies, [.regular, .regular, .accessory, .regular, .accessory])
        }
    }

    func testOnboardingUpdatesLiveWhenSMARTHelperStatusChanges() async {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let application = TestOnboardingApplication()
        let coordinator = WindowActivationCoordinator(application: application)
        let inspector = SequencedHelperInspector(inspections: [.notInstalled, .installed])
        let helperManager = SMARTHelperManager(
            inspector: inspector,
            installer: SucceedingHelperInstaller(),
            initialStatus: .notInstalled
        )
        let controller = makeController(defaults: defaults, helperManager: helperManager)
        let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
        var capturedSurface: FakeOnboardingSurface?

        let onboarding = OnboardingWindowController(
            controller: controller,
            updateController: updateController,
            activationCoordinator: coordinator,
            makeSurface: { snapshot, callbacks in
                let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                capturedSurface = surface
                return surface
            }
        )

        onboarding.present()
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .checking)

        await waitUntil { helperManager.status == .notInstalled }
        XCTAssertEqual(
            capturedSurface?.latestSnapshot.helperRow.state,
            .actionRequired(actionTitle: String(localized: "Install"))
        )

        capturedSurface?.callbacks.onInstallHelper()
        await waitUntil { helperManager.status == .installed }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .installed)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 1)

        capturedSurface?.simulateDismissed()
    }

    func testRoutineHelperRefreshWhileInstalledDoesNotBringOnboardingToFront() async {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let application = TestOnboardingApplication()
        let coordinator = WindowActivationCoordinator(application: application)
        let inspector = SequencedHelperInspector(inspections: [.installed, .installed])
        let helperManager = SMARTHelperManager(
            inspector: inspector,
            installer: SucceedingHelperInstaller(),
            initialStatus: .installed
        )
        let controller = makeController(defaults: defaults, helperManager: helperManager)
        let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
        var capturedSurface: FakeOnboardingSurface?

        let onboarding = OnboardingWindowController(
            controller: controller,
            updateController: updateController,
            activationCoordinator: coordinator,
            makeSurface: { snapshot, callbacks in
                let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                capturedSurface = surface
                return surface
            }
        )

        onboarding.present()
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .checking)
        await waitUntil { helperManager.status == .installed }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .installed)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 0)

        capturedSurface?.callbacks.onRefreshHelperStatus()
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .checking)
        await waitUntil { helperManager.status == .installed }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .installed)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 0)

        capturedSurface?.simulateDismissed()
    }

    func testDisablingLaunchAtLoginDoesNotSynchronouslyResetToggleBeforeAsyncUnregister() async {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = WindowActivationCoordinator(application: TestOnboardingApplication())
        let service = DeferredUnregisterLaunchAtLoginService(status: .enabled)
        let controller = makeController(
            defaults: defaults,
            launchAtLoginService: service
        )
        let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
        var capturedSurface: FakeOnboardingSurface?

        let onboarding = OnboardingWindowController(
            controller: controller,
            updateController: updateController,
            activationCoordinator: coordinator,
            makeSurface: { snapshot, callbacks in
                let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                capturedSurface = surface
                return surface
            }
        )

        onboarding.present()
        XCTAssertEqual(capturedSurface?.latestSnapshot.launchAtLoginEnabled, true)

        let updatesBeforeToggle = capturedSurface?.updateCount ?? 0
        capturedSurface?.callbacks.onSetLaunchAtLogin(false)

        XCTAssertTrue(controller.launchAtLoginController.isUpdating)
        XCTAssertEqual(
            capturedSurface?.updateCount,
            updatesBeforeToggle,
            "Disabling Launch at Login must not synchronously bounce the toggle while async unregister is in flight"
        )

        service.completeUnregister(error: nil)
        await waitUntil {
            controller.launchAtLoginController.isUpdating == false
                && capturedSurface?.latestSnapshot.launchAtLoginEnabled == false
        }
        XCTAssertEqual(capturedSurface?.latestSnapshot.launchAtLoginEnabled, false)

        capturedSurface?.simulateDismissed()
    }

    func testReopeningOnboardingPreservesLaunchTimeInitialLanguage() {
        withIsolatedDefaults { defaults in
            let coordinator = WindowActivationCoordinator(application: TestOnboardingApplication())
            let controller = makeController(defaults: defaults)
            let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
            var capturedSurface: FakeOnboardingSurface?

            let onboarding = OnboardingWindowController(
                controller: controller,
                updateController: updateController,
                activationCoordinator: coordinator,
                makeSurface: { snapshot, callbacks in
                    let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                    capturedSurface = surface
                    return surface
                }
            )

            onboarding.present()
            XCTAssertEqual(capturedSurface?.latestSnapshot.initialLanguage, .system)

            capturedSurface?.callbacks.onSelectLanguage(.simplifiedChinese)
            XCTAssertEqual(capturedSurface?.latestSnapshot.applicationLanguage, .simplifiedChinese)
            XCTAssertEqual(capturedSurface?.latestSnapshot.initialLanguage, .system)

            capturedSurface?.simulateDismissed()

            // Reopening onboarding before restarting must preserve the launch-time language.
            onboarding.present()
            XCTAssertEqual(capturedSurface?.latestSnapshot.initialLanguage, .system)
            XCTAssertEqual(capturedSurface?.latestSnapshot.applicationLanguage, .simplifiedChinese)

            capturedSurface?.simulateDismissed()
        }
    }

    func testOnboardingPreferencesMutateAppStateAndHideAutoInstallWhenNever() {
        withIsolatedDefaults { defaults in
            let coordinator = WindowActivationCoordinator(application: TestOnboardingApplication())
            let controller = makeController(defaults: defaults)
            let updateController = ApplicationUpdateController(updaterEnabled: false, userDefaults: defaults)
            var capturedSurface: FakeOnboardingSurface?

            let onboarding = OnboardingWindowController(
                controller: controller,
                updateController: updateController,
                activationCoordinator: coordinator,
                makeSurface: { snapshot, callbacks in
                    let surface = FakeOnboardingSurface(snapshot: snapshot, callbacks: callbacks)
                    capturedSurface = surface
                    return surface
                }
            )

            onboarding.present()
            XCTAssertEqual(
                capturedSurface?.latestSnapshot.preferenceItemIDs,
                [
                    "temperatureUnit",
                    "launchAtLogin",
                    "applicationLanguage",
                    "updateCheckSchedule",
                    "automaticallyInstallsUpdates"
                ]
            )

            capturedSurface?.callbacks.onSelectTemperatureUnit(.fahrenheit)
            XCTAssertEqual(controller.settings.temperatureUnit, .fahrenheit)
            XCTAssertEqual(capturedSurface?.latestSnapshot.temperatureUnit, .fahrenheit)

            capturedSurface?.callbacks.onSelectLanguage(.simplifiedChinese)
            XCTAssertEqual(controller.settings.applicationLanguage, .simplifiedChinese)
            XCTAssertEqual(capturedSurface?.latestSnapshot.applicationLanguage, .simplifiedChinese)

            capturedSurface?.callbacks.onSetAutomaticallyInstallsUpdates(true)
            XCTAssertTrue(updateController.automaticallyInstallsUpdates)

            capturedSurface?.callbacks.onSelectUpdateSchedule(.never)
            XCTAssertEqual(updateController.updateCheckSchedule, .never)
            XCTAssertEqual(
                capturedSurface?.latestSnapshot.preferenceItemIDs,
                [
                    "temperatureUnit",
                    "launchAtLogin",
                    "applicationLanguage",
                    "updateCheckSchedule"
                ]
            )

            capturedSurface?.simulateDismissed()
        }
    }

    private func makeController(
        defaults: UserDefaults,
        helperManager: SMARTHelperManager? = nil,
        launchAtLoginService: (any LaunchAtLoginServicing)? = nil
    ) -> PalmosAppController {
        PalmosAppController(
            state: PalmosAppState(devices: [], selectedDeviceID: nil),
            settings: AppSettings(defaults: defaults),
            launchAtLoginController: LaunchAtLoginController(
                service: launchAtLoginService ?? StubOnboardingLaunchAtLoginService()
            ),
            smartHelperManager: helperManager ?? SMARTHelperManager(
                inspector: SequencedHelperInspector(inspections: [.notInstalled]),
                installer: SucceedingHelperInstaller()
            ),
            deviceDiscovery: EmptyExternalDeviceDiscovery()
        )
    }

    private func withIsolatedDefaults(_ body: (UserDefaults) -> Void) {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        body(defaults)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
private final class FakeOnboardingSurface: OnboardingSurfacePresenting {
    var window: NSWindow? { nil }
    let callbacks: OnboardingSurfaceCallbacks
    private(set) var latestSnapshot: OnboardingRenderSnapshot
    private(set) var presentCount = 0
    private(set) var updateCount = 0
    private(set) var bringToFrontCount = 0
    private(set) var closeCount = 0

    init(snapshot: OnboardingRenderSnapshot, callbacks: OnboardingSurfaceCallbacks) {
        self.latestSnapshot = snapshot
        self.callbacks = callbacks
    }

    func present(snapshot: OnboardingRenderSnapshot) {
        latestSnapshot = snapshot
        presentCount += 1
    }

    func update(snapshot: OnboardingRenderSnapshot) {
        latestSnapshot = snapshot
        updateCount += 1
    }

    func bringToFront() {
        bringToFrontCount += 1
    }

    func close() {
        closeCount += 1
        callbacks.onDismissed()
    }

    func simulateCompleted() {
        callbacks.onCompleted()
    }

    func simulateDismissed() {
        callbacks.onDismissed()
    }
}

@MainActor
private final class TestOnboardingApplication: SettingsApplicationProviding {
    private(set) var activationPolicies: [NSApplication.ActivationPolicy] = []

    func setActivationPolicy(_ policy: NSApplication.ActivationPolicy) {
        activationPolicies.append(policy)
    }

    func activate() {}
}

private actor SequencedHelperInspector: SMARTHelperInspecting {
    private var inspections: [SMARTHelperInspection]

    init(inspections: [SMARTHelperInspection]) {
        self.inspections = inspections
    }

    func inspectSMARTHelper() async -> SMARTHelperInspection {
        if inspections.count > 1 {
            return inspections.removeFirst()
        }
        return inspections.first ?? .notInstalled
    }
}

private struct SucceedingHelperInstaller: HelperInstalling {
    func install() async throws {}
}

private final class StubOnboardingLaunchAtLoginService: LaunchAtLoginServicing, @unchecked Sendable {
    var status: SMAppService.Status = .notRegistered
    func register() throws { status = .enabled }
    func unregister(completionHandler: @escaping @Sendable (Error?) -> Void) {
        status = .notRegistered
        completionHandler(nil)
    }
    func openSystemSettingsLoginItems() {}
}

private final class DeferredUnregisterLaunchAtLoginService: LaunchAtLoginServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var storedStatus: SMAppService.Status
    private var pendingUnregisterCompletion: (@Sendable (Error?) -> Void)?

    init(status: SMAppService.Status) {
        self.storedStatus = status
    }

    var status: SMAppService.Status {
        lock.withLock { storedStatus }
    }

    func register() throws {
        lock.withLock { storedStatus = .enabled }
    }

    func unregister(completionHandler: @escaping @Sendable (Error?) -> Void) {
        lock.withLock { pendingUnregisterCompletion = completionHandler }
    }

    func completeUnregister(error: Error?) {
        let completion: (@Sendable (Error?) -> Void)? = lock.withLock {
            if error == nil {
                storedStatus = .notRegistered
            }
            let handler = pendingUnregisterCompletion
            pendingUnregisterCompletion = nil
            return handler
        }
        completion?(error)
    }

    func openSystemSettingsLoginItems() {}
}

private final class EmptyExternalDeviceDiscovery: ExternalDeviceDiscovering, @unchecked Sendable {
    func discoverDevices() async -> [ExternalDevice] { [] }
    func observeDevices(
        _ onChange: @escaping @MainActor ([ExternalDevice]) -> Void
    ) -> any ExternalDeviceDiscoveryObservation {
        EmptyDiscoveryObservation()
    }
    func observeDiskEjectIntents(
        _ onIntent: @escaping @MainActor (DiskEjectIntent) -> Void
    ) -> any ExternalDeviceDiscoveryObservation {
        EmptyDiscoveryObservation()
    }
}

private final class EmptyDiscoveryObservation: ExternalDeviceDiscoveryObservation {
    func cancel() {}
}
