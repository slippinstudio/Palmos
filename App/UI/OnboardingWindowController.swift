import AppKit
import Combine
import OnboardKit

import PalmosCore

enum OnboardingHelperRowState: Equatable, Sendable {
    case checking
    case installing
    case installed
    case actionRequired(actionTitle: String)
    case failed(actionTitle: String, reason: String)
}

struct OnboardingHelperRowModel: Equatable, Sendable {
    let title: String
    let description: String
    let systemImage: String
    let isRequired: Bool
    let state: OnboardingHelperRowState

    init(status: SMARTHelperStatus) {
        self.title = String(localized: "SMART Helper")
        self.isRequired = false

        switch status {
        case .notInstalled:
            self.description = String(localized: "Install the helper to enable health and temperature data.")
            self.systemImage = "externaldrive.badge.checkmark"
            self.state = .actionRequired(actionTitle: String(localized: "Install"))
        case .checking:
            self.description = String(localized: "Palmos is checking the installed helper.")
            self.systemImage = "externaldrive.badge.checkmark"
            self.state = .checking
        case .installing:
            self.description = String(localized: "macOS may ask for administrator approval.")
            self.systemImage = "arrow.down.app"
            self.state = .installing
        case .installed:
            self.description = String(localized: "Health and temperature monitoring is available.")
            self.systemImage = "checkmark.shield.fill"
            self.state = .installed
        case .companionUnavailable:
            self.description = String(localized: "The helper is installed, but its trusted smartctl companion is unavailable.")
            self.systemImage = "exclamationmark.shield.fill"
            self.state = .actionRequired(actionTitle: String(localized: "Update"))
        case .monitoringUpdateRequired:
            self.description = String(localized: "Safe-eject checks remain available, but SMART monitoring requires a helper update.")
            self.systemImage = "arrow.triangle.2.circlepath.circle"
            self.state = .actionRequired(actionTitle: String(localized: "Update"))
        case .updateRequired:
            self.description = String(localized: "Update the helper to match this version of Palmos.")
            self.systemImage = "arrow.triangle.2.circlepath.circle"
            self.state = .actionRequired(actionTitle: String(localized: "Update"))
        case .inspectionFailed(let error):
            self.description = String(localized: "Palmos could not verify the SMART helper.")
            self.systemImage = "xmark.shield"
            self.state = .failed(actionTitle: String(localized: "Repair"), reason: error)
        case .installationFailed(let error):
            self.description = String(localized: "The SMART Helper installation did not complete.")
            self.systemImage = "xmark.shield"
            self.state = .failed(actionTitle: String(localized: "Try Again"), reason: error)
        }
    }
}

struct OnboardingRenderSnapshot: Equatable, Sendable {
    let helperStatus: SMARTHelperStatus
    let helperRow: OnboardingHelperRowModel
    let temperatureUnit: TemperatureUnit
    let launchAtLoginEnabled: Bool
    let launchAtLoginNeedsApproval: Bool
    let launchAtLoginError: String?
    let applicationLanguage: ApplicationLanguage
    let initialLanguage: ApplicationLanguage
    let updateSchedule: UpdateCheckSchedule
    let automaticallyInstallsUpdates: Bool

    var preferenceItemIDs: [String] {
        var ids = [
            "temperatureUnit",
            "launchAtLogin",
            "applicationLanguage",
            "updateCheckSchedule"
        ]
        if updateSchedule != .never {
            ids.append("automaticallyInstallsUpdates")
        }
        return ids
    }
}

@MainActor
struct OnboardingSurfaceCallbacks {
    let onRefreshHelperStatus: @MainActor @Sendable () -> Void
    let onInstallHelper: @MainActor @Sendable () -> Void
    let onSelectTemperatureUnit: @MainActor @Sendable (TemperatureUnit) -> Void
    let onSetLaunchAtLogin: @MainActor @Sendable (Bool) -> Void
    let onSelectLanguage: @MainActor @Sendable (ApplicationLanguage) -> Void
    let onSelectUpdateSchedule: @MainActor @Sendable (UpdateCheckSchedule) -> Void
    let onSetAutomaticallyInstallsUpdates: @MainActor @Sendable (Bool) -> Void
    let onCompleted: @MainActor @Sendable () -> Void
    let onDismissed: @MainActor @Sendable () -> Void
}

@MainActor
protocol OnboardingSurfacePresenting: AnyObject {
    var window: NSWindow? { get }
    func present(snapshot: OnboardingRenderSnapshot)
    func update(snapshot: OnboardingRenderSnapshot)
    func bringToFront()
    func close()
}

