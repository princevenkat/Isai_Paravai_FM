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

---

## ☁️ Deploying to Vercel (Production)

### Why `ECONNREFUSED 127.0.0.1:3306` Happened
Vercel is a serverless cloud environment (AWS Lambda). On Vercel:
1. `localhost` / `127.0.0.1` refers to the isolated serverless container, **not your computer**. There is no MySQL server running inside Vercel.
2. To use MySQL on Vercel, you need a **cloud-hosted MySQL database**.

### Free Cloud MySQL Providers (Recommended)
1. **TiDB Cloud (Free Serverless)**:
   - Go to [tidbcloud.com](https://tidbcloud.com) -> Create free Serverless cluster.
   - Click **Connect** -> Copy connection parameters or standard MySQL connection string.
2. **Aiven for MySQL**:
   - Go to [aiven.io](https://aiven.io) -> Free MySQL service.
3. **Railway**:
   - Go to [railway.app](https://railway.app) -> New Project -> Provision MySQL -> Copy `DATABASE_URL`.

### Setting Environment Variables in Vercel
In your Vercel Dashboard -> Your Project -> **Settings** -> **Environment Variables**, add:

| Variable | Example Value | Description |
| :--- | :--- | :--- |
| `DB_HOST` | `gateway01.us-east-1.prod.aws.tidbcloud.com` | Cloud MySQL host |
| `DB_PORT` | `4000` (or `3306`) | Cloud MySQL port |
| `DB_USER` | `xxxx.root` | Database username |
| `DB_PASSWORD` | `your_secret_password` | Database password |
| `DB_NAME` | `isai_paravai_radio` | Database name |
| `DB_SSL` | `true` | Required for secure cloud connections |

*Alternatively, you can provide a single `DATABASE_URL`:*
```
DATABASE_URL=mysql://user:password@host:port/database?ssl={"rejectUnauthorized":false}
```

---

## 🗄️ Vercel Blob Storage (Cloud Uploads)

To permanently store uploaded station logos, app logos, and category icons on Vercel's global CDN:

1. Open your project on the **[Vercel Dashboard](https://vercel.com/dashboard)**.
2. Go to the **Storage** tab.
3. Click **Create Database** or **Create Store** → select **Blob**.
4. Choose a name (e.g. `isai-paravai-storage`) and click **Create**.
5. Connect it to your project (`isai-paravai-radio` or `fmradio`).
6. Vercel automatically creates the environment variable:
   ```
   BLOB_READ_WRITE_TOKEN=vercel_blob_rw_...
   ```
7. That's it! When you upload any image in the Web Admin dashboard, the backend automatically detects `BLOB_READ_WRITE_TOKEN`, uploads the image to Vercel Blob, and returns a public global CDN URL (e.g. `https://xxxx.public.blob.vercel-storage.com/...`).

### Auto-Fallback (Safe Mode)
Even if your cloud database credentials are not yet configured on Vercel, the backend automatically enters **Safe Mode**:
- `GET /api/stations` returns all 35 Tamil stations from local bundled data.
- `GET /api/categories` returns all 11 default genres.
- `GET /api/branding` and `GET /api/theme` return full brand configurations.
- The web dashboard loads properly and reports database status in the Database Health panel.
- The deprecated `url.parse()` warning has been replaced with the modern WHATWG `new URL()` API.
