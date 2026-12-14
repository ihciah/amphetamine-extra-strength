# Changelog

All notable changes to Amphetamine Extra Strength are documented here.

## [Unreleased]

## [1.3.0] - 2026-12-14

### Added

- An app icon.

## [1.2.0] - 2026-12-14

### Added

- Option to hide the menu-bar icon. Opening the app again shows the Settings
  window, which now also offers Quit.
- Optional muting of the built-in speakers while the lid is closed and a
  Focus such as Do Not Disturb is on. The original volume returns when the
  lid opens or the Focus ends. Requires a release build signed with the
  Communication Notifications entitlement and Focus status permission.

### Changed

- Release builds are signed with Developer ID, use the hardened runtime, and
  are notarized and stapled, so Gatekeeper opens them without warnings.
- Releases are published by a one-click workflow that bumps the version,
  promotes this changelog, and tags the release.
- The bundle identifier is now `io.github.ihciah.AmphetamineExtraStrength`.
  Settings and permissions from earlier versions don't carry over: after
  upgrading, choose your settings again, allow the permission prompts, and
  turn **Launch utility at login** back on if you used it.

## [1.1.0] - 2026-08-01

First public release.

### Added

- Automatic dimming and restoration of the built-in display when the MacBook
  lid and configured Amphetamine conditions are satisfied.
- Independent dimming and restoration of the built-in keyboard backlight.
- Manual-override detection, crash recovery, and restore retries.
- Optional read-only Amphetamine session checking and launch-at-login support.
- Universal Apple Silicon and Intel release packaging.

[1.3.0]: https://github.com/ihciah/amphetamine-extra-strength/releases/tag/v1.3.0
[1.2.0]: https://github.com/ihciah/amphetamine-extra-strength/releases/tag/v1.2.0
[1.1.0]: https://github.com/eflyn/amphetamine-extra-strength/releases/tag/v1.1.0
