import AppKit
import CoreServices
import Foundation
import OnboardKit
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

    func testStep2UsesNativeTasksStepAndMapsEverySMARTHelperStatus() throws {
        var installCallCount = 0
        let callbacks = makeNoopSurfaceCallbacks(onInstallHelper: { installCallCount += 1 })

        func extractTaskItem(for status: SMARTHelperStatus) throws -> (OnboardStep, OnboardTaskItem) {
            let snapshot = makeSnapshot(helperStatus: status)
            let steps = LiveOnboardSurface.makeSteps(from: snapshot, callbacks: callbacks)
            XCTAssertEqual(steps.count, 4)
            let step = steps[1]
            XCTAssertEqual(step.id, LiveOnboardSurface.smartHelperStepID)
            XCTAssertTrue(step.canContinue)
            guard case .tasks(let content) = step.kind else {
                XCTFail("Expected Step 2 to be .tasks for \(status)")
                throw XCTSkip("Step 2 was not .tasks")
            }
            XCTAssertEqual(content.items.count, 1)
            return (step, content.items[0])
        }

        let (_, notInstalledItem) = try extractTaskItem(for: .notInstalled)
        XCTAssertEqual(notInstalledItem.status, .pending)
        XCTAssertFalse(notInstalledItem.isRequired)
        XCTAssertEqual(notInstalledItem.primaryAction?.title, String(localized: "Install"))
        if case .system(let name, _) = notInstalledItem.icon {
            XCTAssertEqual(name, "externaldrive.badge.checkmark")
        } else {
            XCTFail("Expected .system icon")
        }
        notInstalledItem.primaryAction?.perform()
        XCTAssertEqual(installCallCount, 1)

        let (_, checkingItem) = try extractTaskItem(for: .checking)
        XCTAssertEqual(checkingItem.status, .checking)
        XCTAssertFalse(checkingItem.isRequired)
        XCTAssertNil(checkingItem.primaryAction)

        let (_, installingItem) = try extractTaskItem(for: .installing)
        XCTAssertEqual(installingItem.status, .running(progress: nil))
        XCTAssertFalse(installingItem.isRequired)
        XCTAssertNil(installingItem.primaryAction)

        let (_, installedItem) = try extractTaskItem(for: .installed)
        XCTAssertEqual(installedItem.status, .completed)
        XCTAssertFalse(installedItem.isRequired)
        XCTAssertNil(installedItem.primaryAction)

        for updateStatus in [
            SMARTHelperStatus.companionUnavailable,
            .monitoringUpdateRequired,
            .updateRequired
        ] {
            let (_, updateItem) = try extractTaskItem(for: updateStatus)
            XCTAssertEqual(updateItem.status, .pending)
            XCTAssertFalse(updateItem.isRequired)
            XCTAssertEqual(updateItem.primaryAction?.title, String(localized: "Update"))
        }

        let (_, inspectionFailedItem) = try extractTaskItem(for: .inspectionFailed("verify error"))
        XCTAssertEqual(inspectionFailedItem.status, .failed)
        XCTAssertFalse(inspectionFailedItem.isRequired)
        XCTAssertEqual(inspectionFailedItem.primaryAction?.title, String(localized: "Repair"))
        XCTAssertTrue(inspectionFailedItem.detail?.contains("verify error") == true)

        let (_, installationFailedItem) = try extractTaskItem(for: .installationFailed("install error"))
        XCTAssertEqual(installationFailedItem.status, .failed)
        XCTAssertFalse(installationFailedItem.isRequired)
        XCTAssertEqual(installationFailedItem.primaryAction?.title, String(localized: "Try Again"))
        XCTAssertTrue(installationFailedItem.detail?.contains("install error") == true)
    }

    func testConfigurationUsesNativeTaskCopyWithoutCheckingWorkaround() {
        let config = LiveOnboardSurface.makeConfiguration()
        let copy = config.resolvedCopy
        let defaults = OnboardChromeCopy.defaults(for: config.locale)

        XCTAssertEqual(copy.checking, defaults.checking)
        XCTAssertEqual(copy.taskRunning, String(localized: "Installing"))
        XCTAssertEqual(copy.taskCompleted, String(localized: "Installed"))
    }

    func testLiveOnboardSurfaceLocksNavigationAndCloseOnlyWhileInstalling() throws {
        let callbacks = makeNoopSurfaceCallbacks()
        let notInstalledSnapshot = makeSnapshot(helperStatus: .notInstalled)
        XCTAssertFalse(notInstalledSnapshot.isBusy)

        let surface = LiveOnboardSurface(snapshot: notInstalledSnapshot, callbacks: callbacks)
        let window = try XCTUnwrap(surface.window)

        XCTAssertFalse(surface.isBusy)
        XCTAssertTrue(surface.windowController.windowShouldClose(window))

        // Routine status checking must never lock onboarding navigation or window close.
        let routineCheckingSnapshot = makeSnapshot(helperStatus: .checking)
        XCTAssertFalse(routineCheckingSnapshot.isBusy)
        surface.update(snapshot: routineCheckingSnapshot)
        XCTAssertFalse(surface.isBusy)
        XCTAssertTrue(surface.windowController.windowShouldClose(window))

        let installingSnapshot = makeSnapshot(helperStatus: .installing)
        XCTAssertTrue(installingSnapshot.isBusy)
        surface.update(snapshot: installingSnapshot)
        XCTAssertTrue(surface.isBusy)
        XCTAssertFalse(surface.windowController.windowShouldClose(window))

        // Post-install verification checking must keep onboarding locked until a terminal status.
        let postInstallCheckingSnapshot = makeSnapshot(
            helperStatus: .checking,
            isHelperInstallInProgress: true
        )
        XCTAssertTrue(postInstallCheckingSnapshot.isBusy)
        surface.update(snapshot: postInstallCheckingSnapshot)
        XCTAssertTrue(surface.isBusy)
        XCTAssertFalse(surface.windowController.windowShouldClose(window))

        let installedSnapshot = makeSnapshot(helperStatus: .installed)
        XCTAssertFalse(installedSnapshot.isBusy)
        surface.update(snapshot: installedSnapshot)
        XCTAssertFalse(surface.isBusy)
        XCTAssertTrue(surface.windowController.windowShouldClose(window))

        let initialBusySurface = LiveOnboardSurface(snapshot: installingSnapshot, callbacks: callbacks)
        let initialBusyWindow = try XCTUnwrap(initialBusySurface.window)
        XCTAssertTrue(initialBusySurface.isBusy)
        XCTAssertFalse(initialBusySurface.windowController.windowShouldClose(initialBusyWindow))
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
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)
        await waitUntil { helperManager.status == .installed }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperRow.state, .installed)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 0)

        capturedSurface?.simulateDismissed()
    }

    func testPresentingOnboardingWhileInstallingBringsToFrontAndPreservesPostInstallBringToFront() async {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let application = TestOnboardingApplication()
        let coordinator = WindowActivationCoordinator(application: application)
        let inspector = SequencedHelperInspector(inspections: [.notInstalled, .installed])
        let installer = ControlledOnboardingHelperInstaller()
        let helperManager = SMARTHelperManager(
            inspector: inspector,
            installer: installer,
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
        XCTAssertEqual(capturedSurface?.presentCount, 1)
        await waitUntil { helperManager.status == .notInstalled }

        capturedSurface?.callbacks.onInstallHelper()
        await installer.waitUntilInstallStarts()
        await waitUntil { helperManager.status == .installing }

        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .installing)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 0)

        // Re-invoking present() while already presenting and installing must not replay present()
        // or reset shouldBringToFrontAfterInstall.
        controller.isMenuBarPanelPresented = true
        onboarding.present()
        XCTAssertFalse(controller.isMenuBarPanelPresented)
        XCTAssertEqual(capturedSurface?.presentCount, 1)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 1)
        XCTAssertTrue(coordinator.isOpen(.onboarding))
        XCTAssertEqual(application.activationPolicies, [.regular, .regular])

        await installer.finishInstall()
        await waitUntil { helperManager.status == .installed }

        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .installed)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 2)

        capturedSurface?.simulateDismissed()
    }

    func testPostInstallVerificationKeepsBusyTrueUntilTerminalStatusAndIgnoresRefresh() async {
        let suiteName = "OnboardingIntegrationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let application = TestOnboardingApplication()
        let coordinator = WindowActivationCoordinator(application: application)
        let inspector = ControlledOnboardingHelperInspector()
        let installer = ControlledOnboardingHelperInstaller()
        let helperManager = SMARTHelperManager(
            inspector: inspector,
            installer: installer,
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

        // 1. Initial routine check keeps isBusy == false.
        onboarding.present()
        await inspector.waitUntilInspectionStarts(count: 1)
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .checking)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isHelperInstallInProgress, false)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)

        await inspector.finishCurrentInspection(with: .notInstalled)
        await waitUntil { helperManager.status == .notInstalled }
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)

        // 2. Installing transitions into post-install checking while keeping isBusy == true.
        capturedSurface?.callbacks.onInstallHelper()
        await installer.waitUntilInstallStarts()
        await waitUntil { helperManager.status == .installing }
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)

        await installer.finishInstall()
        await inspector.waitUntilInspectionStarts(count: 2)
        await waitUntil { helperManager.status == .checking }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .checking)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isHelperInstallInProgress, true)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)

        // 3. Routine refresh calls during post-install verification must not cancel verification.
        helperManager.refreshStatus()
        capturedSurface?.callbacks.onRefreshHelperStatus()
        let countDuringPostInstall = await inspector.inspectionCount
        XCTAssertEqual(countDuringPostInstall, 2)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)

        // 4. Terminal inspection failure unlocks isBusy.
        await inspector.finishCurrentInspection(with: .failed("verify timeout"))
        await waitUntil { helperManager.status == .inspectionFailed("verify timeout") }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .inspectionFailed("verify timeout"))
        XCTAssertEqual(capturedSurface?.latestSnapshot.isHelperInstallInProgress, false)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 0)

        // 5. Retry install -> post-install checking -> .installed unlocks isBusy and brings to front.
        capturedSurface?.callbacks.onInstallHelper()
        await installer.waitUntilInstallStarts(count: 2)
        await waitUntil { helperManager.status == .installing }
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)

        await installer.finishInstall()
        await inspector.waitUntilInspectionStarts(count: 3)
        await waitUntil { helperManager.status == .checking }
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, true)

        await inspector.finishCurrentInspection(with: .installed)
        await waitUntil { helperManager.status == .installed }
        XCTAssertEqual(capturedSurface?.latestSnapshot.helperStatus, .installed)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isHelperInstallInProgress, false)
        XCTAssertEqual(capturedSurface?.latestSnapshot.isBusy, false)
        XCTAssertEqual(capturedSurface?.bringToFrontCount, 1)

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

    private func makeSnapshot(
        helperStatus: SMARTHelperStatus,
        isHelperInstallInProgress: Bool? = nil
    ) -> OnboardingRenderSnapshot {
        OnboardingRenderSnapshot(
            helperStatus: helperStatus,
            isHelperInstallInProgress: isHelperInstallInProgress,
            helperRow: OnboardingHelperRowModel(status: helperStatus),
            temperatureUnit: .celsius,
            launchAtLoginEnabled: false,
            launchAtLoginNeedsApproval: false,
            launchAtLoginError: nil,
            applicationLanguage: .system,
            initialLanguage: .system,
            updateSchedule: .daily,
            automaticallyInstallsUpdates: false
        )
    }

    private func makeNoopSurfaceCallbacks(
        onRefreshHelperStatus: @escaping @MainActor @Sendable () -> Void = {},
        onInstallHelper: @escaping @MainActor @Sendable () -> Void = {}
    ) -> OnboardingSurfaceCallbacks {
        OnboardingSurfaceCallbacks(
            onRefreshHelperStatus: onRefreshHelperStatus,
            onInstallHelper: onInstallHelper,
            onSelectTemperatureUnit: { _ in },
            onSetLaunchAtLogin: { _ in },
            onSelectLanguage: { _ in },
            onSelectUpdateSchedule: { _ in },
            onSetAutomaticallyInstallsUpdates: { _ in },
            onCompleted: {},
            onDismissed: {}
        )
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

private actor ControlledOnboardingHelperInstaller: HelperInstalling {
    private(set) var installCount = 0
    private var continuation: CheckedContinuation<Void, Error>?

    func install() async throws {
        installCount += 1
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilInstallStarts(count expectedCount: Int = 1) async {
        while installCount < expectedCount || continuation == nil {
            await Task.yield()
        }
    }

    func finishInstall(error: Error? = nil) {
        if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume(returning: ())
        }
        continuation = nil
    }
}

private actor ControlledOnboardingHelperInspector: SMARTHelperInspecting {
    private(set) var inspectionCount = 0
    private var continuation: CheckedContinuation<SMARTHelperInspection, Never>?

    func inspectSMARTHelper() async -> SMARTHelperInspection {
        inspectionCount += 1
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilInspectionStarts(count expectedCount: Int) async {
        while inspectionCount < expectedCount || continuation == nil {
            await Task.yield()
        }
    }

    func finishCurrentInspection(with inspection: SMARTHelperInspection) {
        continuation?.resume(returning: inspection)
        continuation = nil
    }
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
