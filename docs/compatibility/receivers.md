# Compatibility and evidence

| Destination | Public scope | Historical evidence |
| --- | --- | --- |
| iPhone with iOS 27+ | MapKit, browser, playlist and local video | Historical baseline used iPhone 13 Pro Max with iOS 27.2. Public app build and hardware verification are pending. |
| Independent external display | Opt-in diagnostic for physical iPhone and a system-provided accessory scene | Signed Phase 7 reported no independent accessory scene in two ChairPlay runs. The same receiver reported native video unsupported. |
| ChairPlay on Windows | Candidate for approved navigation testing | Builds 68, 71 and 73 demonstrated generated map frames, WebKit navigation content and generated navigation video, respectively. Those experiments stay private. |
| WinPlay on Windows | Candidate for approved navigation testing | A Build 73 route-clip result was recorded separately on WinPlay. |
| Audi A3 Sedan 2022 / MIB3 | Compatibility test target | The vehicle was part of private testing. This edition has no verified Audi media compatibility. |
| Xcode CarPlay Simulator | Optional native navigation target in Device Hub | Verification of this edition is pending. |

Build 19 produced a signed video-oriented build. Successful physical native CarPlay video playback was never established. Build 75 addressed iPhone MP4 import and validation. The checked historical export attempt failed. The evidence reviewed does not establish a physical playback pass for the fix.

Apple lists the native CarPlay Video app entitlement for iOS 27. Its documentation states that Video cannot be combined with other CarPlay entitlements on iOS 26.3 and later. `CPSessionConfiguration.supportsVideoPlayback` reports receiver capability. iOS can restrict rendering when needed for safe operation. See the [CarPlay Developer Guide](https://developer.apple.com/download/files/CarPlay-Developer-Guide.pdf), [Video entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-video) and [capability API](https://developer.apple.com/documentation/carplay/cpsessionconfiguration/supportsvideoplayback).

Report the phone, OS, app target, receiver version, connection type, capability value and what actually appeared on the display.