/// Wraps `OnboardWindowController` with Palmos's onboarding flow, live SMART
/// Helper status observation, and shared window activation ownership.
@MainActor
final class OnboardingWindowController {
    private let controller: PalmosAppController
    private let updateController: ApplicationUpdateController
    private let activationCoordinator: WindowActivationCoordinator
    private let onCompleted: () -> Void
    private let onDismissed: () -> Void
    private let makeSurface: (OnboardingRenderSnapshot, OnboardingSurfaceCallbacks) -> any OnboardingSurfacePresenting

    private var surface: (any OnboardingSurfacePresenting)?
    private var cancellables: Set<AnyCancellable> = []
    private var keyWindowObserver: AnyCancellable?
    private let initialLanguage: ApplicationLanguage
    private var shouldBringToFrontAfterInstall = false
    private var isPresenting = false

    init(
        controller: PalmosAppController,
        updateController: ApplicationUpdateController,
        activationCoordinator: WindowActivationCoordinator,
        onCompleted: @escaping () -> Void = {},
        onDismissed: @escaping () -> Void = {},
        makeSurface: ((OnboardingRenderSnapshot, OnboardingSurfaceCallbacks) -> any OnboardingSurfacePresenting)? = nil
    ) {
        self.controller = controller
        self.updateController = updateController
        self.activationCoordinator = activationCoordinator
        self.onCompleted = onCompleted
        self.onDismissed = onDismissed
        self.initialLanguage = controller.settings.applicationLanguage
        self.makeSurface = makeSurface ?? { snapshot, callbacks in
            LiveOnboardSurface(snapshot: snapshot, callbacks: callbacks)
        }
    }

    func present() {
        controller.isMenuBarPanelPresented = false
        shouldBringToFrontAfterInstall = false
        isPresenting = true

        let surface = resolvedSurface()
        bindLiveState()
        bindKeyWindowObserver(for: surface.window)

        controller.launchAtLoginController.refreshStatus()
        refreshHelperStatusIfAppropriate()

        let snapshot = makeSnapshot()
        activationCoordinator.windowWillOpen(.onboarding)
        surface.present(snapshot: snapshot)
    }

    func close() {
        surface?.close()
    }

    var currentSnapshot: OnboardingRenderSnapshot {
        makeSnapshot()
    }

    private func resolvedSurface() -> any OnboardingSurfacePresenting {
        if let surface {
            return surface
        }
        let callbacks = OnboardingSurfaceCallbacks(
            onRefreshHelperStatus: { [weak self] in
                self?.refreshHelperStatusIfAppropriate()
            },
            onInstallHelper: { [weak self] in
                guard let self else { return }
                if self.controller.smartHelperManager.status != .checking {
                    self.shouldBringToFrontAfterInstall = true
                }
                self.controller.installSMARTHelper()
            },
            onSelectTemperatureUnit: { [weak self] unit in
                self?.controller.settings.temperatureUnit = unit
            },
            onSetLaunchAtLogin: { [weak self] enabled in
                guard let self else { return }
                controller.launchAtLoginController.setEnabled(enabled)
                if enabled && controller.launchAtLoginController.needsApproval {
                    controller.launchAtLoginController.openLoginItemsSettings()
                }
                // Reconcile immediately only when a synchronous update was rejected;
                // async unregister settles through the Combine status subscription.
                if controller.launchAtLoginController.isUpdating == false
                    && controller.launchAtLoginController.isEnabled != enabled {
                    syncPresentation()
                }
            },
            onSelectLanguage: { [weak self] language in
                self?.controller.settings.setApplicationLanguage(language)
            },
            onSelectUpdateSchedule: { [weak self] schedule in
                self?.updateController.setUpdateCheckSchedule(schedule)
            },
            onSetAutomaticallyInstallsUpdates: { [weak self] enabled in
                self?.updateController.setAutomaticallyInstallsUpdates(enabled)
            },
            onCompleted: { [weak self] in
                self?.handleCompleted()
            },
            onDismissed: { [weak self] in
                self?.handleDismissed()
            }
        )
        let created = makeSurface(makeSnapshot(), callbacks)
        surface = created
        return created
    }

