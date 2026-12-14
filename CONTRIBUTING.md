# Contributing

Start with the [developer guide](docs/development/setup.md). Use the phone scheme for navigation, browser, playlist, and local media work. Use your own approved App ID and profile for native CarPlay testing.

Create a focused branch such as `fix/playlist-import` or `docs/receiver-matrix`. Follow existing Swift conventions. Keep one playback owner, one browser scene, and one navigation model.

Run the Python checks and relevant Swift suites. Include commands, SDK version, results and skipped checks in your pull request. For physical testing, record the receiver, OS, connection type and visible behavior. Use synthetic fixtures and remove private URLs, location history, identifiers and signing data from attachments.

Discuss entitlement changes, dependencies and new presentation destinations in an issue before implementing them. Use the [security policy](SECURITY.md) for vulnerability reports.
