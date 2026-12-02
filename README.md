<div align="center">

  <img src="assets/icons/dark/google_music_dark_squircle_1024x1024.png" width="140" height="140" alt="Google Music Logo" />

  <h1>Google Music</h1>

  <p align="center">
    <strong>Redefining the Music Streaming &amp; Offline Audio Experience on Android.</strong>
    <br />
    <em>Built with Flutter, Material 3 Expressive, dual-player crossfade audio, hardware EQ, and smart OTA updates.</em>
  </p>

  <p align="center">
    <a href="#-features"><b>Features</b></a> •
    <a href="#-download-now"><b>Download</b></a> •
    <a href="#-performance-architecture"><b>Architecture</b></a> •
    <a href="#%EF%B8%8F-getting-started"><b>Build</b></a> •
    <a href="https://github.com/Manikants98/google_music/releases"><b>Releases</b></a>
  </p>

  <div align="center">
    <img src="https://img.shields.io/github/v/release/Manikants98/google_music?include_prereleases&style=for-the-badge&color=6366f1&labelColor=1e1e2e&logo=github" alt="Latest Release" />
    <img src="https://img.shields.io/github/downloads/Manikants98/google_music/total?style=for-the-badge&color=6366f1&labelColor=1e1e2e&logo=github" alt="Downloads" />
    <img src="https://img.shields.io/github/stars/Manikants98/google_music?style=for-the-badge&color=6366f1&labelColor=1e1e2e&logo=github" alt="Stars" />
    <img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white&labelColor=1e1e2e" alt="Flutter" />
    <img src="https://img.shields.io/badge/Material_3-Expressive-6750A4?style=for-the-badge&logo=materialdesign&logoColor=white&labelColor=1e1e2e" alt="Material 3 Expressive" />
    <img src="https://img.shields.io/badge/Android-5.0%2B-3DDC84?style=for-the-badge&logo=android&logoColor=white&labelColor=1e1e2e" alt="Android" />
  </div>

</div>

<hr />

