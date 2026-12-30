import AppKit
import CoreServices
import Foundation

import PalmosCore

enum OnboardingLaunchDecision: Equatable, Sendable {
    case presentOnboarding
    case suppressForTestEnvironment
    case skipAlreadyHandled
    case skipForExistingUser
    case suppressForLoginItem
}

enum OnboardingPersistedState: String, Equatable, Sendable {
    case pending
    case completed
    case skippedForExistingUser
}

/// Evaluates whether the first-run onboarding window should open automatically
/// on launch. First-launch classification is persisted at initialization time
/// before Sparkle writes startup defaults, so a login-item launch or early quit
/// cannot later be misclassified as an upgraded existing user.
@MainActor
final class OnboardingLaunchGate {
    static let stateDefaultsKey = "palmos.onboarding.state"
    static let completedDefaultsKey = "palmos.onboarding.completed"
    static let skippedForExistingUserDefaultsKey = "palmos.onboarding.skippedForExistingUser"

    static let preOnboardingIndicatorKeys: [String] = [
        AppSettings.temperatureUnitDefaultsKey,
        AppSettings.hiddenPanelDetailSectionsDefaultsKey,
        AppSettings.applicationLanguageDefaultsKey,
        ApplicationUpdateController.scheduleDefaultsKey,
        ApplicationUpdateController.autoInstallDefaultsKey,
        "SUHasLaunchedBefore",
        "SULastCheckTime",
        "SUEnableAutomaticChecks"
    ]

    private enum InitialResolution {
        case alreadyHandled
        case existingUser
        case pending
    }

    private let defaults: UserDefaults
    private let isTestEnvironment: Bool
    private let initialResolution: InitialResolution
    private var didReportExistingUserSkip = false

    init(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.defaults = defaults
        let isTestEnvironment = environment["XCTestConfigurationFilePath"] != nil
        self.isTestEnvironment = isTestEnvironment

        if isTestEnvironment {
            self.initialResolution = .alreadyHandled
            return
        }

        if let existingState = Self.readPersistedState(from: defaults) {
            switch existingState {
            case .pending:
                self.initialResolution = .pending
            case .completed, .skippedForExistingUser:
                self.initialResolution = .alreadyHandled
            }
            return
        }

        if Self.hasPreOnboardingPersistedState(in: defaults) {
            self.initialResolution = .existingUser
            defaults.set(
                OnboardingPersistedState.skippedForExistingUser.rawValue,
                forKey: Self.stateDefaultsKey
            )
            defaults.set(true, forKey: Self.skippedForExistingUserDefaultsKey)
        } else {
            self.initialResolution = .pending
            defaults.set(
                OnboardingPersistedState.pending.rawValue,
                forKey: Self.stateDefaultsKey
            )
        }
    }

    var persistedState: OnboardingPersistedState? {
        Self.readPersistedState(from: defaults)
    }

    var isCompleted: Bool {
        persistedState == .completed
    }

    var isSkippedForExistingUser: Bool {
        persistedState == .skippedForExistingUser
    }

    func evaluateAutomaticLaunch(isLoginItem: Bool) -> OnboardingLaunchDecision {
        if isTestEnvironment {
            return .suppressForTestEnvironment
        }
        if isCompleted {
            return .skipAlreadyHandled
        }
        switch initialResolution {
        case .alreadyHandled:
            return .skipAlreadyHandled
        case .existingUser:
            if didReportExistingUserSkip {
                return .skipAlreadyHandled
            }
            didReportExistingUserSkip = true
            return .skipForExistingUser
        case .pending:
            if isSkippedForExistingUser {
                return .skipAlreadyHandled
            }
            if isLoginItem {
                return .suppressForLoginItem
            }
            return .presentOnboarding
        }
    }

    func markCompleted() {
        guard isTestEnvironment == false else { return }
        defaults.set(OnboardingPersistedState.completed.rawValue, forKey: Self.stateDefaultsKey)
        defaults.set(true, forKey: Self.completedDefaultsKey)
    }

    func markDismissed() {
        guard isTestEnvironment == false else { return }
        defaults.set(OnboardingPersistedState.completed.rawValue, forKey: Self.stateDefaultsKey)
        defaults.set(true, forKey: Self.completedDefaultsKey)
    }

    static func hasPreOnboardingPersistedState(in defaults: UserDefaults) -> Bool {
        preOnboardingIndicatorKeys.contains { defaults.object(forKey: $0) != nil }
    }

    private static func readPersistedState(from defaults: UserDefaults) -> OnboardingPersistedState? {
        if defaults.bool(forKey: completedDefaultsKey) {
            return .completed
        }
        if let rawValue = defaults.string(forKey: stateDefaultsKey),
           let state = OnboardingPersistedState(rawValue: rawValue) {
            return state
        }
        if defaults.bool(forKey: skippedForExistingUserDefaultsKey) {
            return .skippedForExistingUser
        }
        return nil
    }
}

@MainActor
final class PalmosAppDelegate: NSObject, NSApplicationDelegate {
    private var launchHandler: (@MainActor (Bool) -> Void)?
    private var didFinishLaunching = false
    private(set) var launchedAsLoginItem = false

    func configureLaunchHandler(_ handler: @escaping @MainActor (Bool) -> Void) {
        launchHandler = handler
        if didFinishLaunching {
            handler(launchedAsLoginItem)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Capture the current Apple Event synchronously before returning from
        // the launch callback, as NSAppleEventManager clears it asynchronously.
        launchedAsLoginItem = Self.isLaunchedAsLoginItem()
        didFinishLaunching = true
        launchHandler?(launchedAsLoginItem)
    }

    static func isLaunchedAsLoginItem(
        currentAppleEvent: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent
    ) -> Bool {
        guard let event = currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else {
            return false
        }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == DescType(keyAELaunchedAsLogInItem)
    }
}
