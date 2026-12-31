# Changelog

All notable changes to Palmos releases are recorded here.

## [0.6.1] - 2026-12-31

### Changed

- Upgraded `OnboardKit` from `1.0.3` to `1.0.5` (pinned to exact version `1.0.5`) and migrated the optional SMART Helper onboarding step to native `.tasks` with `isBusy` locking through post-install verification.

### Fixed

- Preserved active subscriptions and post-install focus restoration when reopening onboarding during SMART Helper installation, and brought the existing window forward instead of no-oping.
- Guarded against status refreshes cancelling an in-flight post-install helper verification while keeping routine checks navigable.

## [0.6.0] - 2026-12-30

### Added

- Added a first-run onboarding flow powered by `OnboardKit 1.0.3` (Welcome, optional SMART Helper setup, preferences, and completion) with a reopen entry under General settings.
- Added launch gating to silently skip automatic onboarding for existing upgraded users and login-item launches, coordinated window activation policy across Settings and Onboarding windows, and bundled `OnboardKit-LICENSE.txt`.

### Security

- Hardened external physical whole-disk validation for SMART monitoring (fixed `WholeDisk` check, rejected virtual `.dmg` disks, fail-closed on missing partition data, and surfaced probe failures explicitly).
- Added `PrivacyInfo.xcprivacy` declarations and synchronized `LICENSE` digest metadata.

### Fixed

- Refreshed login-item approval state on app activation, prevented routine helper refreshes from stealing focus, avoided launch-at-login toggle bounce during asynchronous unregister, and preserved the launch-time language baseline for relaunch hints.
- Added diagnostic logging for disk capacity errors and timestamp output for `smartctl`.

## [0.5.2] - 2026-12-27

### Changed

- Added the `Palmos Settings` window title, split Permissions (SMART Helper) into a dedicated toolbar tab, right-aligned the App Language picker, unified `18pt` toolbar icons, `.mini` switches, native rounded-rectangle buttons, and adaptive height with cross-screen bounds clamping (minimum `450pt`).
- Added an update check frequency dropdown (On Launch, Daily, Weekly, Monthly, Never; default Weekly) and a separate Automatically Install Updates switch (default off) under General settings with bidirectional Sparkle sync.
- Unified the About page layout (`112×112` icon, `30pt` title, version badge, native check-for-updates button, and bottom-anchored dynamic `2024-<year>` copyright).

## [0.5.1] - 2026-12-27

### Changed

- Migrated release, update feed, and distribution metadata to the `slippinstudio` organization and re-enabled release packaging.

## [0.5.0] - 2026-09-19

### Added

- Added an in-app language selector for English, Simplified Chinese, Traditional Chinese, and the macOS system default.

## [0.4.0] - 2026-09-19

### Changed

- Redesigned Settings as a native preference window with compact Alcove-aligned layout and content-driven height.
- Made the release manifest the single version source for App, Helper, tests, update channel, and release automation.

### Documentation

- Reorganized Agent guidance into a concise repository contract with dedicated architecture and development references.

## [0.3.0-beta.1] - 2026-09-17

### Security

- Enabled Hardened Runtime for the app and privileged SMART Helper.
- Added bidirectional code-signing requirements for App and Helper XPC connections.
- Associated the legacy LaunchDaemon with the Palmos app in macOS background-item management.

### Fixed

- Restored the app framework runpath so release builds can load Sparkle and launch successfully.

### Validation

- Added release checks for Hardened Runtime and the macOS 26 deployment target.
- Added a real arm64 smartctl source build to macOS CI.
- Made the release manifest the single version source and added CI drift checks for generated Xcode settings.

## [0.2.0-beta.1] - 2026-09-17

### Added

- Added Sparkle 2 signed automatic updates with a manual check in Settings.
- Added signed appcast generation and channel-specific Homebrew Cask publishing through the shared personal tap.

### Distribution

- Keeps the privileged SMART Helper and bundled smartctl installation under explicit Palmos authorization rather than Sparkle.
- Rejects appcast and Cask downgrades and retries concurrent shared-tap updates safely.

## [0.1.0-beta.4] - 2026-09-16

### Added

- Added unified CI checks for every branch push and pull request.
- Added manifest-gated publishing, draft Release verification, and Feishu activity notifications.

### Changed

- Reset the product version to `0.1.0-beta.4` and made publishing explicitly opt-in.

### Fixed

- Removed the transient temperature refresh message while preserving the last-reading notice after failures.