> [!IMPORTANT]
> **Official Distribution:** Google Music is distributed exclusively through [GitHub Releases](https://github.com/Manikants98/google_music/releases) and its built-in in-app updater. There is no official Google Play Store listing.

---

## ✨ Features

<div align="center" id="-features">

<table>
  <tr>
    <td width="50%" valign="top">
      <div align="left">
        <h3>🎧 Playback</h3>
        <ul>
          <li>Background playback &amp; full Android MediaSession lockscreen controls</li>
          <li>Dual-player crossfade engine with smooth track transitions</li>
          <li>Proactive stream prefetching for instant track switching</li>
          <li>Smart Queue autoplay &amp; isolated <b>Strict Playlist Mode</b></li>
          <li>Built-in Sleep Timer &amp; Audio Output device selector</li>
          <li>Swipe-enabled Floating Mini Player Pill</li>
        </ul>
      </div>
    </td>
    <td width="50%" valign="top">
      <div align="left">
        <h3>🎛️ Audio &amp; Equalizer</h3>
        <ul>
          <li>In-app 5-Band Hardware Equalizer (<code>AndroidEqualizer</code>)</li>
          <li>7 curated presets: Normal, Bass Boost, Vocal, Treble Boost, Pop, Rock, Jazz</li>
          <li>Loudness Enhancer (<code>0–10 dB</code> gain boost)</li>
          <li>Selectable Streaming Quality (Auto, High, Medium, Low)</li>
          <li>Consistent audio pipeline across both dual crossfade players</li>
        </ul>
      </div>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <div align="left">
        <h3>🎤 Lyrics &amp; Discovery</h3>
        <ul>
          <li>Real-time synchronized karaoke lyrics with tap-to-seek</li>
          <li>Zero-reflow active line scaling &amp; smooth fade transitions</li>
          <li>Official plain-text lyrics fallback when timestamps are unavailable</li>
          <li>Personalized Home feed (Quick Picks, Speed Dials, Language sections)</li>
          <li>Listening Statistics screen (top songs, artists &amp; play counts)</li>
        </ul>
      </div>
    </td>
    <td width="50%" valign="top">
      <div align="left">
        <h3>🎨 Interface &amp; Theming</h3>
        <ul>
          <li>Built with <b>Material 3 Expressive (M3E)</b> components &amp; pill-morph lists</li>
          <li>Real-time album-art palette extraction with smooth 650ms theme cross-fade</li>
          <li>Light, Dark &amp; System theme modes</li>
          <li>Custom App Font selector (Plus Jakarta Sans, Poppins, Google Sans, System)</li>
          <li>Interactive Pixel-style Wavy Soundwave Slider</li>
        </ul>
      </div>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <div align="left">
        <h3>📥 Offline Downloads</h3>
        <ul>
          <li>Save tracks locally for offline listening</li>
          <li>Dedicated Library Downloads tab &amp; playlist management</li>
          <li>Persistent Android progress &amp; completion notifications</li>
          <li>Expressive floating snackbar alerts on download completion</li>
        </ul>
      </div>
    </td>
    <td width="50%" valign="top">
      <div align="left">
        <h3>🔄 Smart OTA Updates</h3>
        <ul>
          <li>Dedicated <b>Updates &amp; Changelog</b> screen powered by GitHub Releases</li>
          <li>Stable &amp; Beta release channel switching in one place</li>
          <li>Automatic device ABI detection (<code>arm64-v8a</code>, <code>armeabi-v7a</code>, <code>x86_64</code>)</li>
          <li>Background update check notifications &amp; direct in-app APK installer</li>
        </ul>
      </div>
    </td>
  </tr>
</table>

</div>

---

## 📥 Download Now

Download the latest release directly from [GitHub Releases](https://github.com/Manikants98/google_music/releases) or update straight from **Settings → Updates** inside the app.

| APK Variant | Target Devices | Approx. Size |
| :--- | :--- | :--- |
| `google_music-arm64-v8a.apk` | Modern 64-bit Android phones *(Recommended)* | ~21 MB |
| `google_music-armeabi-v7a.apk` | Older 32-bit Android phones | ~19 MB |
| `google_music-x86_64.apk` | Android emulators &amp; x86_64 devices | ~23 MB |

> [!TIP]
> The built-in updater automatically inspects `Build.SUPPORTED_ABIS` and downloads only the matching APK for your device.

---

## 🚀 Performance Architecture

| Optimization | Description |
| :--- | :--- |
| **Decoupled Position Streams** | Playback position ticks (`100–200ms`) update via fine-grained `ValueNotifier<Duration>` without triggering `ChangeNotifier` tree rebuilds. |
| **MaterialApp Isolation** | Root `MaterialApp` and dynamic `M3ETheme` generation are scoped via `Selector` to prevent unnecessary frame rebuilds during playback. |
| **Selective Widget Rebuilding** | Track rows and player controls subscribe only to needed fields using `context.select()`. |
| **Persistent Tab Caching** | Main navigation tabs stay alive inside `IndexedStack` for instant tab switching. |

---

## 🛠️ Tech Stack

- **Framework**: [Flutter](https://flutter.dev) (Dart 3.x)
- **Design System**: `material_3_expressive`, `palette_generator`, `google_fonts`
- **Audio & Media Session**: `just_audio`, `audio_service`
- **Streaming & Metadata**: `youtube_explode_dart`, `http`
- **Caching & Storage**: `cached_network_image`, `path_provider`, `shared_preferences`
- **State Management**: `provider`

---

## 📂 Project Structure

```text
lib/
├── core/
│   ├── audio/          # Dual-player controller, EQ/loudness pipeline & background service
│   ├── network/        # Stream extractor & InnerTube YouTube client
│   ├── offline/        # Offline download manager & Android notification bridge
│   ├── theme/          # Dynamic theme & custom font configuration
│   ├── update/         # GitHub Releases OTA updater, ABI matching & changelog screens
│   └── widgets/        # M3E components, album art placeholders, wavy slider, track tiles
├── features/
│   ├── home/           # Home feed, hero carousel, quick picks & language sections
│   ├── library/        # Liked songs, playlists, history & offline downloads
│   ├── player/         # Mini player pill, Now Playing, lyrics, queue, EQ & sleep timer
│   ├── playlist/       # Playlist detail view & track management
│   ├── search/         # Debounced search & discovery
│   ├── settings/       # Theme, font, audio quality, crossfade & app info
│   └── stats/          # Listening statistics & top charts
├── models/             # Song, Playlist, PlaybackState & Lyrics models
└── main.dart           # App entry point, M3E theme & root navigation shell
```

---

## ⚙️ Getting Started

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (`3.13.4` or higher)
- Android Studio / VS Code with Flutter & Android SDK (API 21+)

### Build from Source

```bash
# 1. Clone the repository
git clone https://github.com/Manikants98/google_music.git
cd google_music

# 2. Install dependencies
flutter pub get

# 3. Run in debug/release mode
flutter run
```

### Automated Split-APK Release Build

```bash
./scripts/build_all.sh 1.0.8-beta.4
```

This bumps version metadata across `pubspec.yaml`, `AppUpdateService`, `MainActivity.kt`, and `android/local.properties`, and outputs split APKs into `releases/v<version>/`.

---

## ⚖️ Disclaimer & License

- Google Music is an independent open-source music client and is **not affiliated with Google LLC or YouTube**.
- Released under the terms in the [`LICENSE`](LICENSE) file.

<div align="center">
  <br />
  <p><b>Crafted by <a href="https://github.com/Manikants98">Mani Kant Sharma</a> • If you like Google Music, consider giving it a ⭐</b></p>
</div>
