# Developer setup

Use Xcode 27 with the iOS 27 SDK on Apple silicon. Check [Apple's Xcode requirements](https://developer.apple.com/xcode/system-requirements/) for the macOS version required by your Xcode release. YolStream targets iPhone on iOS 27.0 or later and uses Swift 5 language mode.

Install XcodeGen 2.46.0 or later and Python 3.10 or later. With Homebrew, use `brew install xcodegen`. There are no iOS package dependencies.

```sh
xcodegen generate --spec project.json
open YolStream.xcodeproj
```

Re-run generation when you add files or change configuration. Install an iOS 27 simulator runtime in Xcode. Select an iPhone and run the **YolStream** scheme. Choose a simulator location and allow the app to access location to try routing.

## Unsigned validation

```sh
xcodebuild -project YolStream.xcodeproj -scheme YolStream \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

For release verification on macOS, run:

```sh
python3 scripts/verify_apple.py
```

This generates the project, builds `YolStream` for a generic iOS simulator and `YolStreamCarPlayNavigation` for generic iOS with app signing disabled, and runs every Swift suite. The device-target build checks source that is excluded by simulator compilation. The command neither installs an app nor invokes a hosted workflow.

The phone target has no CarPlay scene registration or entitlement file. To install on your own phone, configure a local signing team and unique bundle ID in the generated project and enable signing for that build.

## Optional CarPlay navigation

**YolStreamCarPlayNavigation** is a separate app target. Obtain Apple's Navigation approval for your own App ID and create the matching development profile. Copy `Config/CarPlay.local.example.xcconfig` to the ignored `Config/CarPlay.local.xcconfig` and fill in your settings. Request `CODE_SIGNING_ALLOWED=YES` for an authorized device build. Apple's [CarPlay preparation guide](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development) covers the profile and installation requirements. Xcode 27 provides CarPlay Simulator in Device Hub.

## Verification

```sh
python3 -m unittest discover -s Tests -p 'test_*.py'
python3 scripts/run_swift_tests.py
```

Python checks cover source layout, configuration, fixtures, links and publication exclusions. The Swift runner builds standalone regression executables separately from the iOS app. Linux with Swift 6.2 can run the portable suites using `--portable`. AVFoundation and Files import suites require the macOS SDK. Physical display verification requires an iPhone and an appropriate receiver.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Project or scheme missing | Regenerate and verify that Xcode has the iOS 27 platform installed. |
| Map has no origin | Authorize location and choose a simulator location or get a device location fix. |
| Playback fails | Verify the URL is authorized, check its codec and transport, and review the structured playback error. |
| No navigation tile on CarPlay | Confirm the App ID, profile, entitlement and simulator configuration. |
| No independent display | Check for an independent noninteractive scene on physical hardware. |
