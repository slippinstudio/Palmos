import MenuBarExtraAccess
import SwiftUI

@main
struct PalmosApp: App {
    @NSApplicationDelegateAdaptor(PalmosAppDelegate.self) private var appDelegate
    @StateObject private var controller: PalmosAppController
    @StateObject private var settingsWindowActivator: SettingsWindowActivator
    private let windowActivationCoordinator: WindowActivationCoordinator
    private let onboardingLaunchGate: OnboardingLaunchGate
    private let onboardingWindowController: OnboardingWindowController
    private let applicationUpdater: ApplicationUpdateController
    private let applicationRelauncher: ApplicationRelaunchController

    init() {
        // Snapshot pre-onboarding persisted state before Sparkle initializes
        // and writes first-launch keys to UserDefaults.
        let onboardingLaunchGate = OnboardingLaunchGate()
        let controller = Self.makeController()
        let applicationUpdater = ApplicationUpdateController()
        let applicationRelauncher = ApplicationRelaunchController()
        let windowActivationCoordinator = WindowActivationCoordinator()
        let onboardingWindowController = OnboardingWindowController(
            controller: controller,
            updateController: applicationUpdater,
            activationCoordinator: windowActivationCoordinator,
            onCompleted: {
                onboardingLaunchGate.markCompleted()
            },
            onDismissed: {
                onboardingLaunchGate.markDismissed()
            }
        )
        _controller = StateObject(wrappedValue: controller)
        _settingsWindowActivator = StateObject(wrappedValue: SettingsWindowActivator(
            settings: controller.settings,
            launchAtLoginController: controller.launchAtLoginController,
            smartHelperManager: controller.smartHelperManager,
            onInstallOrUpdateHelper: { [weak controller] in
                controller?.installSMARTHelper()
            },
            onRefreshHelperStatus: { [weak controller] in
                controller?.refreshSMARTHelperStatus()
            },
            onRequestRelaunch: {
                applicationRelauncher.requestRelaunch(terminate: controller.quit)
            },
            updateController: applicationUpdater,
            onCheckForUpdates: { [weak applicationUpdater] in
                applicationUpdater?.checkForUpdates()
            },
            onReopenOnboarding: {
                onboardingWindowController.present()
            },
            activationCoordinator: windowActivationCoordinator
        ))
        self.windowActivationCoordinator = windowActivationCoordinator
        self.onboardingLaunchGate = onboardingLaunchGate
        self.onboardingWindowController = onboardingWindowController
        self.applicationUpdater = applicationUpdater
        self.applicationRelauncher = applicationRelauncher

        appDelegate.configureLaunchHandler { isLoginItem in
            if onboardingLaunchGate.evaluateAutomaticLaunch(isLoginItem: isLoginItem) == .presentOnboarding {
                onboardingWindowController.present()
            }
        }
    }

    @MainActor
    static func makeController(
        state: PalmosAppState? = nil,
        deviceIOTracker: DeviceIOTracker = DeviceIOTracker(),
        smartService: SMARTServiceClient? = nil,
        diskSampler: any DiskSampling = IOKitDiskSampler(),
        deviceDiscovery: (any ExternalDeviceDiscovering)? = nil,
        systemProfilerProvider: (any SystemProfilerProviding)? = nil,
        diskUtilAPFSProvider: (any DiskUtilAPFSProviding)? = nil,
        volumeCapacityRefresher: VolumeCapacityRefresher? = nil,
        ejectTargetResolver: (any EjectTargetResolving)? = nil,
        diskEjecter: any DiskEjecting = DiskArbitrationEjectClient(),
        appOccupancyScanner: any AppOccupancyScanning = AppOccupancyScanner()
    ) -> PalmosAppController {
        let identityMapper = ExternalDeviceDiscoveryMapper()
        let resolvedDeviceDiscovery = deviceDiscovery ?? LiveExternalDeviceDiscovery(mapper: identityMapper)
        let resolvedEjectTargetResolver = ejectTargetResolver ?? LiveEjectTargetResolver(
            snapshotProvider: LiveEjectTargetSnapshotProvider(mapper: identityMapper)
        )
        let smartService = smartService ?? SMARTServiceClient(deviceIOTracker: deviceIOTracker)
        let systemProfilerProvider = systemProfilerProvider ?? LiveSystemProfilerProvider(
            deviceIOTracker: deviceIOTracker
        )
        let diskUtilAPFSProvider = diskUtilAPFSProvider ?? LiveDiskUtilAPFSProvider(
            deviceIOTracker: deviceIOTracker
        )
        let volumeCapacityRefresher = volumeCapacityRefresher ?? VolumeCapacityRefresher(
            deviceIOTracker: deviceIOTracker
        )
        let ejectCoordinator = EjectCoordinator(
            resolver: resolvedEjectTargetResolver,
            quiescer: DeviceIOQuiescer(tracker: deviceIOTracker),
            ejecter: diskEjecter,
            occupancyScanner: OccupancyScanner(
                appScanner: appOccupancyScanner,
                helperScanner: smartService
            )
        )
        return PalmosAppController(
            state: state,
            smartService: smartService,
            diskSampler: diskSampler,
            deviceDiscovery: resolvedDeviceDiscovery,
            systemProfilerProvider: systemProfilerProvider,
            diskUtilAPFSProvider: diskUtilAPFSProvider,
            volumeCapacityRefresher: volumeCapacityRefresher,
            deviceIOTracker: deviceIOTracker,
            ejectCoordinator: ejectCoordinator
        )
    }

    var body: some Scene {
        MenuBarExtra(
            "Palmos",
            systemImage: MenuBarIcon.systemImageName(
                hasConnectedDevices: controller.panelDevices.isEmpty == false
            )
        ) {
            MenuBarRootView(controller: controller, settingsWindowActivator: settingsWindowActivator)
        }
        .menuBarExtraAccess(isPresented: $controller.isMenuBarPanelPresented)
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings") {
                    settingsWindowActivator.open()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .appTermination) {
                Button("Quit Palmos") {
                    controller.quit()
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }
    }
}

enum MenuBarIcon {
    static func systemImageName(hasConnectedDevices: Bool) -> String {
        hasConnectedDevices ? "externaldrive.fill" : "externaldrive"
    }
}
