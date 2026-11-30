# Tesla Screen Mirror

Native iOS proof-of-concept that broadcasts the iPhone screen to a browser on the same local network. The iPhone uses a ReplayKit Broadcast Upload Extension and hosts an MJPEG viewer on port `8080`.

> Use video only while the vehicle is safely parked. This project does not bypass vehicle or browser safety restrictions.

## Current milestone

- Native SwiftUI iPhone app, iOS 17+
- ReplayKit Broadcast Upload Extension
- Local `NWListener` HTTP server inside the extension
- MJPEG screen stream at `/stream.mjpg`
- Tesla-friendly viewer at `/`
- GitHub Actions unsigned IPA build
- App audio via a bounded local PCM stream started by a browser button
- Foreground-only LiveContainer test mode for the local server, viewer and in-app capture

## Use

1. Enable Personal Hotspot on the iPhone.
2. Connect the Tesla, or another test device, to that hotspot.
3. Open the app and tap **Netwerk voorbereiden**.
4. Allow local-network access.
5. Tap the ReplayKit broadcast button and start **Tesla Screen Mirror**.
6. Open the displayed `http://IP:8080` address on the other device.

Test first with a second phone or laptop. Local reachability can vary with iOS, hotspot and Tesla firmware.

### LiveContainer fallback

LiveContainer normally cannot register the embedded ReplayKit Broadcast Upload Extension. The app therefore also has a **LiveContainer testmodus** button. It runs the server in the foreground app and attempts ReplayKit in-app capture, so the local address, browser viewer, MJPEG transport and app-audio path can be tested while Tesla Screen Mirror remains visible.

This fallback cannot capture the Home Screen or other apps. Full device-wide broadcasting still requires a normal SideStore/AltStore/Sideloadly installation that keeps and signs the embedded extension.

## Build an unsigned IPA on GitHub

1. Open **Actions** in this repository.
2. Select **Build unsigned IPA**.
3. Choose **Run workflow**.
4. Open the completed run.
5. Download the `TeslaScreenMirror-unsigned` artifact.
6. Extract `TeslaScreenMirror-unsigned.ipa` and sign it with a compatible sideloading tool.

The workflow verifies that the IPA contains:

```text
Payload/TeslaScreenMirror.app/PlugIns/BroadcastExtension.appex
```

The IPA is unsigned. The main app and embedded extension must both be resigned. Use a tool that preserves and signs embedded `.appex` bundles. A free Apple ID may require periodic renewal and may count the app and extension as separate App IDs.

## Local Xcode build

Requirements: macOS, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open TeslaScreenMirror.xcodeproj
```

Select an Apple development team for both targets before installing on a physical iPhone.

## Bundle identifiers

- App: `com.nollus.TeslaScreenMirror`
- Extension: `com.nollus.TeslaScreenMirror.BroadcastExtension`

Keep these identifiers stable for in-place sideload updates.

## Limitations

- Video uses MJPEG and app audio uses a separate local PCM stream, so minor A/V drift can occur.
- Microphone audio is not enabled; only ReplayKit app audio is sent.
- ReplayKit requires a visible, manual system confirmation.
- LiveContainer test mode is foreground-only and cannot capture other apps or the Home Screen.
- DRM-protected content may be blank or unavailable.
- MJPEG uses more bandwidth than H.264.
- Tesla browser behavior can vary between firmware releases.
- The app does not and must not bypass video-while-driving restrictions.

## Repository setup

```sh
git init
git add .
git commit -m "Initial Tesla Screen Mirror project"
git branch -M main
git remote add origin https://github.com/1972nollus/TeslaScreenMirror.git
git push -u origin main
```
