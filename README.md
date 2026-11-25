# Tamil Radio – Isai FM (தமிழ் வானொலி)
> **"உங்கள் இசை... உங்கள் வானொலி" (Your Music... Your Radio)**

A premium, production-quality Tamil Internet FM Radio mobile application built with **Flutter**, **Dart**, and **Material Design 3**, featuring an immersive dark-purple visual identity, verified live radio streams, uninterrupted background audio streaming with Android media notification, sleep timer, persistent favorites, and category discovery.

---

## 📻 Key Features

- **24x7 High-Quality Tamil FM Streaming:** Publicly accessible, legitimate live streams verified for high uptime and clear audio.
- **Premium Dark-Purple Aesthetic:**
  - Main Background: `#100B1D`
  - Secondary Background: `#1A1230`
  - Card Background: `#24183B`
  - Primary Purple: `#8B5CF6`
  - Accent Purple: `#A855F7`
  - Neon Highlight: `#C084FC`
  - Success/Live Indicator: `#22C55E`
- **Background Audio Playback:** Continues playing seamlessly when the phone is locked, minimized, or when switching to other apps.
- **Android Media Notification & Lock Screen Controls:** Integrated via `audio_service`, featuring Play/Pause, Next/Previous station controls, and channel metadata.
- **Audio Focus & Headphone Handling:** Configured via `audio_session` to automatically pause when headphones are unplugged and duck/pause during incoming phone calls or system alerts.
- **Full-Screen Radio Player:**
  - Glowing circular station artwork
  - Dynamic audio waveform animation
  - Live/Demo status badge
  - Station switching (Next/Previous)
  - Quick volume slider and mute toggle
  - Station sharing & official website launcher
- **Floating Mini Player:** Persistent mini-player above bottom navigation with smooth transitions to full player.
- **Sleep Timer:** Automatic playback termination after 15, 30, 45, or 60 minutes with live countdown display.
- **Explore & Categorization:**
  - Instant search in Tamil and English
  - Filter by genre: *Chennai FM*, *Tamil Hits*, *Melody Songs*, *90s Tamil Songs*, *Old Is Gold*, *Devotional*, *News*, *Classical*, and *Indie/Diaspora*
  - Filter by city: *Chennai*, *Madurai*, *Kodaikanal*, *Coimbatore*, *Tirunelveli*, *Global*
  - A-Z alphabetical sorting
- **Local Persistence:** Favorites and recently played station history saved locally via `shared_preferences`.
- **Authentic Catalog Transparency:** Legitimate live streams are clearly marked with a green `LIVE` badge, while terrestrial/app-only stations (such as Suryan FM and Mirchi) are marked with `DEMO ONLY` to ensure zero deceptive playback claims.

---

## 🏗️ Architecture & Project Structure

The project follows clean architecture principles with distinct separation of concerns and Riverpod state management:

```
lib/
├── main.dart                          # Application entry point & service initialization
├── app/
│   ├── app.dart                       # MaterialApp.router with custom dark-purple theme
│   └── router.dart                    # GoRouter configuration & shell navigation
├── core/
│   ├── constants/
│   │   ├── app_colors.dart            # Design system palette & gradients
│   │   └── app_strings.dart           # Tamil and English string constants
│   └── theme/
│       └── app_theme.dart             # Material 3 theme & GoogleFonts (Noto Sans Tamil)
├── data/
│   ├── models/
│   │   ├── radio_station.dart         # Station model with StationStatus enum & JSON parsing
│   │   └── category_model.dart        # Category definitions and metadata
│   ├── repositories/
│   │   └── radio_repository.dart      # Catalog query, filter, search, and category repository
│   └── sources/
│       └── station_data_source.dart   # Verified live Tamil streams & catalog data
├── services/
│   ├── audio/
│   │   ├── radio_audio_handler.dart   # BaseAudioHandler (just_audio + audio_service + audio_session)
│   │   └── radio_player_service.dart  # Player state notifier (buffering, volume, sleep timer)
│   ├── storage/
│   │   ├── favorites_service.dart     # SharedPreferences persistence for favorites & recent
│   │   └── settings_service.dart      # User preferences (language, quality, notifications)
│   └── network/
│       └── connectivity_service.dart  # Real-time network reachability monitoring
├── features/
│   ├── splash/splash_screen.dart      # Animated branded splash with audio wave
│   ├── home/home_screen.dart          # Featured station, carousels, and quick play
│   ├── explore/explore_screen.dart    # Search, category chips, city filter, and sorting
│   ├── player/player_screen.dart      # Full-screen glowing player with sleep timer
│   ├── favorites/favorites_screen.dart# Favorite stations list and empty state
│   └── settings/settings_screen.dart  # Language, audio quality, notifications, and info
└── shared/
    ├── providers/
    │   └── radio_providers.dart       # Riverpod providers for state injection
    └── widgets/
        ├── audio_wave_visualizer.dart # Dynamic waveform animation
        ├── live_badge.dart            # Status badges (LIVE, DEMO, OFFLINE)
        ├── mini_player.dart           # Persistent mini-player bar
        ├── station_card.dart          # Horizontal and vertical station cards
        └── loading_widget.dart        # Loading spinner & friendly error retry widgets
```

