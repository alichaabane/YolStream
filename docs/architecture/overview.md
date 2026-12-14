# Architecture

```mermaid
flowchart LR
  Shell[SwiftUI phone shell] --> Navigation[NavigationModel]
  Shell --> Session[YolStreamSession]
  Session --> Playback[IPTVPlaybackSession and AVPlayer]
  Session --> Library[PlaylistLibrary]
  Session --> Browser[Browser scene and WKWebView]
  CarPlay[Optional CarPlay navigation scene] --> Navigation
  CarPlay --> Map[MapKit and CarPlay templates]
  Shell --> Diagnostic[Independent display diagnostic]
  Diagnostic --> Scene[System-provided noninteractive scene]
```

`NavigationModel` owns CoreLocation, MapKit search and route calculation, route revision and speech. `NavigationCore` computes progress and route transitions. The optional CarPlay scene installs an ordinary MapKit view and a `CPMapTemplate`. It updates the system guidance session and clears observers, tasks and window content when the receiver disconnects. The phone can continue guidance.

The navigation media adapter returns unavailable for entertainment, even when the receiver reports native video support. A future native video app needs a separate approved destination, an eligible receiver and system enforcement. GPS-based motion observations cannot confirm gear position.

`YolStreamSession` coordinates source selection. `IPTVPlaybackSession` owns one player, recovery and Now Playing. Route-loss policy pauses after personal output loss and preserves playback when the same car or AirPlay output remains connected. Files selection copies media off the main actor into app-owned temporary storage before validation. The session cancels and cleans up imports when changing sources.

`YolStreamBrowserScene` owns one WebKit engine and one feature model. Switching sources pauses web media. Direct HTTPS MP4 or HLS can hand off to the phone player. Browser favorites are stored in local app preferences and can contain user URLs. The playlist library stores URLs in protected, backup-excluded app storage.

The independent display diagnostic attaches a blank view through SwiftUI's documented accessory API and checks the UIKit scene role. It starts disabled and clears its state when disabled. Reports contain scene capability and geometry.

`Sources/Diagnostics` retains standalone frame accounting, tuning and credential primitives used by Swift regression tests. The app has no capture, receiver server or WebRTC publisher. Future capture work requires an explicit system consent flow, stop controls and a supported output path. See the [roadmap](../../ROADMAP.md).
