# Isai Paravai FM - White-Label Reseller Web Admin & MySQL Backend

A complete web control dashboard and MySQL 8.0 backend that gives you **100% full remote control** over the mobile app for white-label reselling.

---

## 🚀 Quick Start

### 1. Prerequisites
- **Node.js** (v16+)
- **MySQL 8.0 Server** (Running on port `3306`)

### 2. Configure MySQL Connection
Database credentials can be configured via environment variables or default to standard local settings in [db.js](file:///d:/Mobile-App-Projects/fmradio/backend/db.js):
```bash
export DB_HOST=localhost
export DB_PORT=3306
export DB_USER=root
export DB_PASSWORD=root
export DB_NAME=isai_paravai_radio
```

### 3. Start the Server
```bash
cd backend
npm install
npm start
```
The server will automatically:
1. Connect to MySQL.
2. Create the `isai_paravai_radio` database if it doesn't exist.
3. Create all tables (`app_branding`, `app_theme`, `stations`, `analytics_events`).
4. Seed default brand identity and all 35 Tamil radio stations.
5. Launch the Web Admin on **http://localhost:3000**.

---

## 🎛️ Reseller Control Capabilities

Open **http://localhost:3000** in your web browser:

### 1. Live Telemetry & Analytics
- **Active Listeners Count**: Real-time listeners pinging heartbeats.
- **Total Listen Time**: Tracked accurately down to the minute/hour.
- **Total Plays**: Tracked every time any station starts playing.
- **Station Leaderboard**: Top stations ranked by views and listener duration.
- **Live Stream Log**: Event feed of user views, playback, and heartbeats.

### 2. App Branding (White-Label Reseller)
Update without rebuilding the app:
- **App Name & Subtitle**: Changes the app title everywhere.
- **Tamil & English Taglines**: Appears on splash and headers.
- **Author / Company**: Displayed in settings and about dialogues.
- **App Logo URL**: Replaces default logo dynamically.
- **App Announcement**: Remote broadcast banner to all users.
- **Support Email & Website URL**.

### 3. Dynamic Brand Colors & Themes
- Change primary colors in real time with the built-in color picker:
  - Midnight Purple (Scaffold background)
  - Deep Violet (Card backgrounds & headers)
  - Electric Magenta (Primary accents & FABs)
  - Sunset Orange (Secondary buttons & badges)
  - Bright Gold (Highlights, live badges, sliders)
  - Text Primary & Text Secondary
- **Built-in Presets**:
  - *Modern Purple* (Default Isai Paravai brand)
  - *Cyberpunk Neon*
  - *Royal Gold*
  - *Sunset Flame*
  - *Emerald Green*
- **Live Phone Mockup**: Previews the mobile UI appearance in real time as you tweak colors.

### 4. Stations Catalog Manager
- **Add New Stations**: Title, Tamil Name, Category, Stream URL, Logo URL, Bitrate, Location.
- **Edit & Delete Stations**: Instant catalog updates pushed to all active mobile users.
- **In-Browser Stream Tester**: Click to preview audio stream playback directly in the admin dashboard.

### 5. MySQL Database Panel
- View database health, connection status, table record counts, and database engine parameters.

---

## 📱 Mobile App Connection
- The mobile app connects to the backend using `lib/core/config/api_config.dart`.
- In Android Emulator: uses `http://10.0.2.2:3000`.
- On Physical Android Device: set `defaultBaseUrl` in `api_config.dart` to your PC's local IP (e.g., `http://192.168.1.100:3000`) or your hosted domain.
- **Offline First**: All branding and stations are cached locally using `SharedPreferences`, so if the server is offline or unreachable, the mobile app launches instantly without any delay.
