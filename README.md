# YolStream

YolStream is an iPhone navigation and multimedia app with experimental support for approved display integrations. The iPhone app combines MapKit directions, an IPTV playlist library, local MP4 playback, and a WebKit browser.

| Feature | Status | Scope and verification |
| --- | --- | --- |
| Destination search, map routes, spoken guidance | Implemented, unit tested | iPhone. Swift regression tests cover the route tracker and navigation policies. |
| M3U playlists, compatible HLS, MP4 import and playback controls | Implemented | iPhone. Apple-framework regression suites await execution on macOS. |
| Web browser and direct media handoff | Implemented, unit tested | iPhone. YouTube opens as a website under WebKit and service rules. |
| Public app compilation | Pending | Xcode 27 with the iOS 27 SDK is required to validate the public app. |
| Native CarPlay map and guidance | Experimental | Separate navigation-only target. Physical verification of this edition is pending. |
| Independent external-display diagnostic | Experimental, historically physically tested | Earlier ChairPlay runs reported no independent accessory scene. |
| CarPlay multimedia | Blocked | The navigation target hosts route content. Native video requires a supported receiver and separate authorization. |
| Capture, broadcasting and display handoff | Planned | See the [roadmap](ROADMAP.md). |

Earlier receiver results apply to the builds that produced them. See the [compatibility record](docs/compatibility/receivers.md).

## Quick start

On Apple silicon with Xcode 27 and an iOS 27 simulator installed, install [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46.0 or later. There are no third-party iOS runtime packages to install.

```sh
xcodegen generate --spec project.json
open YolStream.xcodeproj
```

Select **YolStream** and run on an iOS 27 iPhone simulator. Try destination search or import a playlist you are authorized to use. The [sample playlist](Examples/sample.m3u) demonstrates import with a reserved hostname.

```sh
python3 -m unittest discover -s Tests -p 'test_*.py'
python3 scripts/run_swift_tests.py
```

Run the local Apple release checks with `python3 scripts/verify_apple.py` on a Mac. The [developer guide](docs/development/setup.md) covers unsigned builds, simulator setup, Swift tests, and optional CarPlay navigation.

## Screenshots

Screenshots of this edition will be added after the first verified simulator run. Historical concepts and receiver captures remain in the private archive.

## Architecture

`App/` wires the SwiftUI shell to one navigation model, one AVPlayer session, and one browser scene. `Sources/` separates navigation, playback, browser, CarPlay, and independent-display diagnostics. See [architecture and safety boundaries](docs/architecture/overview.md).

## Contributing

Read the [contributor guide](CONTRIBUTING.md), [roadmap](ROADMAP.md), and [security policy](SECURITY.md). Maintained by Ali Chaabane. YolStream is [MIT licensed](LICENSE), copyright 2026 Ali Chaabane. External tools and platform components retain their own terms. See [third-party notices](THIRD_PARTY_NOTICES.md).