---

## 🛠️ Technology Stack

| Package | Version | Purpose |
|---|---|---|
| `just_audio` | `^0.9.46` | High-performance audio streaming engine |
| `audio_service` | `^0.18.18` | Background audio execution & system media notifications |
| `audio_session` | `^0.1.25` | Audio focus, interruptions, and headphone noisy events |
| `flutter_riverpod` | `^2.6.1` | Reactive and testable state management |
| `go_router` | `^14.8.1` | Declarative routing with bottom navigation shell |
| `google_fonts` | `^6.2.1` | Noto Sans Tamil typography |
| `shared_preferences`| `^2.5.3` | Local persistent storage |
| `cached_network_image` | `^3.4.1` | Image caching and memory optimization |
| `connectivity_plus`| `^6.1.4` | Network state detection |

---

## 🚀 Build & Run Instructions

### Prerequisites
- Flutter SDK 3.32+ (Dart 3.8+)
- Android SDK 34+
- Java JDK 17 or 21

### 1. Install Dependencies
```bash
flutter pub get
```

### 2. Run Code Analysis
```bash
flutter analyze
```

### 3. Run Automated Tests
```bash
flutter test
```

### 4. Run App on Android Emulator or Device
```bash
flutter run
```

### 5. Build Android App Bundle (.aab) for Google Play Store
Google Play mandates uploading an **Android App Bundle (.aab)** targeting API 34/35:
```bash
flutter build appbundle
```
Output location:
`build/app/outputs/bundle/release/app-release.aab`

### 6. Build Android APK for Direct Sideloading
```bash
flutter build apk --debug
# or for release:
flutter build apk --release
```
Output location:
`build/app/outputs/flutter-apk/app-debug.apk` (or `app-release.apk`)

---

## 📻 How to Add Verified Radio Streaming URLs

To add or update radio stations in the catalog:

1. Open `lib/data/sources/station_data_source.dart`.
2. Add a new `RadioStation` entry with the following schema:

```dart
RadioStation(
  id: 'unique_station_id',
  name: 'Station Name in English',
  tamilName: 'வானொலி பெயர்',
  description: 'Station description and genre information.',
  language: 'Tamil',
  category: 'tamil_hits', // or chennai_fm, melody, 90s_tamil, old_is_gold, devotional, news
  location: 'Chennai, Tamil Nadu',
  logoUrl: 'https://example.com/artwork.jpg',
  streamUrl: 'https://stream.server.com/live.aac', // HTTP/HTTPS or HLS .m3u8 URL
  websiteUrl: 'https://stationwebsite.com',
  status: StationStatus.verifiedLive, // or StationStatus.demoOnly if terrestrial
  frequency: '101.4 MHz FM',
  bitrate: 128,
  isFeatured: false,
)
```

### Stream Verification Guidelines:
- Ensure the stream URL returns `Content-Type: audio/mpeg`, `audio/aac`, `audio/aacp`, or `application/vnd.apple.mpegurl` (HLS).
- In Android, cleartext HTTP streaming is enabled via `android:usesCleartextTraffic="true"` in `AndroidManifest.xml` for maximum compatibility with legacy shoutcast/icecast servers.
- Always mark stations as `StationStatus.demoOnly` or `StationStatus.offline` if a legitimate public internet stream is not available for that broadcaster.

---

## 📄 License
This application is designed for open educational and personal entertainment use. All radio broadcast stream contents and trademarks are property of their respective broadcasters.