    private func bindLiveState() {
        cancellables.removeAll()

        controller.smartHelperManager.$status
            .dropFirst()
            .sink { [weak self] newStatus in
                guard let self, self.isPresenting else { return }
                self.syncPresentation(helperStatus: newStatus)
                switch newStatus {
                case .installing:
                    self.shouldBringToFrontAfterInstall = true
                case .checking:
                    break
                case .installed:
                    if self.shouldBringToFrontAfterInstall {
                        self.shouldBringToFrontAfterInstall = false
                        self.surface?.bringToFront()
                    }
                case .notInstalled, .companionUnavailable, .monitoringUpdateRequired,
                     .updateRequired, .inspectionFailed, .installationFailed:
                    self.shouldBringToFrontAfterInstall = false
                }
            }
            .store(in: &cancellables)

        controller.launchAtLoginController.$status
            .dropFirst()
            .sink { [weak self] newStatus in
                guard let self, self.isPresenting else { return }
                let isEnabled = newStatus == .enabled || newStatus == .requiresApproval
                let needsApproval = newStatus == .requiresApproval
                self.syncPresentation(
                    launchAtLoginEnabled: isEnabled,
                    launchAtLoginNeedsApproval: needsApproval
                )
            }
            .store(in: &cancellables)

        controller.launchAtLoginController.$lastErrorMessage
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] newError in
                guard let self, self.isPresenting else { return }
                // Skip mid-flight error clears while setEnabled(false) is awaiting async unregister,
                // so we do not push a stale launchAtLoginEnabled=true snapshot before completion.
                guard self.controller.launchAtLoginController.isUpdating == false else { return }
                self.syncPresentation(launchAtLoginError: .some(newError))
            }
            .store(in: &cancellables)

        controller.settings.$temperatureUnit
            .dropFirst()
            .sink { [weak self] unit in
                guard let self, self.isPresenting else { return }
                self.syncPresentation(temperatureUnit: unit)
            }
            .store(in: &cancellables)

        controller.settings.$applicationLanguage
            .dropFirst()
            .sink { [weak self] language in
                guard let self, self.isPresenting else { return }
                self.syncPresentation(applicationLanguage: language)
            }
            .store(in: &cancellables)

        updateController.$updateCheckSchedule
            .dropFirst()
            .sink { [weak self] schedule in
                guard let self, self.isPresenting else { return }
                self.syncPresentation(updateSchedule: schedule)
            }
            .store(in: &cancellables)

        updateController.$automaticallyInstallsUpdates
            .dropFirst()
            .sink { [weak self] autoInstall in
                guard let self, self.isPresenting else { return }
                self.syncPresentation(automaticallyInstallsUpdates: autoInstall)
            }
            .store(in: &cancellables)
    }

    private func bindKeyWindowObserver(for window: NSWindow?) {
        guard let window else {
            keyWindowObserver = nil
            return
        }
        keyWindowObserver = NotificationCenter.default
            .publisher(for: NSWindow.didBecomeKeyNotification, object: window)
            .sink { [weak self] _ in
                self?.controller.launchAtLoginController.refreshStatus()
            }
    }

    private func handleCompleted() {
        endPresentation()
        onCompleted()
    }

    private func handleDismissed() {
        endPresentation()
        onDismissed()
    }

    private func endPresentation() {
        isPresenting = false
        shouldBringToFrontAfterInstall = false
        cancellables.removeAll()
        keyWindowObserver = nil
        activationCoordinator.windowDidClose(.onboarding)
    }

    private func refreshHelperStatusIfAppropriate() {
        switch controller.smartHelperManager.status {
        case .installing, .installationFailed:
            return
        case .notInstalled, .checking, .installed, .companionUnavailable,
             .monitoringUpdateRequired, .updateRequired, .inspectionFailed:
            controller.refreshSMARTHelperStatus()
        }
    }

    private func syncPresentation(
        helperStatus: SMARTHelperStatus? = nil,
        temperatureUnit: TemperatureUnit? = nil,
        launchAtLoginEnabled: Bool? = nil,
        launchAtLoginNeedsApproval: Bool? = nil,
        launchAtLoginError: String?? = nil,
        applicationLanguage: ApplicationLanguage? = nil,
        updateSchedule: UpdateCheckSchedule? = nil,
        automaticallyInstallsUpdates: Bool? = nil
    ) {
        let snapshot = makeSnapshot(
            helperStatus: helperStatus,
            temperatureUnit: temperatureUnit,
            launchAtLoginEnabled: launchAtLoginEnabled,
            launchAtLoginNeedsApproval: launchAtLoginNeedsApproval,
            launchAtLoginError: launchAtLoginError,
            applicationLanguage: applicationLanguage,
            updateSchedule: updateSchedule,
            automaticallyInstallsUpdates: automaticallyInstallsUpdates
        )
        surface?.update(snapshot: snapshot)
    }

    private func makeSnapshot(
        helperStatus: SMARTHelperStatus? = nil,
        temperatureUnit: TemperatureUnit? = nil,
        launchAtLoginEnabled: Bool? = nil,
        launchAtLoginNeedsApproval: Bool? = nil,
        launchAtLoginError: String?? = nil,
        applicationLanguage: ApplicationLanguage? = nil,
        updateSchedule: UpdateCheckSchedule? = nil,
        automaticallyInstallsUpdates: Bool? = nil
    ) -> OnboardingRenderSnapshot {
        let resolvedHelperStatus = helperStatus ?? controller.smartHelperManager.status
        return OnboardingRenderSnapshot(
            helperStatus: resolvedHelperStatus,
            helperRow: OnboardingHelperRowModel(status: resolvedHelperStatus),
            temperatureUnit: temperatureUnit ?? controller.settings.temperatureUnit,
            launchAtLoginEnabled: launchAtLoginEnabled ?? controller.launchAtLoginController.isEnabled,
            launchAtLoginNeedsApproval: launchAtLoginNeedsApproval ?? controller.launchAtLoginController.needsApproval,
            launchAtLoginError: launchAtLoginError ?? controller.launchAtLoginController.lastErrorMessage,
            applicationLanguage: applicationLanguage ?? controller.settings.applicationLanguage,
            initialLanguage: initialLanguage,
            updateSchedule: updateSchedule ?? updateController.updateCheckSchedule,
            automaticallyInstallsUpdates: automaticallyInstallsUpdates ?? updateController.automaticallyInstallsUpdates
        )
    }
}

