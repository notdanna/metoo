<div align="center">
  <img src="LiquidRemote/Assets.xcassets/AppIcon.appiconset/AppIcon-Light.png" width="120" height="120" alt="metoo App Icon" style="border-radius: 26px;" />
  <h1>metoo</h1>
  <p><strong>A modern, native Liquid Glass remote for Apple Music on Mac — built because Apple refuses to update iTunes Remote DDD:</strong></p>


  <p>
    <a href="https://github.com/notdanna/metoo/releases/latest">
      <img src="https://img.shields.io/github/v/release/notdanna/metoo?style=for-the-badge&color=FA233B&label=Release" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/iOS-17%2B%20%7C%20iOS%2026%20Liquid%20Glass-000000?style=for-the-badge&logo=apple" alt="iOS 17+ / iOS 26 Liquid Glass" />
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=for-the-badge&logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-Native-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift" />
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-MIT-blue?style=for-the-badge" alt="MIT License" />
    </a>
  </p>

  <p>
    <a href="https://github.com/notdanna/metoo/releases/latest"><strong>Download Latest Release</strong></a> ·
    <a href="#install-on-ios-sidestore--altstore--livecontainer"><strong>Add to SideStore / AltStore</strong></a> ·
    <a href="#install-on-macos"><strong>macOS App</strong></a> ·
    <a href="#build-from-source"><strong>Build from Source</strong></a>
  </p>
</div>

---

## Why `metoo`?

Apple hasn't meaningfully updated **iTunes Remote** in years — no modern UI, broken Apple Music cloud features, outdated navigation, and zero AirPlay-to-iPhone audio support.

**`metoo`** replaces it from scratch using 100% native Apple frameworks (`SwiftUI`, `Network.framework`, `ScriptingBridge`, `Core Audio Process Tap`) with **zero third-party dependencies**:

* **Native iOS 26 Liquid Glass UI** — Apple Music-inspired Now Playing screen, floating Liquid Glass sheets for **Queue & Playlists**, **Library Search**, **AirPlay** (with Apple Music's interactive volume-slider output pills), and **Connection**, plus Light, Dark, and Tinted Home Screen icons.
* **Sub-10 ms Local Sync** — Event-driven macOS MenuBar bridge (`DistributedNotificationCenter` + typed `ScriptingBridge` + local WebSocket) with instant cached state push, decoupled client-side scrubber interpolation, and binary HTTP artwork streaming with `ETag` / `304` caching.
* **Instant Library Search & Playlist Mosaics** — Full macOS library & playlists indexed in RAM via bulk KVC for millisecond live search (accent-insensitive, multi-word) and cached 2×2 album-art playlist thumbnails.
* **Live Mac → iPhone Audio Streaming** — Stream Apple Music audio live from your Mac straight to your iPhone (`192 kbps AAC-LC` over LAN) using macOS **Core Audio Process Tap** with automatic Mac speaker muting and lock-screen media controls.
* **Zero-Config & LiveContainer Ready** — Automatic Bonjour discovery (`_liquidremote._tcp`) plus saved direct IP / `.local` connection so it works effortlessly inside **LiveContainer**, **SideStore**, **AltStore**, or **TrollStore**.
* **Bilingual (English & Spanish)** — Automatically follows your device language on both iOS and macOS.

---

## Install on iOS (SideStore / AltStore / LiveContainer)

### Option 1 — SideStore / AltStore Source (Recommended)

Add the `metoo` repository to **SideStore** or **AltStore** to install in one tap and get automatic updates:

* **Source URL:**
  ```text
  https://raw.githubusercontent.com/notdanna/metoo/main/source.json
  ```
* Quick links (open on iPhone):
  * [Add to SideStore](sidestore://source?url=https://raw.githubusercontent.com/notdanna/metoo/main/source.json)
  * [Add to AltStore](altstore://source?url=https://raw.githubusercontent.com/notdanna/metoo/main/source.json)

### Option 2 — Direct `.ipa` (LiveContainer / Sideloadly / TrollStore)

1. Download **`metoo.ipa`** from the [Latest Release](https://github.com/notdanna/metoo/releases/latest).
2. Import it into **LiveContainer**, **SideStore**, **Sideloadly**, or **TrollStore**.
3. **Using LiveContainer?** Because iOS restricts custom Bonjour service discovery inside LiveContainer, tap the top status pill in `metoo`, enter your Mac's local IP (shown in the macOS menu bar icon) or `your-mac.local`, and tap **Connect** — it will be saved automatically.

---

## Install on macOS

Both apps work together over your local Wi-Fi network:

1. Download **`metoo-macOS.zip`** from the [Latest Release](https://github.com/notdanna/metoo/releases/latest).
2. Unzip and move **`metoo.app`** into `/Applications`.
3. Open `metoo.app` *(since this open-source build is not notarized with a paid Apple Developer ID, on first launch right-click → **Open**, or allow it in **System Settings → Privacy & Security**)*.
4. Grant **Automation (Apple Music)** permission when prompted — and **System Audio Recording** only if you use live Mac → iPhone audio streaming.
5. `metoo` runs quietly in your **Menu Bar** showing connected devices, Apple Music status, and a click-to-copy local IP.

---

## Architecture

```text
┌─────────────────────────────────────┐         Wi-Fi / LAN         ┌─────────────────────────────────────┐
│   MusicBridgeCore (macOS MenuBar)   │                             │        LiquidRemote (iOS App)       │
│                                     │   WS :8443 (JSON control)   │                                     │
│  • Typed ScriptingBridge (Music.h)  │ ◄─────────────────────────► │  • SwiftUI + iOS 26 Liquid Glass    │
│  • DistributedNotificationCenter    │                             │  • NWBrowser (Bonjour) + Direct IP  │
│  • Bulk-KVC RAM Library Index       │   HTTP :8444 (Binary)       │  • URLSessionWebSocketTask          │
│  • Artwork + 2x2 Playlist Mosaics   │ ──────────────────────────► │  • Decoupled TimelineView Scrubber  │
│  • Core Audio Process Tap (AAC-LC)  │   /artwork/* & /audio/stream│  • AVAudioEngine Live Audio Player  │
└─────────────────────────────────────┘                             └─────────────────────────────────────┘
```

### Repository Structure

* **`MusicBridgeCore/`** — macOS MenuBar companion daemon (`LSUIElement = true`), ScriptingBridge ObjC client, local WebSocket/HTTP `NWListener`, RAM library indexer, and Core Audio Process Tap AAC streamer.
* **`LiquidRemote/`** — Native iOS 17+ / iOS 26 Liquid Glass SwiftUI client, reactive artwork backdrop, AirPlay volume-slider sheet, Queue/Playlists/Search sheets, and `PhoneAudioReceiver`.
* **`Packages/LiquidProtocol/`** — Shared local Swift package with `Codable` message models and unit tests.
* **`source.json`** — Official AltStore / SideStore repository manifest.

---

## Build from Source

Requires **macOS 14.2+** and **Xcode 16+** (Xcode 26+ SDK recommended for native iOS 26 Liquid Glass):

```bash
git clone https://github.com/notdanna/metoo.git
cd metoo

# Run shared protocol unit tests
swift test --package-path Packages/LiquidProtocol

# Open in Xcode (select your Signing Team for device builds)
open LiquidRemote.xcodeproj
```

Or build an unsigned `.ipa` from the terminal:

```bash
xcodebuild -project LiquidRemote.xcodeproj \
  -scheme LiquidRemote \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" build
```

---

## License

MIT License — see [LICENSE](LICENSE) for details.