@MainActor
private final class LiveOnboardSurface: OnboardingSurfacePresenting {
    private let callbacks: OnboardingSurfaceCallbacks
    private let windowController: OnboardWindowController

    init(snapshot: OnboardingRenderSnapshot, callbacks: OnboardingSurfaceCallbacks) {
        self.callbacks = callbacks
        self.windowController = OnboardWindowController(
            steps: Self.makeSteps(from: snapshot, callbacks: callbacks),
            configuration: Self.makeConfiguration(for: snapshot.helperStatus),
            windowTitle: "Palmos",
            onCompleted: callbacks.onCompleted,
            onDismissed: callbacks.onDismissed
        )
    }

    var window: NSWindow? {
        windowController.window
    }

    func present(snapshot: OnboardingRenderSnapshot) {
        update(snapshot: snapshot)
        windowController.present(replayIntro: true)
    }

    func update(snapshot: OnboardingRenderSnapshot) {
        windowController.update(
            steps: Self.makeSteps(from: snapshot, callbacks: callbacks),
            configuration: Self.makeConfiguration(for: snapshot.helperStatus)
        )
    }

    func bringToFront() {
        windowController.bringToFront()
    }

    func close() {
        windowController.closeWindow()
    }

    private static func makeConfiguration(for helperStatus: SMARTHelperStatus) -> OnboardConfiguration {
        let locale = Bundle.main.preferredLocalizations.first.flatMap(OnboardLocale.init(rawValue:)) ?? .en
        var copy = OnboardChromeCopy.resolved(for: locale)
        copy.granted = String(localized: "Installed")
        if helperStatus == .installing {
            copy.checking = String(localized: "Installing")
        }
        #if DEBUG
        let showsRestartButton = true
        #else
        let showsRestartButton = false
        #endif
        return OnboardConfiguration(
            showsRestartButton: showsRestartButton,
            locale: locale,
            chromeCopy: copy
        )
    }

    private static func makeSteps(
        from snapshot: OnboardingRenderSnapshot,
        callbacks: OnboardingSurfaceCallbacks
    ) -> [OnboardStep] {
        [
            .welcome(.init(
                title: String(localized: "Welcome to Palmos"),
                subtitle: String(localized: "Monitor external drives, throughput, capacity, and SMART health from your menu bar.")
            )),
            .permissions(makePermissionsContent(from: snapshot, callbacks: callbacks)),
            .preferences(
                id: "preferences",
                .init(
                    title: String(localized: "Preferences"),
                    subtitle: String(localized: "Choose how Palmos displays temperatures, launches, and checks for updates."),
                    items: makePreferenceItems(from: snapshot, callbacks: callbacks)
                )
            ),
            .complete(.init(
                title: String(localized: "You're All Set"),
                subtitle: String(localized: "Palmos lives in your menu bar. Click the drive icon anytime to inspect external drives or eject safely.")
            ))
        ]
    }

    private static func makePermissionsContent(
        from snapshot: OnboardingRenderSnapshot,
        callbacks: OnboardingSurfaceCallbacks
    ) -> OnboardPermissionsContent {
        let row = snapshot.helperRow
        let permissionStatus: OnboardPermissionStatus
        let actionTitle: String?

        switch row.state {
        case .checking, .installing:
            permissionStatus = .checking
            actionTitle = nil
        case .installed:
            permissionStatus = .granted
            actionTitle = nil
        case .actionRequired(let title):
            permissionStatus = .notGranted
            actionTitle = title
        case .failed(let title, let reason):
            permissionStatus = .denied(reason)
            actionTitle = title
        }

        return OnboardPermissionsContent(
            title: String(localized: "SMART Helper"),
            subtitle: String(localized: "Install the optional privileged helper to read SMART health and temperature data and scan busy processes during safe eject."),
            items: [
                OnboardPermissionItem(
                    id: "smartHelper",
                    systemImage: row.systemImage,
                    title: row.title,
                    description: row.description,
                    isRequired: row.isRequired,
                    status: permissionStatus,
                    actionTitle: actionTitle,
                    onRequest: callbacks.onInstallHelper
                )
            ],
            allowsContinueWithoutRequired: true,
            onRefresh: callbacks.onRefreshHelperStatus
        )
    }

    private static func makePreferenceItems(
        from snapshot: OnboardingRenderSnapshot,
        callbacks: OnboardingSurfaceCallbacks
    ) -> [OnboardPreferenceItem] {
        let launchAtLoginSubtitle: String?
        if snapshot.launchAtLoginNeedsApproval {
            launchAtLoginSubtitle = String(localized: "Approval needed in Login Items Settings.")
        } else if let error = snapshot.launchAtLoginError, error.isEmpty == false {
            launchAtLoginSubtitle = error
        } else {
            launchAtLoginSubtitle = nil
        }

        var items: [OnboardPreferenceItem] = [
            .picker(
                id: "temperatureUnit",
                systemImage: "thermometer.medium",
                title: String(localized: "Temperature Unit"),
                options: [
                    OnboardPickerOption(
                        id: TemperatureUnit.celsius.rawValue,
                        title: String(localized: "Celsius")
                    ),
                    OnboardPickerOption(
                        id: TemperatureUnit.fahrenheit.rawValue,
                        title: String(localized: "Fahrenheit")
                    )
                ],
                selection: snapshot.temperatureUnit.rawValue,
                onChange: { rawValue in
                    guard let unit = TemperatureUnit(rawValue: rawValue) else { return }
                    callbacks.onSelectTemperatureUnit(unit)
                }
            ),
            .toggle(
                id: "launchAtLogin",
                systemImage: "power",
                title: String(localized: "Launch at Login"),
                subtitle: launchAtLoginSubtitle,
                isOn: snapshot.launchAtLoginEnabled,
                onChange: callbacks.onSetLaunchAtLogin
            ),
            .picker(
                id: "applicationLanguage",
                systemImage: "globe",
                title: String(localized: "App Language"),
                subtitle: snapshot.applicationLanguage != snapshot.initialLanguage
                    ? String(localized: "Takes effect after restarting Palmos.")
                    : nil,
                options: ApplicationLanguage.allCases.map {
                    OnboardPickerOption(id: $0.rawValue, title: $0.localizedDisplayName)
                },
                selection: snapshot.applicationLanguage.rawValue,
                onChange: { rawValue in
                    guard let language = ApplicationLanguage(rawValue: rawValue) else { return }
                    callbacks.onSelectLanguage(language)
                }
            ),
            .picker(
                id: "updateCheckSchedule",
                systemImage: "arrow.triangle.2.circlepath",
                title: String(localized: "Check for Updates"),
                options: UpdateCheckSchedule.allCases.map {
                    OnboardPickerOption(id: $0.rawValue, title: $0.localizedTitle)
                },
                selection: snapshot.updateSchedule.rawValue,
                onChange: { rawValue in
                    guard let schedule = UpdateCheckSchedule(rawValue: rawValue) else { return }
                    callbacks.onSelectUpdateSchedule(schedule)
                }
            )
        ]

        if snapshot.updateSchedule != .never {
            items.append(
                .toggle(
                    id: "automaticallyInstallsUpdates",
                    systemImage: "sparkles",
                    title: String(localized: "Automatically install updates"),
                    isOn: snapshot.automaticallyInstallsUpdates,
                    onChange: callbacks.onSetAutomaticallyInstallsUpdates
                )
            )
        }

        return items
    }
}

private extension ApplicationLanguage {
    var localizedDisplayName: String {
        switch self {
        case .system: String(localized: "Follow System")
        case .english: String(localized: "English")
        case .simplifiedChinese: String(localized: "简体中文")
        case .traditionalChinese: String(localized: "繁體中文")
        }
    }
}
