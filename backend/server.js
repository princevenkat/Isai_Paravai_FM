const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const db = require('./db');
const driveStreamer = require('./drive_streamer');

let sharp = null;
try {
  sharp = require('sharp');
} catch (_) {
  sharp = null;
}

const PORT = process.env.PORT || 3000;
const PUBLIC_DIR = path.join(__dirname, 'public');
const UPLOADS_DIR = path.join(PUBLIC_DIR, 'uploads');
const MEDIA_RESPONSE_CACHE = new Map();
const MAX_MEDIA_CACHE_ENTRIES = 120;

async function optimizeImageBuffer(inputBuffer, { width = 400, quality = 80, preservePngAlpha = false } = {}) {
  const safeQuality = Math.min(100, Math.max(20, parseInt(quality, 10) || 80));
  const safeWidth = Math.min(1200, Math.max(40, parseInt(width, 10) || 400));

  if (!sharp) {
    return {
      buffer: inputBuffer,
      contentType: preservePngAlpha ? 'image/png' : 'image/jpeg',
      width: 0,
      height: 0
    };
  }

  const pipeline = sharp(inputBuffer).rotate();
  const meta = await pipeline.metadata();
  const hasAlpha = Boolean(meta.hasAlpha) && preservePngAlpha;

  let transformed = pipeline.resize({
    width: safeWidth,
    withoutEnlargement: true
  });

  if (hasAlpha) {
    transformed = transformed.png({ compressionLevel: 9, palette: true, quality: safeQuality });
  } else {
    transformed = transformed.jpeg({ quality: safeQuality, mozjpeg: true });
  }

  const { data, info } = await transformed.toBuffer({ resolveWithObject: true });
  return {
    buffer: data,
    contentType: hasAlpha ? 'image/png' : 'image/jpeg',
    width: info.width || 0,
    height: info.height || 0
  };
}

function getCachedMediaVariant(key) {
  if (!MEDIA_RESPONSE_CACHE.has(key)) return null;
  const val = MEDIA_RESPONSE_CACHE.get(key);
  MEDIA_RESPONSE_CACHE.delete(key);
  MEDIA_RESPONSE_CACHE.set(key, val);
  return val;
}

function setCachedMediaVariant(key, val) {
  if (MEDIA_RESPONSE_CACHE.size >= MAX_MEDIA_CACHE_ENTRIES) {
    const oldestKey = MEDIA_RESPONSE_CACHE.keys().next().value;
    if (oldestKey) MEDIA_RESPONSE_CACHE.delete(oldestKey);
  }
  MEDIA_RESPONSE_CACHE.set(key, val);
}

const AUTO_SYNC_INTERVAL_MS = 15 * 60 * 1000;
const inflightDriveSyncs = new Map();
const driveSyncJobs = new Map();

async function enrichTracksWithAudioTags(items, collectionName = '', existingByDriveId = null) {
  if (!Array.isArray(items) || items.length === 0) return 0;
  let authContext = null;
  try {
    const accessToken = await driveStreamer.getValidAccessToken(db);
    const conf = await db.getGDriveConfig();
    authContext = {
      accessToken: accessToken || '',
      apiKey: conf.apiKey || process.env.GOOGLE_API_KEY || ''
    };
  } catch (_) {}
  if (!authContext || (!authContext.accessToken && !authContext.apiKey)) return 0;

  let enriched = 0;
  const candidates = items.filter(it => {
    if (!it.gdriveFileId) return false;
    // Skip expensive Drive Range ID3 fetches for tracks already stored in MySQL
    const existing = existingByDriveId ? existingByDriveId.get(it.gdriveFileId) : null;
    if (existing && (existing.artist || existing.album || existing.musicDirector)) {
      return false;
    }
    return !it.artist || !it.album || !it.musicDirector || it.album === collectionName;
  });
  const BATCH_SIZE = 12;
  for (let i = 0; i < candidates.length; i += BATCH_SIZE) {
    const batch = candidates.slice(i, i + BATCH_SIZE);
    await Promise.all(
      batch.map(async track => {
        const tags = await driveStreamer.fetchDriveAudioTags(track.gdriveFileId, db, authContext);
        if (!tags) return;
        let touched = false;
        if (!track.artist && tags.artist) {
          track.artist = tags.artist;
          touched = true;
        }
        if (tags.album && (!track.album || track.album === collectionName)) {
          track.album = tags.album;
          touched = true;
        }
        if (!track.musicDirector && tags.musicDirector) {
          track.musicDirector = tags.musicDirector;
          touched = true;
        }
        if (touched) enriched++;
      })
    );
  }
  return enriched;
}

async function syncCollectionFromDrive(idOrSlug, options = {}) {
  const { folderUrl = '', removeMissing = false, autoOnly = false } = options;
  const col = await db.getCollectionByIdOrSlug(idOrSlug, true);
  if (!col) return null;

  let folderId = folderUrl
    ? driveStreamer.extractDriveFolderId(folderUrl)
    : (col.driveFolderId || driveStreamer.extractDriveFolderId(col.sourceUrl || ''));

  if (!folderId && Array.isArray(col.items)) {
    const driveTrack = col.items.find(it => it.gdriveFileId);
    if (driveTrack) {
      folderId = await driveStreamer.getFileParentFolderId(driveTrack.gdriveFileId, db);
    }
  }

  if (!folderId) {
    if (autoOnly) return { skippedAuto: true, reason: 'no_folder_id', collection: col };
    throw new Error('No Google Drive folder linked to this collection. Paste a Google Drive folder URL first.');
  }

  if (autoOnly) {
    if (!col.autoSync) return { skippedAuto: true, reason: 'disabled', collection: col };
    const lastMs = col.lastSyncedAt ? new Date(col.lastSyncedAt).getTime() : 0;
    if (lastMs > 0 && (Date.now() - lastMs) < AUTO_SYNC_INTERVAL_MS) {
      return { skippedAuto: true, reason: 'fresh', collection: col };
    }
  }

  if (inflightDriveSyncs.has(col.id)) {
    return inflightDriveSyncs.get(col.id);
  }

  const syncPromise = (async () => {
    const canonicalUrl = folderUrl && driveStreamer.isDriveFolderUrl(folderUrl)
      ? folderUrl.trim()
      : (col.sourceUrl || `https://drive.google.com/drive/folders/${folderId}`);
    const folderRes = await driveStreamer.listDriveFolderContents(folderId, db);
    const remoteItems = folderRes.items || [];
    const existingByDriveId = new Map();
    if (Array.isArray(col.items)) {
      for (const it of col.items) {
        if (it.gdriveFileId) existingByDriveId.set(it.gdriveFileId, it);
      }
    }
    await enrichTracksWithAudioTags(remoteItems, folderRes.folderName || col.name, existingByDriveId);
    const result = await db.syncCollectionTracks(col.id, remoteItems, {
      removeMissing,
      sourceUrl: canonicalUrl,
      driveFolderId: folderId
    });
    if (result && (result.added > 0 || result.removed > 0)) {
      broadcastRealtime('collections_updated', {
        action: 'sync',
        collectionId: col.id,
        added: result.added,
        removed: result.removed
      });
    }
    return {
      ...result,
      driveFolderId: folderId,
      sourceUrl: canonicalUrl,
      folderName: folderRes.folderName || col.name
    };
  })();

  inflightDriveSyncs.set(col.id, syncPromise);
  try {
    return await syncPromise;
  } finally {
    inflightDriveSyncs.delete(col.id);
  }
}

async function autoSyncCollectionIfDue(idOrSlug) {
  try {
    await Promise.race([
      syncCollectionFromDrive(idOrSlug, { autoOnly: true }),
      new Promise(resolve => setTimeout(resolve, 4500))
    ]);
  } catch (err) {
    console.warn(`Auto-sync skipped for ${idOrSlug}:`, err.message);
  }
}
try {
  if (!fs.existsSync(UPLOADS_DIR)) {
    fs.mkdirSync(UPLOADS_DIR, { recursive: true });
  }
} catch (_) {
  // Read-only filesystem in serverless environments (e.g. Vercel)
}

// In-memory active listeners: Map<deviceId, { stationId, lastHeartbeat: timestamp }>
const activeListeners = new Map();

// Active SSE clients for instant push updates to mobile app
const sseClients = new Set();

function broadcastRealtime(type, data = {}) {
  const payload = `data: ${JSON.stringify({ type, timestamp: Date.now(), ...data })}\n\n`;
  for (const client of sseClients) {
    try {
      client.write(payload);
    } catch (_) {
      sseClients.delete(client);
    }
  }
}

function pruneActiveListeners() {
  const now = Date.now();
  for (const [deviceId, session] of activeListeners.entries()) {
    if (now - session.lastHeartbeat > 65000) {
      activeListeners.delete(deviceId);
    }
  }
}
// Active listener cleanup interval (only when running as standalone server)
if (require.main === module) {
  setInterval(pruneActiveListeners, 15000);
}

// Cached Google Play Store Stats (5 minute TTL)
const DEFAULT_PLAY_STORE_PACKAGE = process.env.PLAY_STORE_PACKAGE || 'com.tamilradio.isai.fmradio';
let playStoreCache = {
  packageId: '',
  data: null,
  fetchedAt: 0
};

function fetchHtmlText(targetUrl) {
  return new Promise((resolve, reject) => {
    const req = https.get(targetUrl, {
      headers: {
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
        'Accept-Language': 'en-US,en;q=0.9'
      },
      timeout: 8000
    }, (res) => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        return fetchHtmlText(res.headers.location).then(resolve).catch(reject);
      }
      if (res.statusCode !== 200) {
        return reject(new Error(`Google Play HTTP ${res.statusCode}`));
      }
      let raw = '';
      res.setEncoding('utf8');
      res.on('data', chunk => { raw += chunk; });
      res.on('end', () => resolve(raw));
    });
    req.on('error', reject);
    req.on('timeout', () => {
      req.destroy(new Error('Google Play Store request timeout'));
    });
  });
}

async function fetchPlayStoreStats(packageId = DEFAULT_PLAY_STORE_PACKAGE, forceRefresh = false) {
  const pkg = (packageId || DEFAULT_PLAY_STORE_PACKAGE).trim();
  const now = Date.now();
  if (!forceRefresh && playStoreCache.data && playStoreCache.packageId === pkg && (now - playStoreCache.fetchedAt < 5 * 60 * 1000)) {
    return playStoreCache.data;
  }

  const playUrl = `https://play.google.com/store/apps/details?id=${encodeURIComponent(pkg)}&hl=en&gl=US`;
  try {
    const html = await fetchHtmlText(playUrl);
    let appName = '';
    let developer = '';
    let downloadsDisplay = '';
    let minInstalls = 0;
    let downloadsExact = 0;
    let version = '';
    let updated = '';
    let rating = null;
    let reviewsCount = 0;
    let iconUrl = '';

    const ds5Match = html.match(/AF_initDataCallback\(\{key:\s*'ds:5'[\s\S]*?data:([\s\S]*?),\s*sideChannel:/);
    if (ds5Match && ds5Match[1]) {
      try {
        const parsed = JSON.parse(ds5Match[1]);
        const inner = parsed && parsed[1] && parsed[1][2] ? parsed[1][2] : null;
        if (Array.isArray(inner)) {
          appName = inner[0]?.[0] || '';
          const dlTuple = inner[13];
          if (Array.isArray(dlTuple)) {
            downloadsDisplay = String(dlTuple[0] || '');
            minInstalls = Number(dlTuple[1] || 0);
            downloadsExact = Number(dlTuple[2] || minInstalls || 0);
          }
          developer = inner[37]?.[0] || '';
          if (Array.isArray(inner[51])) {
            const scoreVal = inner[51]?.[0]?.[1];
            if (typeof scoreVal === 'number' && scoreVal > 0) {
              rating = Number(scoreVal.toFixed(1));
            }
            const revVal = inner[51]?.[2]?.[1];
            if (typeof revVal === 'number') {
              reviewsCount = revVal;
            }
          }
          iconUrl = inner[95]?.[0]?.[3]?.[2] || '';
          const extraObj = inner.find(x => x && typeof x === 'object' && !Array.isArray(x));
          if (extraObj) {
            version = extraObj['141']?.[0]?.[0]?.[0] || '';
            updated = extraObj['146']?.[0]?.[0] || '';
          }
        }
      } catch (_) {}
    }

    // HTML fallback if ds:5 structure changes
    if (!downloadsDisplay) {
      const dlHtmlMatch = html.match(/<div class="ClM7O">([^<]+)<\/div><div class="g1rdde">Downloads<\/div>/i);
      if (dlHtmlMatch) downloadsDisplay = dlHtmlMatch[1].trim();
    }

    const result = {
      available: true,
      packageId: pkg,
      appName: appName || 'Tamil FM Radio',
      developer: developer || 'Amigo Websolutions',
      downloadsDisplay: downloadsDisplay || (downloadsExact > 0 ? `${downloadsExact}+` : '0+'),
      downloadsExact,
      minInstalls,
      version,
      updated,
      rating,
      reviewsCount,
      iconUrl,
      playStoreUrl: `https://play.google.com/store/apps/details?id=${encodeURIComponent(pkg)}`,
      fetchedAt: new Date().toISOString()
    };

    playStoreCache = {
      packageId: pkg,
      data: result,
      fetchedAt: now
    };
    return result;
  } catch (err) {
    return {
      available: false,
      packageId: pkg,
      error: err.message,
      playStoreUrl: `https://play.google.com/store/apps/details?id=${encodeURIComponent(pkg)}`,
      fetchedAt: new Date().toISOString()
    };
  }
}

// MIME types for static files
const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
};

// Initialize MySQL Database
db.initDatabase().catch(err => {
  console.error('Initial DB init error:', err.message);
});

function renderM3uAccessDeniedPage() {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Admin Login Required - Isai Paravai FM</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      min-height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      padding: 20px;
      background: radial-gradient(circle at 50% -20%, #3D005E 0%, #0D001A 70%);
      font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
      color: #F3F0FA;
    }
    .gate-card {
      width: 100%;
      max-width: 400px;
      background: rgba(26, 0, 48, 0.85);
      border: 1px solid rgba(230, 0, 126, 0.35);
      border-radius: 20px;
      padding: 28px 24px;
      box-shadow: 0 18px 48px rgba(0, 0, 0, 0.55);
      text-align: center;
    }
    .lock-icon { font-size: 38px; margin-bottom: 10px; }
    h1 { font-size: 20px; font-weight: 800; margin-bottom: 8px; }
    p { font-size: 13px; color: #A396BE; margin-bottom: 20px; line-height: 1.45; }
    .field {
      width: 100%;
      padding: 11px 14px;
      margin-bottom: 12px;
      border-radius: 10px;
      border: 1px solid rgba(255,255,255,0.16);
      background: rgba(13, 0, 26, 0.75);
      color: #fff;
      font-size: 14px;
      outline: none;
    }
    .field:focus { border-color: #E6007E; }
    .btn {
      width: 100%;
      padding: 11px 16px;
      border: none;
      border-radius: 12px;
      background: linear-gradient(135deg, #E6007E, #8E00FF);
      color: #fff;
      font-weight: 700;
      font-size: 14px;
      cursor: pointer;
    }
    .err {
      display: none;
      margin-bottom: 12px;
      padding: 9px 12px;
      border-radius: 10px;
      background: rgba(239, 68, 68, 0.16);
      border: 1px solid rgba(239, 68, 68, 0.4);
      color: #FCA5A5;
      font-size: 12px;
    }
    .link {
      display: inline-block;
      margin-top: 14px;
      color: #60A5FA;
      font-size: 12px;
      text-decoration: none;
      font-weight: 600;
    }
  </style>
</head>
<body>
  <div class="gate-card">
    <div class="lock-icon">🔒</div>
    <h1>Admin Access Required</h1>
    <p>This playlist web player is restricted to administrators. Sign in to continue.</p>
    <div id="err" class="err"></div>
    <form onsubmit="submitLogin(event)">
      <input id="u" class="field" type="text" placeholder="Admin Username" required autocomplete="username">
      <input id="p" class="field" type="password" placeholder="Password" required autocomplete="current-password">
      <button class="btn" type="submit">Sign In & Open Player</button>
    </form>
    <a class="link" href="/">← Go to Admin Panel</a>
  </div>
  <script>
    async function submitLogin(e) {
      e.preventDefault();
      const err = document.getElementById('err');
      err.style.display = 'none';
      try {
        const res = await fetch('/api/auth/login', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            username: document.getElementById('u').value.trim(),
            password: document.getElementById('p').value
          })
        });
        const data = await res.json();
        if (!res.ok) {
          err.innerText = data.error || 'Invalid credentials';
          err.style.display = 'block';
          return;
        }
        window.location.reload();
      } catch (ex) {
        err.innerText = 'Login failed: ' + ex.message;
        err.style.display = 'block';
      }
    }
  </script>
</body>
</html>`;
}

// Interactive HTML5 Web Player for Collections and M3U playlists
function renderM3uWebPlayer(col, baseUrl, rawM3uUrl) {
  const cleanBase = (baseUrl || '').replace(/\/+$/, '');
  const tracks = (col.items || []).map((t, idx) => {
    let playUrl = t.streamUrl || '';
    if (playUrl.startsWith('/')) playUrl = `${cleanBase}${playUrl}`;
    const hasLyrics = Boolean(t.lyricsFileId || (t.lyricsText && t.lyricsText.trim()));
    return {
      index: idx + 1,
      id: t.id || `trk_${idx}`,
      title: t.title || `Track ${idx + 1}`,
      artist: t.artist || '',
      album: t.album || '',
      musicDirector: t.musicDirector || '',
      url: playUrl,
      coverUrl: t.coverUrl || col.coverUrl || '',
      duration: t.durationSeconds || 0,
      hasLyrics,
      lyricsUrl: hasLyrics ? `${cleanBase}/api/drive/lyrics?itemId=${encodeURIComponent(t.id)}` : ''
    };
  });

  const tracksJson = JSON.stringify(tracks).replace(/</g, '\\u003c');
  const colName = col.name || 'Isai Paravai Playlist';
  const totalDuration = tracks.reduce((acc, t) => acc + (t.duration || 0), 0);
  const durationText = totalDuration > 0 ? `${Math.floor(totalDuration / 60)} min` : `${tracks.length} Songs`;

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>${colName} - Isai Paravai FM Web Player</title>
  <link rel="icon" type="image/png" href="/assets/logo.png">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link href="https://fonts.googleapis.com/css2?family=Noto+Sans+Tamil:wght@400;600;700;800&family=Plus+Jakarta+Sans:wght@400;600;700;800&display=swap" rel="stylesheet">
  <style>
    :root {
      --bg: #0D001A;
      --card: rgba(26, 0, 48, 0.75);
      --border: rgba(230, 0, 126, 0.25);
      --pink: #E6007E;
      --gold: #FFD21F;
      --blue: #60A5FA;
      --text: #F3F0FA;
      --text-muted: #A396BE;
    }
    * { box-sizing: border-box; margin: 0; padding: 0; }
    body {
      background: radial-gradient(circle at 50% -20%, #3D005E 0%, #0D001A 70%);
      font-family: 'Plus Jakarta Sans', sans-serif;
      color: var(--text);
      height: 100vh;
      overflow: hidden;
      display: flex;
      flex-direction: column;
      padding: 14px 16px 86px;
    }
    .player-container {
      width: 100%;
      max-width: none;
      height: 100%;
      margin: 0;
    }
    .content-grid {
      display: grid;
      grid-template-columns: minmax(320px, 24vw) minmax(0, 1fr);
      gap: 16px;
      height: 100%;
      align-items: stretch;
    }
    .player-container.with-lyrics .content-grid {
      grid-template-columns: minmax(280px, 21vw) minmax(0, 1fr) minmax(340px, 26vw);
    }
    .left-pane {
      height: 100%;
      min-height: 0;
      display: flex;
    }
    .right-pane {
      height: 100%;
      min-height: 0;
      display: flex;
      flex-direction: column;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 20px;
      backdrop-filter: blur(16px);
      overflow: hidden;
    }
    .track-search-bar {
      padding: 12px 16px;
      border-bottom: 1px solid rgba(255,255,255,0.08);
      background: rgba(13, 0, 26, 0.35);
      display: flex;
      align-items: center;
      gap: 10px;
      flex-shrink: 0;
    }
    .track-search-input {
      flex: 1;
      background: rgba(255,255,255,0.07);
      border: 1px solid rgba(255,255,255,0.14);
      border-radius: 10px;
      padding: 8px 12px;
      color: #fff;
      font-size: 13px;
      outline: none;
    }
    .track-search-input:focus { border-color: var(--pink); }
    .track-search-count {
      font-size: 11.5px;
      color: var(--text-muted);
      white-space: nowrap;
      font-weight: 600;
    }
    .track-list {
      flex: 1;
      min-height: 0;
      overflow-y: auto;
    }
    .track-list::-webkit-scrollbar { width: 6px; }
    .track-list::-webkit-scrollbar-thumb {
      background: rgba(255,255,255,0.16);
      border-radius: 3px;
    }
    .lyrics-panel {
      display: none;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 20px;
      backdrop-filter: blur(16px);
      box-shadow: 0 10px 40px rgba(0,0,0,0.45);
      overflow: hidden;
      flex-direction: column;
      height: 100%;
      min-height: 0;
    }
    .lyrics-panel.open {
      display: flex;
    }
    @media (max-width: 920px) {
      body {
        height: auto;
        min-height: 100vh;
        overflow-y: auto;
        padding: 16px 14px 115px;
      }
      .player-container { height: auto; }
      .content-grid,
      .player-container.with-lyrics .content-grid {
        grid-template-columns: 1fr;
        height: auto;
      }
      .left-pane, .right-pane { height: auto; }
      .track-list { max-height: 55vh; }
      .lyrics-panel { height: 420px; }
    }
    .lyrics-header {
      padding: 16px 20px;
      border-bottom: 1px solid rgba(255,255,255,0.08);
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      background: rgba(13, 0, 26, 0.35);
    }
    .lyrics-header-title {
      font-size: 14px;
      font-weight: 800;
      color: #fff;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .lyrics-header-sub {
      font-size: 11px;
      color: var(--gold);
      margin-top: 2px;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .lyrics-close-btn {
      background: rgba(255,255,255,0.08);
      border: 1px solid rgba(255,255,255,0.15);
      color: #fff;
      width: 30px;
      height: 30px;
      border-radius: 50%;
      cursor: pointer;
      font-size: 14px;
      flex-shrink: 0;
    }
    .lyrics-close-btn:hover { background: rgba(230,0,126,0.35); }
    .lyrics-body {
      flex: 1;
      overflow-y: auto;
      padding: 24px 22px 120px;
      scroll-behavior: smooth;
      font-family: 'Noto Sans Tamil', 'Plus Jakarta Sans', sans-serif;
    }
    .lyrics-body::-webkit-scrollbar { width: 6px; }
    .lyrics-body::-webkit-scrollbar-thumb {
      background: rgba(255,255,255,0.16);
      border-radius: 3px;
    }
    .lyric-line {
      padding: 10px 6px;
      font-size: 16px;
      line-height: 1.5;
      font-weight: 600;
      color: rgba(255,255,255,0.45);
      transition: all 0.25s ease;
      cursor: pointer;
      border-radius: 8px;
    }
    .lyric-line:hover { color: rgba(255,255,255,0.8); background: rgba(255,255,255,0.04); }
    .lyric-line.passed { color: rgba(255,255,255,0.24); }
    .lyric-line.active {
      color: #fff;
      font-size: 19px;
      font-weight: 800;
      text-shadow: 0 0 18px rgba(255,255,255,0.4);
      transform: scale(1.02);
      transform-origin: left center;
    }
    .lyric-line.unsynced { color: rgba(255,255,255,0.88); cursor: default; }
    .lyric-break {
      display: flex;
      align-items: center;
      gap: 8px;
      padding: 12px 6px;
    }
    .lyric-dot {
      width: 7px;
      height: 7px;
      border-radius: 50%;
      background: rgba(255,255,255,0.35);
      transition: all 0.25s ease;
    }
    .lyric-break.active .lyric-dot {
      background: var(--gold);
      box-shadow: 0 0 10px var(--gold);
      animation: webDotWave 1.2s infinite ease-in-out;
    }
    .lyric-break.active .lyric-dot:nth-child(2) { animation-delay: 0.2s; }
    .lyric-break.active .lyric-dot:nth-child(3) { animation-delay: 0.4s; }
    @keyframes webDotWave {
      0%, 100% { transform: translateY(0) scale(0.95); opacity: 0.65; }
      50% { transform: translateY(-4px) scale(1.2); opacity: 1; }
    }
    .lyrics-empty {
      height: 100%;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      text-align: center;
      color: var(--text-muted);
      gap: 8px;
      padding: 20px;
      font-size: 13px;
    }
    .track-lyrics-tag {
      font-size: 10px;
      font-weight: 700;
      color: var(--gold);
      background: rgba(255, 210, 31, 0.12);
      border: 1px solid rgba(255, 210, 31, 0.35);
      padding: 3px 8px;
      border-radius: 999px;
      white-space: nowrap;
    }
    .bar-lyrics-btn {
      background: rgba(255,255,255,0.08);
      border: 1px solid rgba(255,255,255,0.18);
      color: #fff;
      padding: 6px 12px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 700;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      gap: 5px;
      transition: all 0.2s;
    }
    .bar-lyrics-btn.active, .bar-lyrics-btn:hover {
      background: linear-gradient(135deg, var(--pink), #8E00FF);
      border-color: var(--gold);
      box-shadow: 0 0 12px rgba(230,0,126,0.45);
    }
    .header-card {
      width: 100%;
      height: 100%;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 20px;
      padding: 22px;
      backdrop-filter: blur(16px);
      box-shadow: 0 10px 40px rgba(0,0,0,0.5), 0 0 30px rgba(230,0,126,0.15);
      display: flex;
      flex-direction: column;
      align-items: center;
      text-align: center;
      gap: 16px;
      overflow-y: auto;
    }
    .album-art {
      width: 100%;
      max-width: 240px;
      aspect-ratio: 1 / 1;
      border-radius: 18px;
      object-fit: cover;
      background: linear-gradient(135deg, #E6007E, #FFD21F);
      box-shadow: 0 10px 28px rgba(230,0,126,0.4);
      flex-shrink: 0;
      display: flex;
      align-items: center;
      justify-content: center;
      font-size: 56px;
    }
    .header-info { width: 100%; }
    .badge {
      display: inline-block;
      padding: 4px 10px;
      background: rgba(230,0,126,0.2);
      border: 1px solid rgba(230,0,126,0.4);
      color: #FF70B8;
      font-size: 11px;
      font-weight: 700;
      border-radius: 20px;
      text-transform: uppercase;
      margin-bottom: 8px;
    }
    h1 { font-size: 21px; font-weight: 800; color: #fff; margin-bottom: 6px; line-height: 1.25; }
    p.desc { font-size: 12.5px; color: var(--text-muted); line-height: 1.45; margin-bottom: 16px; }
    .actions-bar { display: flex; gap: 8px; flex-wrap: wrap; justify-content: center; }
    .btn {
      padding: 9px 18px;
      border-radius: 12px;
      border: none;
      font-weight: 700;
      font-size: 13px;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      gap: 6px;
      transition: all 0.2s;
    }
    .btn-primary {
      background: linear-gradient(135deg, var(--pink), #8E00FF);
      color: #fff;
      box-shadow: 0 4px 15px rgba(230,0,126,0.4);
    }
    .btn-primary:hover { transform: translateY(-2px); box-shadow: 0 6px 20px rgba(230,0,126,0.6); }
    .btn-secondary {
      background: rgba(255,255,255,0.08);
      color: #fff;
      border: 1px solid rgba(255,255,255,0.15);
    }
    .btn-secondary:hover { background: rgba(255,255,255,0.15); }
    .track-row {
      display: flex;
      align-items: center;
      padding: 14px 20px;
      border-bottom: 1px solid rgba(255,255,255,0.05);
      cursor: pointer;
      transition: background 0.15s;
      gap: 16px;
    }
    .track-row:hover { background: rgba(230,0,126,0.12); }
    .track-row.active {
      background: rgba(230,0,126,0.22);
      border-left: 4px solid var(--pink);
    }
    .track-num {
      width: 24px;
      font-weight: 700;
      font-size: 13px;
      color: var(--text-muted);
      text-align: center;
    }
    .track-row.active .track-num { color: var(--gold); }
    .track-meta { flex: 1; overflow: hidden; }
    .track-title {
      font-size: 14px;
      font-weight: 700;
      color: #fff;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    .track-row.active .track-title { color: var(--gold); }
    .track-artist {
      font-size: 12px;
      color: var(--text-muted);
      margin-top: 2px;
    }
    .track-play-btn {
      width: 36px;
      height: 36px;
      border-radius: 50%;
      background: rgba(255,255,255,0.08);
      border: 1px solid rgba(255,255,255,0.15);
      color: #fff;
      display: flex;
      align-items: center;
      justify-content: center;
      font-size: 14px;
      transition: all 0.2s;
    }
    .track-row:hover .track-play-btn, .track-row.active .track-play-btn {
      background: var(--pink);
      border-color: var(--pink);
      box-shadow: 0 0 12px rgba(230,0,126,0.6);
    }
    .player-bar {
      position: fixed;
      bottom: 0;
      left: 0;
      right: 0;
      background: rgba(13, 0, 26, 0.95);
      border-top: 1px solid var(--border);
      backdrop-filter: blur(20px);
      padding: 14px 24px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 20px;
      z-index: 1000;
      box-shadow: 0 -5px 25px rgba(0,0,0,0.6);
    }
    .now-playing { display: flex; align-items: center; gap: 14px; min-width: 180px; max-width: 260px; }
    .now-playing-title { font-size: 13px; font-weight: 700; color: #fff; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .now-playing-artist { font-size: 11px; color: var(--gold); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .player-controls { flex: 1; max-width: 480px; display: flex; flex-direction: column; align-items: center; gap: 6px; }
    .control-buttons { display: flex; align-items: center; gap: 14px; }
    .ctrl-btn {
      background: none;
      border: none;
      color: #fff;
      font-size: 18px;
      cursor: pointer;
      padding: 6px;
      display: flex;
      align-items: center;
      justify-content: center;
      transition: transform 0.1s;
    }
    .ctrl-btn:hover { transform: scale(1.15); color: var(--gold); }
    .ctrl-play {
      width: 42px;
      height: 42px;
      border-radius: 50%;
      background: linear-gradient(135deg, var(--pink), #9900ff);
      box-shadow: 0 0 15px rgba(230,0,126,0.6);
    }
    .progress-wrap { width: 100%; display: flex; align-items: center; gap: 10px; font-size: 11px; color: var(--text-muted); }
    .progress-bar {
      flex: 1;
      height: 5px;
      border-radius: 5px;
      background: rgba(255,255,255,0.15);
      cursor: pointer;
      position: relative;
    }
    .progress-fill { height: 100%; background: linear-gradient(90deg, var(--pink), var(--gold)); border-radius: 5px; width: 0%; }
    .toast {
      position: fixed;
      top: 20px;
      left: 50%;
      transform: translateX(-50%);
      background: #10B981;
      color: #fff;
      padding: 10px 20px;
      border-radius: 30px;
      font-weight: 700;
      font-size: 13px;
      box-shadow: 0 8px 24px rgba(0,0,0,0.4);
      display: none;
      z-index: 9999;
    }
  </style>
</head>
<body>
  <div id="toast" class="toast">Link Copied!</div>

  <div class="player-container" id="player-container">
    <div class="content-grid">
      <div class="left-pane">
        <div class="header-card">
          ${col.coverUrl ? `<img id="left-cover-art" src="${col.coverUrl}" class="album-art" alt="Cover" onerror="this.onerror=null;this.src='/assets/logo.png';">` : `<img id="left-cover-art" src="/assets/logo.png" class="album-art" alt="Cover">`}
          <div class="header-info">
            <span class="badge">🔥 ${col.genre || 'Collection'} • ${tracks.length} Tracks</span>
            <h1>${colName}</h1>
            <p class="desc">${col.description || 'Continuous playlist powered by Isai Paravai FM.'}</p>
            <div class="actions-bar">
              <button class="btn btn-primary" onclick="playTrack(0)">▶ Play All</button>
              <button class="btn btn-secondary" id="header-lyrics-btn" onclick="toggleLyricsPanel()">📝 Lyrics</button>
              <button class="btn btn-secondary" onclick="copyM3uUrl()">📋 Copy M3U</button>
              <a href="${rawM3uUrl}" download="${col.slug || 'playlist'}.m3u" class="btn btn-secondary" style="text-decoration:none;">⬇️ Download</a>
            </div>
          </div>
        </div>
      </div>

      <div class="right-pane">
        <div class="track-search-bar">
          <input type="text" class="track-search-input" id="web-track-search" placeholder="Search ${tracks.length} songs or singers..." oninput="filterWebTracks(this.value)">
          <span class="track-search-count" id="web-track-count">${tracks.length} songs</span>
        </div>
        <div class="track-list" id="tracklist-container">
          ${tracks.map((t, i) => `
            <div class="track-row" id="track-row-${i}" onclick="playTrack(${i})">
              <div class="track-num">${i + 1}</div>
              <div class="track-meta">
                <div class="track-title">${t.title}</div>
                <div class="track-artist">${t.artist || 'Isai Paravai'}</div>
              </div>
              ${t.hasLyrics ? `<span class="track-lyrics-tag">Lyrics</span>` : ''}
              <div class="track-play-btn" id="btn-play-${i}">▶</div>
            </div>
          `).join('')}
        </div>
      </div>

      <aside class="lyrics-panel" id="lyrics-panel">
        <div class="lyrics-header">
          <div style="overflow:hidden;">
            <div class="lyrics-header-title" id="lyrics-track-title">Lyrics</div>
            <div class="lyrics-header-sub" id="lyrics-track-sub">Select a song with lyrics</div>
          </div>
          <button class="lyrics-close-btn" onclick="toggleLyricsPanel(false)" title="Close Lyrics">✕</button>
        </div>
        <div class="lyrics-body" id="lyrics-body">
          <div class="lyrics-empty">Select a song to view synced lyrics.</div>
        </div>
      </aside>
    </div>
  </div>

  <div class="player-bar">
    <div class="now-playing">
      <div style="font-size: 26px;">🎵</div>
      <div style="overflow: hidden;">
        <div class="now-playing-title" id="bar-title">Select a song</div>
        <div class="now-playing-artist" id="bar-artist">${colName}</div>
      </div>
    </div>

    <div class="player-controls">
      <div class="control-buttons">
        <button class="ctrl-btn" onclick="prevTrack()" title="Previous Track">⏮</button>
        <button class="ctrl-btn ctrl-play" id="btn-play-pause" onclick="togglePlayPause()" title="Play / Pause">▶</button>
        <button class="ctrl-btn" onclick="nextTrack()" title="Next Track">⏭</button>
      </div>
      <div class="progress-wrap">
        <span id="curr-time">0:00</span>
        <div class="progress-bar" id="progress-bar" onclick="seek(event)">
          <div class="progress-fill" id="progress-fill"></div>
        </div>
        <span id="total-time">0:00</span>
      </div>
    </div>

    <div style="display: flex; align-items: center; gap: 12px; min-width: 170px; justify-content: flex-end;">
      <button class="bar-lyrics-btn" id="bar-lyrics-btn" onclick="toggleLyricsPanel()" title="Toggle Lyrics">📝 Lyrics</button>
      <a href="/" style="color: var(--blue); font-size: 12px; text-decoration: none; font-weight: 600;">📡 Admin Panel</a>
    </div>
  </div>

  <audio id="audio" preload="auto"></audio>

  <script>
    const tracks = ${tracksJson};
    let currentIndex = -1;
    let lyricsOpen = false;
    const lyricsCache = {};
    let currentLyrics = null;
    let lastActiveLyricIdx = -1;
    let lastManualScrollAt = 0;

    const audio = document.getElementById('audio');
    const playPauseBtn = document.getElementById('btn-play-pause');
    const barTitle = document.getElementById('bar-title');
    const barArtist = document.getElementById('bar-artist');
    const progressFill = document.getElementById('progress-fill');
    const currTimeSpan = document.getElementById('curr-time');
    const totalTimeSpan = document.getElementById('total-time');
    const playerContainer = document.getElementById('player-container');
    const lyricsPanel = document.getElementById('lyrics-panel');
    const lyricsBody = document.getElementById('lyrics-body');
    const lyricsTrackTitle = document.getElementById('lyrics-track-title');
    const lyricsTrackSub = document.getElementById('lyrics-track-sub');
    const barLyricsBtn = document.getElementById('bar-lyrics-btn');
    const headerLyricsBtn = document.getElementById('header-lyrics-btn');
    const leftCoverArt = document.getElementById('left-cover-art');
    const defaultCoverUrl = '${col.coverUrl || '/assets/logo.png'}';

    lyricsBody.addEventListener('wheel', () => { lastManualScrollAt = Date.now(); }, { passive: true });
    lyricsBody.addEventListener('touchmove', () => { lastManualScrollAt = Date.now(); }, { passive: true });

    function toggleLyricsPanel(forceState) {
      lyricsOpen = typeof forceState === 'boolean' ? forceState : !lyricsOpen;
      lyricsPanel.classList.toggle('open', lyricsOpen);
      playerContainer.classList.toggle('with-lyrics', lyricsOpen);
      if (barLyricsBtn) barLyricsBtn.classList.toggle('active', lyricsOpen);
      if (headerLyricsBtn) headerLyricsBtn.innerText = lyricsOpen ? '✕ Hide Lyrics' : '📝 Lyrics';
      if (lyricsOpen && currentIndex >= 0) {
        loadLyricsForTrack(tracks[currentIndex]);
      }
    }

    // Open lyrics panel by default
    toggleLyricsPanel(true);

    function normalizeSyncedLines(lines) {
      const out = [];
      if (lines.length > 0 && lines[0].timeMs >= 7000 && !lines[0].isBreak) {
        out.push({ timeMs: 0, text: '', isBreak: true });
      }
      for (let i = 0; i < lines.length; i++) {
        const curr = lines[i];
        if (curr.isBreak) {
          if (out.length && out[out.length - 1].isBreak) continue;
          out.push(curr);
          continue;
        }
        out.push(curr);
        if (i + 1 < lines.length) {
          const next = lines[i + 1];
          if (!next.isBreak && curr.timeMs != null && next.timeMs != null && (next.timeMs - curr.timeMs) >= 14000) {
            out.push({ timeMs: curr.timeMs + 7500, text: '', isBreak: true });
          }
        }
      }
      return out;
    }

    async function loadLyricsForTrack(t) {
      if (!t) return;
      lyricsTrackTitle.innerText = t.title || 'Lyrics';
      lyricsTrackSub.innerText = [t.artist, t.album, t.musicDirector].filter(Boolean).join(' • ') || '${colName}';
      lastActiveLyricIdx = -1;
      lastManualScrollAt = 0;

      if (!t.lyricsUrl) {
        currentLyrics = null;
        lyricsBody.innerHTML = '<div class="lyrics-empty">No lyrics uploaded for this track yet.</div>';
        return;
      }

      if (lyricsCache[t.id]) {
        currentLyrics = lyricsCache[t.id];
        renderLyricsLines();
        return;
      }

      lyricsBody.innerHTML = '<div class="lyrics-empty">Loading lyrics...</div>';
      try {
        const res = await fetch(t.lyricsUrl);
        const data = await res.json();
        let lines = (data.lines || []).map(l => ({
          timeMs: l.timeMs != null ? Number(l.timeMs) : null,
          text: String(l.text || '').trim(),
          isBreak: Boolean(l.isBreak) || (!String(l.text || '').trim() && data.isSynced)
        })).filter(l => l.text || l.isBreak);

        if (data.isSynced && lines.length > 0) {
          lines = normalizeSyncedLines(lines);
        }

        const parsed = {
          hasLyrics: Boolean(data.hasLyrics) && lines.some(l => !l.isBreak && l.text),
          isSynced: Boolean(data.isSynced),
          lines
        };
        lyricsCache[t.id] = parsed;
        if (tracks[currentIndex] && tracks[currentIndex].id === t.id) {
          currentLyrics = parsed;
          renderLyricsLines();
        }
      } catch (err) {
        lyricsBody.innerHTML = '<div class="lyrics-empty">Unable to load lyrics right now.</div>';
      }
    }

    function renderLyricsLines() {
      if (!currentLyrics || !currentLyrics.hasLyrics) {
        lyricsBody.innerHTML = '<div class="lyrics-empty">No lyrics uploaded for this track yet.</div>';
        return;
      }
      lyricsBody.innerHTML = currentLyrics.lines.map((line, idx) => {
        if (line.isBreak) {
          return '<div class="lyric-break" id="lyric-line-' + idx + '" onclick="seekToLyric(' + idx + ')"><span class="lyric-dot"></span><span class="lyric-dot"></span><span class="lyric-dot"></span></div>';
        }
        const cls = currentLyrics.isSynced ? 'lyric-line' : 'lyric-line unsynced';
        return '<div class="' + cls + '" id="lyric-line-' + idx + '" onclick="seekToLyric(' + idx + ')">' + escapeWebHtml(line.text) + '</div>';
      }).join('');
      syncActiveLyric();
    }

    function seekToLyric(idx) {
      if (!currentLyrics || !currentLyrics.isSynced) return;
      const line = currentLyrics.lines[idx];
      if (!line || line.timeMs == null) return;
      lastManualScrollAt = 0;
      lastActiveLyricIdx = -1;
      audio.currentTime = line.timeMs / 1000;
      if (audio.paused) {
        audio.play().catch(() => {});
        playPauseBtn.innerText = '⏸';
      }
      syncActiveLyric();
    }

    function syncActiveLyric() {
      if (!lyricsOpen || !currentLyrics || !currentLyrics.isSynced || !currentLyrics.lines.length) return;
      const posMs = (audio.currentTime || 0) * 1000;
      let activeIdx = -1;
      for (let i = 0; i < currentLyrics.lines.length; i++) {
        const t = currentLyrics.lines[i].timeMs;
        if (t != null && t <= posMs + 150) activeIdx = i;
        else if (t != null && t > posMs + 150) break;
      }

      if (activeIdx === lastActiveLyricIdx) return;
      lastActiveLyricIdx = activeIdx;

      currentLyrics.lines.forEach((_, idx) => {
        const el = document.getElementById('lyric-line-' + idx);
        if (!el) return;
        el.classList.toggle('active', idx === activeIdx);
        el.classList.toggle('passed', activeIdx >= 0 && idx < activeIdx);
      });

      if (activeIdx >= 0 && (Date.now() - lastManualScrollAt > 2800)) {
        const activeEl = document.getElementById('lyric-line-' + activeIdx);
        if (activeEl) {
          const targetTop = activeEl.offsetTop - lyricsBody.clientHeight * 0.3;
          lyricsBody.scrollTo({ top: Math.max(0, targetTop), behavior: 'smooth' });
        }
      }
    }

    function filterWebTracks(query) {
      const q = (query || '').toLowerCase().trim();
      let shown = 0;
      document.querySelectorAll('.track-row').forEach((row, i) => {
        const t = tracks[i];
        const match = !q ||
          (t.title && t.title.toLowerCase().includes(q)) ||
          (t.artist && t.artist.toLowerCase().includes(q));
        row.style.display = match ? 'flex' : 'none';
        if (match) shown++;
      });
      const cnt = document.getElementById('web-track-count');
      if (cnt) cnt.innerText = shown === tracks.length ? tracks.length + ' songs' : shown + ' / ' + tracks.length;
    }

    function escapeWebHtml(str) {
      return String(str || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    function playTrack(idx) {
      if (idx < 0 || idx >= tracks.length) return;
      currentIndex = idx;
      const t = tracks[idx];
      audio.src = t.url;
      audio.play().catch(e => console.log('Autoplay blocked:', e));
      updateActiveRow();
      barTitle.innerText = t.title;
      barArtist.innerText = t.artist || '${colName}';
      playPauseBtn.innerText = '⏸';
      if (leftCoverArt) {
        leftCoverArt.src = t.coverUrl || defaultCoverUrl;
      }
      if (t.hasLyrics && !lyricsOpen) {
        toggleLyricsPanel(true);
      } else if (lyricsOpen) {
        loadLyricsForTrack(t);
      }
    }

    function togglePlayPause() {
      if (!audio.src) {
        playTrack(0);
        return;
      }
      if (audio.paused) {
        audio.play();
        playPauseBtn.innerText = '⏸';
      } else {
        audio.pause();
        playPauseBtn.innerText = '▶';
      }
    }

    function nextTrack() {
      if (currentIndex < tracks.length - 1) {
        playTrack(currentIndex + 1);
      } else {
        playTrack(0);
      }
    }

    function prevTrack() {
      if (currentIndex > 0) {
        playTrack(currentIndex - 1);
      } else {
        playTrack(tracks.length - 1);
      }
    }

    function updateActiveRow() {
      document.querySelectorAll('.track-row').forEach((row, i) => {
        const btn = document.getElementById('btn-play-' + i);
        if (i === currentIndex) {
          row.classList.add('active');
          if (btn) btn.innerText = '⏸';
        } else {
          row.classList.remove('active');
          if (btn) btn.innerText = '▶';
        }
      });
    }

    audio.addEventListener('ended', () => {
      nextTrack();
    });

    audio.addEventListener('timeupdate', () => {
      if (!audio.duration) return;
      const pct = (audio.currentTime / audio.duration) * 100;
      progressFill.style.width = pct + '%';
      currTimeSpan.innerText = formatTime(audio.currentTime);
      totalTimeSpan.innerText = formatTime(audio.duration);
      syncActiveLyric();
    });

    function seek(e) {
      const bar = document.getElementById('progress-bar');
      const rect = bar.getBoundingClientRect();
      const clickX = e.clientX - rect.left;
      const ratio = clickX / rect.width;
      if (audio.duration) {
        lastManualScrollAt = 0;
        lastActiveLyricIdx = -1;
        audio.currentTime = ratio * audio.duration;
        syncActiveLyric();
      }
    }

    function formatTime(sec) {
      if (isNaN(sec)) return '0:00';
      const m = Math.floor(sec / 60);
      const s = Math.floor(sec % 60);
      return m + ':' + (s < 10 ? '0' : '') + s;
    }

    function copyM3uUrl() {
      const url = '${rawM3uUrl}';
      navigator.clipboard.writeText(url).then(() => {
        const toast = document.getElementById('toast');
        toast.style.display = 'block';
        setTimeout(() => toast.style.display = 'none', 2500);
      });
    }
  </script>
</body>
</html>`;
}

// Main HTTP Server
const server = http.createServer(async (req, res) => {
  // Set CORS headers for Flutter Mobile & Web Admin
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PUT, DELETE, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-Device-Id');

  if (req.method === 'OPTIONS') {
    res.writeHead(204);
    res.end();
    return;
  }

  const parsedUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = parsedUrl.pathname;
  const query = Object.fromEntries(parsedUrl.searchParams.entries());

  // JSON Body Parser Helper
  function readBody() {
    return new Promise((resolve, reject) => {
      let body = '';
      req.on('data', chunk => {
        body += chunk;
        if (body.length > 5 * 1024 * 1024) {
          req.destroy();
          reject(new Error('Payload too large'));
        }
      });
      req.on('end', () => {
        try {
          resolve(body ? JSON.parse(body) : {});
        } catch (err) {
          reject(err);
        }
      });
      req.on('error', reject);
    });
  }

  function sendJson(statusCode, data) {
    res.writeHead(statusCode, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify(data));
  }

  function getBaseUrl() {
    const host = req.headers.host || `localhost:${PORT}`;
    const protocol = req.headers['x-forwarded-proto'] || (req.connection?.encrypted ? 'https' : 'http');
    return `${protocol}://${host}`;
  }

  function sanitizeMediaUrl(mediaUrl) {
    if (!mediaUrl || typeof mediaUrl !== 'string') return mediaUrl;
    const trimmed = mediaUrl.trim();
    if (!trimmed) return mediaUrl;
    const baseUrl = getBaseUrl();

    // Rewrite relative backend paths to the active host
    if (trimmed.startsWith('/api/') || trimmed.startsWith('/uploads/')) {
      return `${baseUrl}${trimmed}`;
    }

    // Rewrite legacy/migrated backend API & media URLs (e.g. after domain change) to active host
    try {
      const parsed = new URL(trimmed);
      const isInternalPath =
        parsed.pathname.startsWith('/api/m3u/') ||
        parsed.pathname.startsWith('/api/collections/') ||
        parsed.pathname.startsWith('/api/drive/') ||
        parsed.pathname.startsWith('/api/media/') ||
        parsed.pathname.startsWith('/uploads/');
      if (isInternalPath || parsed.hostname === 'isaiparavaifm.vercel.app') {
        return `${baseUrl}${parsed.pathname}${parsed.search}`;
      }
    } catch (_) {}

    return mediaUrl;
  }

  function parseCookies() {
    const raw = req.headers['cookie'] || '';
    const out = {};
    if (!raw) return out;
    for (const part of raw.split(';')) {
      const idx = part.indexOf('=');
      if (idx === -1) continue;
      const k = part.slice(0, idx).trim();
      const v = part.slice(idx + 1).trim();
      if (k) {
        try {
          out[k] = decodeURIComponent(v);
        } catch (_) {
          out[k] = v;
        }
      }
    }
    return out;
  }

  function buildAuthCookie(token, maxAgeSeconds = 604800) {
    const isHttps = req.headers['x-forwarded-proto'] === 'https' || Boolean(req.connection?.encrypted);
    const parts = [
      `admin_token=${encodeURIComponent(token || '')}`,
      'Path=/',
      'HttpOnly',
      'SameSite=Lax',
      `Max-Age=${maxAgeSeconds}`
    ];
    if (isHttps) parts.push('Secure');
    return parts.join('; ');
  }

  function checkAuth() {
    const authHeader = req.headers['authorization'] || req.headers['x-admin-token'] || '';
    let token = '';
    if (authHeader.startsWith('Bearer ')) {
      token = authHeader.substring(7).trim();
    } else if (authHeader.trim()) {
      token = authHeader.trim();
    } else {
      const cookies = parseCookies();
      token = (cookies.admin_token || '').trim();
    }
    return db.verifyAuthToken(token);
  }

  function requireAuth() {
    const user = checkAuth();
    if (!user) {
      sendJson(401, { error: 'Authentication required. Please log in.' });
      return null;
    }
    return user;
  }

  try {
    // ==========================================
    // 1. HEALTH & DATABASE STATUS
    // ==========================================
    if (pathname === '/api/health' || pathname === '/health') {
      const dbStatus = db.getStatus();
      const stations = await db.getAllStations();
      return sendJson(200, {
        status: 'ok',
        service: 'Isai Paravai FM Backend',
        databaseEngine: 'MySQL 8.0',
        dbStatus,
        version: '1.0.0',
        uptimeSeconds: Math.floor(process.uptime()),
        stationsCount: stations.length,
        activeListenersNow: activeListeners.size,
        timestamp: new Date().toISOString()
      });
    }

    if (pathname === '/api/realtime' && req.method === 'GET') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream',
        'Cache-Control': 'no-cache',
        'Connection': 'keep-alive',
        'Access-Control-Allow-Origin': '*'
      });
      res.write(': connected\n\n');
      sseClients.add(res);

      req.on('close', () => {
        sseClients.delete(res);
      });
      return;
    }

    if (pathname === '/api/db/status' && req.method === 'GET') {
      return sendJson(200, db.getStatus());
    }

    // ==========================================
    // AUTHENTICATION & LOGIN PROTECTION
    // ==========================================
    if (pathname === '/api/auth/login' && req.method === 'POST') {
      const body = await readBody();
      if (!body.username || !body.password) {
        return sendJson(400, { error: 'Username and password are required' });
      }
      const resLogin = await db.verifyAdminLogin(body.username.trim(), body.password);
      if (!resLogin.success) {
        return sendJson(401, { error: resLogin.message || 'Invalid credentials' });
      }
      if (resLogin.token) {
        res.setHeader('Set-Cookie', buildAuthCookie(resLogin.token, 604800));
      }
      return sendJson(200, resLogin);
    }

    if (pathname === '/api/auth/logout' && req.method === 'POST') {
      res.setHeader('Set-Cookie', buildAuthCookie('', 0));
      return sendJson(200, { success: true });
    }

    if (pathname === '/api/auth/verify' && req.method === 'GET') {
      const user = checkAuth();
      if (!user) {
        return sendJson(401, { authenticated: false });
      }
      const authHeader = req.headers['authorization'] || req.headers['x-admin-token'] || '';
      if (authHeader.startsWith('Bearer ')) {
        const bearerToken = authHeader.substring(7).trim();
        const cookies = parseCookies();
        if (bearerToken && cookies.admin_token !== bearerToken) {
          res.setHeader('Set-Cookie', buildAuthCookie(bearerToken, 604800));
        }
      }
      return sendJson(200, { authenticated: true, user });
    }

    if (pathname === '/api/auth/change-password' && req.method === 'POST') {
      const user = requireAuth();
      if (!user) return;
      const body = await readBody();
      if (!body.oldPassword || !body.newPassword) {
        return sendJson(400, { error: 'Both oldPassword and newPassword are required' });
      }
      const result = await db.updateAdminPassword(user.username, body.oldPassword, body.newPassword);
      if (!result.success) {
        return sendJson(400, { error: result.message });
      }
      const token = db.generateAuthToken({ id: user.id || 'usr_admin', username: user.username, role: 'admin' });
      res.setHeader('Set-Cookie', buildAuthCookie(token, 604800));
      return sendJson(200, { success: true, message: 'Password updated successfully', token });
    }

    // ==========================================
    // 2. BRANDING & RESELLER CONTROL (FULL APP CONTROL)
    // ==========================================
    if (pathname === '/api/branding' && req.method === 'GET') {
      const branding = await db.getBranding();
      if (branding) {
        branding.logo_url = sanitizeMediaUrl(branding.logo_url);
        branding.launcher_icon_url = sanitizeMediaUrl(branding.launcher_icon_url);
      }
      return sendJson(200, branding || {});
    }

    if (pathname === '/api/branding' && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateBranding(body);
      broadcastRealtime('branding_updated', { branding: updated });
      return sendJson(200, { success: true, branding: updated });
    }

    // ==========================================
    // 3. THEME & COLORS CONTROL
    // ==========================================
    if (pathname === '/api/theme' && req.method === 'GET') {
      const theme = await db.getTheme();
      return sendJson(200, theme || {});
    }

    if (pathname === '/api/theme' && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateTheme(body);
      broadcastRealtime('theme_updated', { theme: updated });
      return sendJson(200, { success: true, theme: updated });
    }

    // ==========================================
    // 4. REMOTE CONFIG (Used by mobile app on startup)
    // ==========================================
    if (pathname === '/api/config' && req.method === 'GET') {
      const branding = await db.getBranding();
      if (branding) {
        branding.logo_url = sanitizeMediaUrl(branding.logo_url);
        branding.launcher_icon_url = sanitizeMediaUrl(branding.launcher_icon_url);
      }
      const theme = await db.getTheme();
      const categories = await db.getAllCategories();
      const sanitizedCategories = categories.map(c => ({
        ...c,
        imageUrl: sanitizeMediaUrl(c.imageUrl)
      }));
      const homeSections = await db.getHomeSections();
      return sendJson(200, {
        branding: branding || {},
        theme: theme || {},
        categories: sanitizedCategories || [],
        homeSections: homeSections || [],
        announcement: branding?.announcement || '',
        streamTimeoutMs: branding?.stream_timeout_ms || 12000,
        version: branding?.version || '1.0.0',
        activeListenersNow: activeListeners.size
      });
    }

    // ==========================================
    // 5. STATIONS CRUD
    // ==========================================
    if (pathname === '/api/stations' && req.method === 'GET') {
      const includeHidden = query.includeHidden === '1' || query.includeHidden === 'true';
      const stations = await db.getAllStations(
        includeHidden ? query : { ...query, visibleOnly: true }
      );

      pruneActiveListeners();
      const activeMap = {};
      for (const session of activeListeners.values()) {
        activeMap[session.stationId] = (activeMap[session.stationId] || 0) + 1;
      }

      const enhanced = stations.map(st => ({
        ...st,
        logoUrl: sanitizeMediaUrl(st.logoUrl),
        streamUrl: sanitizeMediaUrl(st.streamUrl),
        activeListeners: activeMap[st.id] || 0
      }));

      return sendJson(200, {
        total: enhanced.length,
        stations: enhanced
      });
    }

    if (pathname === '/api/stations/reorder' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const orderedIds = Array.isArray(body) ? body : (body.orderedIds || body.ids || []);
      if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
        return sendJson(400, { error: 'orderedIds array is required' });
      }
      await db.reorderStations(orderedIds);
      broadcastRealtime('stations_updated', { action: 'reorder', orderedIds });
      return sendJson(200, { success: true, message: 'Stations reordered successfully' });
    }

    const stationMatch = pathname.match(/^\/api\/stations\/([a-zA-Z0-9_\-]+)$/);

    if (stationMatch && req.method === 'GET') {
      const station = await db.getStationById(stationMatch[1]);
      if (!station) return sendJson(404, { error: 'Station not found' });
      return sendJson(200, {
        ...station,
        logoUrl: sanitizeMediaUrl(station.logoUrl),
        streamUrl: sanitizeMediaUrl(station.streamUrl)
      });
    }

    if (pathname === '/api/stations' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      if (!body.name || !body.streamUrl) {
        return sendJson(400, { error: 'Name and streamUrl are required' });
      }
      const created = await db.addStation(body);
      broadcastRealtime('stations_updated', { action: 'add', station: created });
      return sendJson(201, { success: true, station: created });
    }

    if (stationMatch && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateStation(stationMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Station not found' });
      broadcastRealtime('stations_updated', { action: 'update', station: updated });
      return sendJson(200, { success: true, station: updated });
    }

    if (stationMatch && req.method === 'DELETE') {
      if (!requireAuth()) return;
      const ok = await db.deleteStation(stationMatch[1]);
      if (!ok) return sendJson(404, { error: 'Station not found' });
      broadcastRealtime('stations_updated', { action: 'delete', id: stationMatch[1] });
      return sendJson(200, { success: true, message: 'Station deleted' });
    }

    // ==========================================
    // 6. CATEGORIES CRUD
    // ==========================================
    if (pathname === '/api/categories' && req.method === 'GET') {
      const categories = await db.getAllCategories();
      const sanitizedCategories = categories.map(c => ({
        ...c,
        imageUrl: sanitizeMediaUrl(c.imageUrl)
      }));
      return sendJson(200, { total: sanitizedCategories.length, categories: sanitizedCategories });
    }

    if (pathname === '/api/categories/reorder' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const orderedIds = Array.isArray(body) ? body : (body.orderedIds || body.ids || []);
      if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
        return sendJson(400, { error: 'orderedIds array is required' });
      }
      await db.reorderCategories(orderedIds);
      broadcastRealtime('categories_updated', { action: 'reorder', orderedIds });
      return sendJson(200, { success: true, message: 'Categories reordered successfully' });
    }

    const catMatch = pathname.match(/^\/api\/categories\/([a-zA-Z0-9_\-]+)$/);

    if (catMatch && req.method === 'GET') {
      const cat = await db.getCategoryById(catMatch[1]);
      if (!cat) return sendJson(404, { error: 'Category not found' });
      return sendJson(200, {
        ...cat,
        imageUrl: sanitizeMediaUrl(cat.imageUrl)
      });
    }

    if (pathname === '/api/categories' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      if (!body.nameEn && !body.name) {
        return sendJson(400, { error: 'Category name is required' });
      }
      const created = await db.addCategory(body);
      broadcastRealtime('categories_updated', { action: 'add', category: created });
      return sendJson(201, { success: true, category: created });
    }

    if (catMatch && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateCategory(catMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Category not found' });
      broadcastRealtime('categories_updated', { action: 'update', category: updated });
      return sendJson(200, { success: true, category: updated });
    }

    if (catMatch && req.method === 'DELETE') {
      if (!requireAuth()) return;
      const ok = await db.deleteCategory(catMatch[1]);
      if (!ok) return sendJson(404, { error: 'Category not found' });
      broadcastRealtime('categories_updated', { action: 'delete', id: catMatch[1] });
      return sendJson(200, { success: true, message: 'Category deleted' });
    }

    // ==========================================
    // 6.5 HOME SCREEN SECTIONS LAYOUT & VISIBILITY
    // ==========================================
    if (pathname === '/api/home-sections' && req.method === 'GET') {
      const sections = await db.getHomeSections();
      return sendJson(200, { total: sections.length, sections });
    }

    if (pathname === '/api/home-sections/reorder' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const orderedIds = Array.isArray(body) ? body : (body.orderedIds || body.ids || []);
      if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
        return sendJson(400, { error: 'orderedIds array is required' });
      }
      await db.reorderHomeSections(orderedIds);
      broadcastRealtime('home_sections_updated', { action: 'reorder', orderedIds });
      return sendJson(200, { success: true, message: 'Home sections reordered successfully' });
    }

    if (pathname === '/api/home-sections/reset' && req.method === 'POST') {
      if (!requireAuth()) return;
      await db.resetHomeSections();
      broadcastRealtime('home_sections_updated', { action: 'reset' });
      const sections = await db.getHomeSections();
      return sendJson(200, { success: true, sections });
    }

    const homeSecMatch = pathname.match(/^\/api\/home-sections\/([a-zA-Z0-9_\-]+)$/);
    if (homeSecMatch && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateHomeSection(homeSecMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Home section not found' });
      broadcastRealtime('home_sections_updated', { action: 'update', section: updated });
      return sendJson(200, { success: true, section: updated });
    }

    // ==========================================
    // 7. FILE UPLOAD (FOR LOGO, LAUNCHER, STATIONS & CATEGORIES)
    // ==========================================
    async function serveStoredMedia(filename, rawBuffer, baseContentType, baseEtag) {
      const reqWidth = query.w ? parseInt(query.w, 10) : 0;
      const reqQuality = query.q ? parseInt(query.q, 10) : 80;
      const cacheKey = `${filename}|${reqWidth || 'orig'}|${reqQuality}`;

      let out = getCachedMediaVariant(cacheKey);
      if (!out) {
        let finalBuf = rawBuffer;
        let finalType = baseContentType || 'image/jpeg';
        if (sharp && (reqWidth > 0 || query.q)) {
          try {
            const transformed = await optimizeImageBuffer(rawBuffer, {
              width: reqWidth > 0 ? reqWidth : 400,
              quality: reqQuality,
              preservePngAlpha: finalType === 'image/png'
            });
            finalBuf = transformed.buffer;
            finalType = transformed.contentType;
          } catch (_) {}
        }
        const etag = `"${crypto.createHash('md5').update(finalBuf).digest('hex')}"`;
        out = { buffer: finalBuf, contentType: finalType, etag };
        setCachedMediaVariant(cacheKey, out);
      }

      if (req.headers['if-none-match'] === out.etag) {
        res.writeHead(304, {
          'ETag': out.etag,
          'Cache-Control': 'public, max-age=31536000, immutable',
          'Access-Control-Allow-Origin': '*'
        });
        return res.end();
      }

      res.writeHead(200, {
        'Content-Type': out.contentType,
        'Content-Length': out.buffer.length,
        'ETag': out.etag,
        'Cache-Control': 'public, max-age=31536000, immutable',
        'Access-Control-Allow-Origin': '*'
      });
      return res.end(req.method === 'HEAD' ? undefined : out.buffer);
    }

    const mediaAssetMatch = pathname.match(/^\/api\/media\/([^/]+)$/);
    if (mediaAssetMatch && (req.method === 'GET' || req.method === 'HEAD')) {
      const assetName = decodeURIComponent(mediaAssetMatch[1]);
      if (assetName !== 'blob') {
        const asset = await db.getMediaAsset(assetName);
        if (asset && asset.data) {
          return serveStoredMedia(asset.filename, asset.data, asset.content_type, asset.etag);
        }
        const diskPath = path.join(UPLOADS_DIR, path.basename(assetName));
        if (diskPath.startsWith(UPLOADS_DIR) && fs.existsSync(diskPath)) {
          const buf = fs.readFileSync(diskPath);
          const mime = MIME_TYPES[path.extname(diskPath).toLowerCase()] || 'image/jpeg';
          return serveStoredMedia(assetName, buf, mime, '');
        }
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        return res.end('Image not found');
      }
    }

    const uploadAssetMatch = pathname.match(/^\/uploads\/([^/]+)$/);
    if (uploadAssetMatch && (req.method === 'GET' || req.method === 'HEAD')) {
      const uploadName = decodeURIComponent(uploadAssetMatch[1]);
      const diskPath = path.join(UPLOADS_DIR, path.basename(uploadName));
      if (diskPath.startsWith(UPLOADS_DIR) && fs.existsSync(diskPath)) {
        const buf = fs.readFileSync(diskPath);
        const mime = MIME_TYPES[path.extname(diskPath).toLowerCase()] || 'image/jpeg';
        return serveStoredMedia(uploadName, buf, mime, '');
      }
      const asset = await db.getMediaAsset(uploadName);
      if (asset && asset.data) {
        return serveStoredMedia(asset.filename, asset.data, asset.content_type, asset.etag);
      }
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      return res.end('Upload not found');
    }

    if (pathname === '/api/upload' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      if (!body.filename || (!body.data && !body.base64)) {
        return sendJson(400, { error: 'filename and image data/base64 are required' });
      }

      let base64Data = body.data || body.base64;
      if (base64Data.includes(';base64,')) {
        base64Data = base64Data.split(';base64,')[1];
      }

      const rawExt = (path.extname(body.filename) || '.png').toLowerCase();
      const cleanBase = path.basename(body.filename, path.extname(body.filename)).replace(/[^a-zA-Z0-9_\-]/g, '_');
      const rawBuffer = Buffer.from(base64Data, 'base64');

      // Persistent MySQL Media Storage + Automatic Resize/Compression (?w=400&q=80)
      try {
        const preserveAlpha = rawExt === '.png' || rawExt === '.webp';
        const optimized = await optimizeImageBuffer(rawBuffer, {
          width: 400,
          quality: 80,
          preservePngAlpha: preserveAlpha
        });
        const outExt = optimized.contentType === 'image/png' ? '.png' : '.jpg';
        const safeFilename = `${Date.now()}_${cleanBase}${outExt}`;
        const etag = `"${crypto.createHash('md5').update(optimized.buffer).digest('hex')}"`;

        const saved = await db.saveMediaAsset({
          filename: safeFilename,
          contentType: optimized.contentType,
          data: optimized.buffer,
          width: optimized.width,
          height: optimized.height,
          etag
        });

        try {
          fs.writeFileSync(path.join(UPLOADS_DIR, safeFilename), optimized.buffer);
        } catch (_) {}

        if (!saved) {
          const isServerless = Boolean(process.env.VERCEL || process.env.AWS_LAMBDA_FUNCTION_NAME || process.env.NOW_REGION);
          if (isServerless && !fs.existsSync(path.join(UPLOADS_DIR, safeFilename))) {
            return sendJson(500, { error: 'Database unavailable for media upload' });
          }
        }

        const relativeUrl = `/api/media/${safeFilename}?w=400&q=80`;
        const fullUrl = `${getBaseUrl()}${relativeUrl}`;

        return sendJson(200, {
          success: true,
          filename: safeFilename,
          url: fullUrl,
          fullUrl: fullUrl,
          storage: saved ? 'mysql-media' : 'local'
        });
      } catch (uploadErr) {
        return sendJson(500, {
          error: `Media upload failed: ${uploadErr.message}`
        });
      }
    }

    // ==========================================
    // 8. ANALYTICS & TELEMETRY
    // ==========================================
    if (pathname === '/api/analytics/track' && req.method === 'POST') {
      const body = await readBody();
      if (!body.type || !body.stationId) {
        return sendJson(400, { error: 'type and stationId are required' });
      }
      await db.recordAnalyticsEvent(body);
      return sendJson(200, { success: true });
    }

    if (pathname === '/api/analytics/heartbeat' && req.method === 'POST') {
      const body = await readBody();
      if (!body.stationId || !body.deviceId) {
        return sendJson(400, { error: 'stationId and deviceId required' });
      }
      activeListeners.set(body.deviceId, {
        stationId: body.stationId,
        deviceModel: body.deviceModel || '',
        osVersion: body.osVersion || '',
        lastHeartbeat: Date.now()
      });
      return sendJson(200, { success: true, activeListeners: activeListeners.size });
    }

    if (pathname === '/api/analytics/summary' && req.method === 'GET') {
      pruneActiveListeners();
      const activeList = [];
      const activeMap = {};
      for (const [deviceId, session] of activeListeners.entries()) {
        activeMap[session.stationId] = (activeMap[session.stationId] || 0) + 1;
        const devParts = String(deviceId).split('_');
        const shortLabel = devParts.length >= 3 && devParts[devParts.length - 1]
            ? `Device #${devParts[devParts.length - 1]}`
            : (deviceId.length > 10 ? `Device …${deviceId.slice(-6)}` : deviceId);
        activeList.push({
          deviceId: shortLabel,
          deviceModel: session.deviceModel || '',
          osVersion: session.osVersion || '',
          rawDeviceId: deviceId,
          stationId: session.stationId,
          lastHeartbeat: session.lastHeartbeat,
          secondsAgo: Math.max(0, Math.round((Date.now() - session.lastHeartbeat) / 1000))
        });
      }
      const [summary, playStore] = await Promise.all([
        db.getAnalyticsSummary({
          count: activeListeners.size,
          activeMap,
          activeList
        }),
        fetchPlayStoreStats(query.packageId || DEFAULT_PLAY_STORE_PACKAGE, false).catch(() => null)
      ]);
      return sendJson(200, {
        ...(summary || {}),
        playStore: playStore || null
      });
    }

    // ==========================================
    // 5B. IN-APP USER RATINGS & REVIEWS
    // ==========================================
    if (pathname === '/api/reviews' && req.method === 'POST') {
      const body = await readBody();
      const rating = parseInt(body.rating, 10);
      if (!rating || rating < 1 || rating > 5) {
        return sendJson(400, { error: 'Rating between 1 and 5 is required' });
      }
      const review = await db.addAppReview({
        rating,
        reviewText: body.reviewText || '',
        userName: body.userName || '',
        deviceId: body.deviceId || '',
        deviceModel: body.deviceModel || '',
        appVersion: body.appVersion || ''
      });
      return sendJson(201, { success: true, review });
    }

    if (pathname === '/api/reviews' && req.method === 'GET') {
      if (!requireAuth()) return;
      const data = await db.getAppReviews(query.limit || 100);
      return sendJson(200, data);
    }

    const reviewMatch = pathname.match(/^\/api\/reviews\/([a-zA-Z0-9_\-]+)$/);
    if (reviewMatch && req.method === 'DELETE') {
      if (!requireAuth()) return;
      const deleted = await db.deleteAppReview(reviewMatch[1]);
      if (!deleted) return sendJson(404, { error: 'Review not found' });
      return sendJson(200, { success: true });
    }

    if (pathname === '/api/analytics/user-channels' && req.method === 'GET') {
      const stats = await db.getUserChannelStats({
        period: query.period || 'all',
        page: query.page || 1,
        pageSize: query.pageSize || 10,
        search: query.search || '',
        stationId: query.stationId || 'all',
        sortBy: query.sortBy || 'time',
        view: query.view || 'users'
      });
      return sendJson(200, stats);
    }

    if (pathname === '/api/playstore/stats' && req.method === 'GET') {
      const force = query.refresh === '1' || query.refresh === 'true';
      const pkg = query.packageId || DEFAULT_PLAY_STORE_PACKAGE;
      const stats = await fetchPlayStoreStats(pkg, force);
      return sendJson(200, stats);
    }

    // ==========================================
    // 9. GOOGLE DRIVE AUTHENTICATION & STREAM PROXY
    // ==========================================
    if (pathname === '/api/drive/auth/status' && req.method === 'GET') {
      const config = await db.getGDriveConfig();
      const redirectUri = `${getBaseUrl()}/api/drive/auth/callback`;
      return sendJson(200, {
        ...config,
        redirectUri
      });
    }

    if (pathname === '/api/drive/auth/config' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.saveGDriveConfig(body);
      return sendJson(200, { success: true, config: updated });
    }

    if (pathname === '/api/drive/auth/url' && req.method === 'GET') {
      const raw = await db.getGDriveRawTokens();
      if (!raw.clientId) {
        return sendJson(400, { error: 'Google Client ID is not configured. Please save Client ID in settings first.' });
      }
      const redirectUri = `${getBaseUrl()}/api/drive/auth/callback`;
      const authUrl = driveStreamer.generateOAuthUrl(redirectUri, raw.clientId);
      return sendJson(200, { url: authUrl, redirectUri });
    }

    if (pathname === '/api/drive/auth/callback' && req.method === 'GET') {
      const code = query.code;
      if (!code) {
        res.writeHead(400, { 'Content-Type': 'text/html; charset=utf-8' });
        return res.end('<h3>Error: Missing authorization code from Google</h3>');
      }

      try {
        const raw = await db.getGDriveRawTokens();
        if (!raw.clientId || !raw.clientSecret) {
          throw new Error('Google Client ID and Client Secret must be configured in database or .env');
        }

        const redirectUri = `${getBaseUrl()}/api/drive/auth/callback`;
        const tokenData = await driveStreamer.exchangeCodeForTokens(code, redirectUri, raw.clientId, raw.clientSecret);
        const accountEmail = await driveStreamer.getAccountEmail(tokenData.access_token);
        const tokenExpiry = Date.now() + ((tokenData.expires_in || 3600) * 1000);

        await db.saveGDriveTokens({
          accessToken: tokenData.access_token,
          refreshToken: tokenData.refresh_token,
          tokenExpiry,
          accountEmail
        });

        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
        return res.end(`
          <!DOCTYPE html>
          <html>
          <head>
            <title>Google Drive Connected</title>
            <style>
              body {
                background: #18002F;
                color: #FFFFFF;
                font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
                display: flex;
                align-items: center;
                justify-content: center;
                height: 100vh;
                margin: 0;
                text-align: center;
              }
              .box {
                background: #22053D;
                border: 1px solid #4B087A;
                border-radius: 20px;
                padding: 40px 32px;
                max-width: 440px;
                box-shadow: 0 16px 40px rgba(0,0,0,0.5);
              }
              h2 { color: #22C55E; margin: 10px 0; font-size: 24px; }
              p { color: #D8CBEB; font-size: 14px; margin: 8px 0; }
              .btn {
                background: linear-gradient(135deg, #E6007E, #FF5A24);
                color: #fff;
                padding: 10px 24px;
                border-radius: 10px;
                text-decoration: none;
                display: inline-block;
                margin-top: 16px;
                font-weight: 700;
              }
            </style>
          </head>
          <body>
            <div class="box">
              <div style="font-size: 44px; margin-bottom: 8px;">🎉</div>
              <h2>Google Drive Connected!</h2>
              <p>Successfully authenticated account: <strong style="color: #FFD21F;">${accountEmail || 'Google Drive'}</strong></p>
              <p style="color: #9580B2; font-size: 12px; margin-top: 16px;">This window will close automatically...</p>
              <a href="/#collections" class="btn" onclick="window.close()">Return to Admin Dashboard</a>
            </div>
            <script>
              if (window.opener) {
                try {
                  window.opener.postMessage({ type: 'gdrive_connected', email: '${accountEmail}' }, '*');
                } catch(_) {}
                setTimeout(() => window.close(), 2500);
              } else {
                setTimeout(() => { location.href = '/#collections'; }, 2500);
              }
            </script>
          </body>
          </html>
        `);
      } catch (err) {
        console.error('Google Drive auth callback error:', err);
        res.writeHead(500, { 'Content-Type': 'text/html; charset=utf-8' });
        return res.end(`
          <div style="background:#18002F;color:#EF4444;font-family:sans-serif;padding:30px;text-align:center;">
            <h2>Google Drive Connection Failed</h2>
            <p>${err.message}</p>
            <a href="/#collections" style="color:#FFF;">Back to Admin Panel</a>
          </div>
        `);
      }
    }

    if (pathname === '/api/drive/auth/disconnect' && req.method === 'POST') {
      if (!requireAuth()) return;
      await db.disconnectGDrive();
      return sendJson(200, { success: true, message: 'Google Drive disconnected' });
    }

    if (pathname === '/api/drive/auth/test' && req.method === 'GET') {
      const accessToken = await driveStreamer.getValidAccessToken(db);
      if (!accessToken) {
        return sendJson(400, { error: 'Google Drive is not authenticated or token expired.' });
      }
      try {
        const about = await driveStreamer.testDriveConnection(accessToken);
        return sendJson(200, { success: true, user: about.user, storageQuota: about.storageQuota });
      } catch (err) {
        return sendJson(500, { error: err.message });
      }
    }

    if (pathname === '/api/drive/stream' && req.method === 'GET') {
      const fileId = query.id || driveStreamer.extractDriveFileId(query.url || '');
      if (!fileId) {
        return sendJson(400, { error: 'Google Drive file id or valid drive url is required (?id=... or ?url=...)' });
      }
      return driveStreamer.streamDriveFile(fileId, req, res, db);
    }

    if (pathname === '/api/drive/lyrics' && req.method === 'GET') {
      const itemId = (query.itemId || '').trim();
      const trackUrl = (query.trackUrl || '').trim();
      let lyricsFileId = (query.id || driveStreamer.extractDriveFileId(query.url || '') || '').trim();
      let item = null;

      if (itemId) {
        item = await db.getCollectionItemById(itemId);
      } else if (trackUrl) {
        item = await db.getCollectionItemByTrackRef(trackUrl);
      }

      if (item && !lyricsFileId && item.lyricsFileId) {
        lyricsFileId = item.lyricsFileId;
      }

      let rawText = (item && item.lyricsText) ? String(item.lyricsText).trim() : '';
      const cacheKey = item ? `item:${item.id}:${lyricsFileId}` : `file:${lyricsFileId}`;

      if (!rawText && !lyricsFileId) {
        return sendJson(200, {
          hasLyrics: false,
          isSynced: false,
          format: 'none',
          raw: '',
          lines: [],
          title: item?.title || '',
          artist: item?.artist || ''
        });
      }

      if (!rawText && lyricsFileId) {
        const cached = getCachedMediaVariant(`lrc:${cacheKey}`);
        if (cached && cached.raw) {
          rawText = cached.raw;
        } else {
          try {
            rawText = await driveStreamer.fetchDriveTextFile(lyricsFileId, db);
            setCachedMediaVariant(`lrc:${cacheKey}`, { raw: rawText });
          } catch (lrcErr) {
            return sendJson(200, {
              hasLyrics: false,
              isSynced: false,
              format: 'none',
              raw: '',
              lines: [],
              error: lrcErr.message,
              title: item?.title || '',
              artist: item?.artist || ''
            });
          }
        }
      }

      if (query.format === 'raw') {
        res.writeHead(200, {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'public, max-age=300',
          'Access-Control-Allow-Origin': '*'
        });
        return res.end(rawText);
      }

      const parsed = driveStreamer.parseLrcContent(rawText);
      return sendJson(200, {
        hasLyrics: parsed.lines.length > 0 || rawText.length > 0,
        isSynced: parsed.isSynced,
        format: parsed.format,
        raw: parsed.raw,
        lines: parsed.lines,
        title: item?.title || '',
        artist: item?.artist || ''
      });
    }

    // ==========================================
    // 10. COLLECTIONS & M3U PLAYLISTS
    // ==========================================
    async function serveCollectionM3uOrWeb(idOrSlug, rawRoutePath) {
      await autoSyncCollectionIfDue(idOrSlug);
      const accept = (req.headers['accept'] || '').toLowerCase();
      const isBrowser = accept.includes('text/html') && query.format !== 'raw';

      if (isBrowser) {
        const adminUser = checkAuth();
        if (!adminUser) {
          res.writeHead(401, {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-store'
          });
          return res.end(renderM3uAccessDeniedPage());
        }
        const col = await db.getCollectionByIdOrSlug(idOrSlug, true);
        if (col) {
          let resolvedCover = (col.coverUrl || '').trim();
          if (!resolvedCover && Array.isArray(col.items)) {
            const withCover = col.items.find(it => (it.coverUrl || '').trim());
            if (withCover) resolvedCover = withCover.coverUrl.trim();
          }
          if (!resolvedCover) {
            try {
              const stations = await db.getAllStations();
              const slugLower = (col.slug || '').toLowerCase();
              const idLower = (col.id || '').toLowerCase();
              const nameLower = (col.name || '').toLowerCase().trim();
              const matchedStation = stations.find(s => {
                const su = (s.streamUrl || '').toLowerCase();
                return (slugLower && su.includes(slugLower)) ||
                  (idLower && su.includes(idLower)) ||
                  (nameLower && (s.name || '').toLowerCase().trim() === nameLower);
              });
              if (matchedStation && matchedStation.logoUrl) {
                resolvedCover = matchedStation.logoUrl.trim();
              }
            } catch (_) {}
          }
          col.coverUrl = sanitizeMediaUrl(resolvedCover) || `${getBaseUrl()}/assets/logo.png`;
          const rawUrl = `${getBaseUrl()}${rawRoutePath}?format=raw`;
          const html = renderM3uWebPlayer(col, getBaseUrl(), rawUrl);
          res.writeHead(200, {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'no-cache, must-revalidate',
            'Access-Control-Allow-Origin': '*'
          });
          return res.end(html);
        }
      }

      const m3uContent = await db.generateCollectionM3U(idOrSlug, getBaseUrl());
      if (!m3uContent) return sendJson(404, { error: 'Collection not found' });
      res.writeHead(200, {
        'Content-Type': 'audio/x-mpegurl; charset=utf-8',
        'Content-Disposition': `inline; filename="${idOrSlug}.m3u"`,
        'Cache-Control': 'no-cache, must-revalidate',
        'Access-Control-Allow-Origin': '*'
      });
      return res.end(m3uContent);
    }

    // Direct short M3U URL: /api/m3u/:slug.m3u
    const shortM3uMatch = pathname.match(/^\/api\/m3u\/([a-zA-Z0-9_\-]+)\.m3u$/);
    if (shortM3uMatch && req.method === 'GET') {
      return serveCollectionM3uOrWeb(shortM3uMatch[1], `/api/m3u/${shortM3uMatch[1]}.m3u`);
    }

    // Collection M3U URL: /api/collections/:idOrSlug/playlist.m3u
    const colM3uMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/playlist\.m3u$/);
    if (colM3uMatch && req.method === 'GET') {
      return serveCollectionM3uOrWeb(colM3uMatch[1], `/api/collections/${colM3uMatch[1]}/playlist.m3u`);
    }

    // List all collections
    if (pathname === '/api/collections' && req.method === 'GET') {
      const withItems = query.items === 'true' || query.items === '1';
      const collections = await db.getAllCollections(withItems);
      const hostUrl = getBaseUrl();
      const enriched = collections.map(c => ({
        ...c,
        coverUrl: sanitizeMediaUrl(c.coverUrl),
        m3uUrl: `${hostUrl}/api/collections/${c.id}/playlist.m3u`,
        shortM3uUrl: `${hostUrl}/api/m3u/${c.slug}.m3u`
      }));
      return sendJson(200, { total: enriched.length, collections: enriched });
    }

    // Reorder collections
    if (pathname === '/api/collections/reorder' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const orderedIds = Array.isArray(body) ? body : (body.orderedIds || body.ids || []);
      if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
        return sendJson(400, { error: 'orderedIds array is required' });
      }
      await db.reorderCollections(orderedIds);
      broadcastRealtime('collections_updated', { action: 'reorder', orderedIds });
      return sendJson(200, { success: true, message: 'Collections reordered successfully' });
    }

    // Create collection
    if (pathname === '/api/collections' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      if (!body.name) {
        return sendJson(400, { error: 'Collection name is required' });
      }
      const created = await db.addCollection(body);
      broadcastRealtime('collections_updated', { action: 'add', collection: created });
      return sendJson(201, { success: true, collection: created });
    }

    // Import entire Google Drive Folder or M3U Playlist into a collection
    if (pathname === '/api/collections/import-url' && req.method === 'POST') {
      if (!requireAuth()) return;
      const body = await readBody();
      const rawUrl = (body.url || '').trim();
      if (!rawUrl) return sendJson(400, { error: 'URL is required' });

      let parsedTracks = [];
      let detectedName = '';
      let driveFolderId = '';

      if (driveStreamer.isDriveFolderUrl(rawUrl)) {
        driveFolderId = driveStreamer.extractDriveFolderId(rawUrl);
        if (!driveFolderId) return sendJson(400, { error: 'Could not extract Google Drive folder ID from link' });
        try {
          const folderRes = await driveStreamer.listDriveFolderContents(driveFolderId, db);
          parsedTracks = folderRes.items || [];
          detectedName = folderRes.folderName || 'Google Drive Playlist';
          await enrichTracksWithAudioTags(parsedTracks, detectedName);
        } catch (err) {
          return sendJson(400, { error: err.message });
        }
      } else if (rawUrl.endsWith('.m3u') || rawUrl.endsWith('.m3u8') || rawUrl.includes('m3u')) {
        try {
          const m3uRes = await driveStreamer.parseM3uUrl(rawUrl);
          parsedTracks = m3uRes.items || [];
          detectedName = m3uRes.playlistName || 'Imported Playlist';
        } catch (err) {
          return sendJson(400, { error: `Failed to parse M3U playlist: ${err.message}` });
        }
      } else {
        return sendJson(400, { error: 'Please enter a valid Google Drive folder link (e.g. drive.google.com/drive/folders/...) or an M3U playlist URL' });
      }

      if (parsedTracks.length === 0) {
        return sendJson(400, { error: 'No audio tracks found in this folder/playlist' });
      }

      // If adding to existing collection:
      let targetCollectionId = body.collectionId;
      let targetCollection = null;

      if (targetCollectionId) {
        targetCollection = await db.getCollectionByIdOrSlug(targetCollectionId, false);
        if (!targetCollection) return sendJson(404, { error: 'Collection not found' });
      } else {
        // Create new collection
        const colName = (body.name || detectedName || 'Imported Playlist').trim();
        targetCollection = await db.addCollection({
          name: colName,
          slug: body.slug || '',
          genre: body.genre || 'Tamil',
          description: body.description || `Imported ${parsedTracks.length} tracks from ${detectedName}`,
          coverUrl: body.coverUrl || '',
          sourceUrl: rawUrl,
          driveFolderId,
          autoSync: true,
          isActive: true
        });
        targetCollectionId = targetCollection.id;
      }

      // Sync tracks cleanly without inserting duplicates
      const syncResult = await db.syncCollectionTracks(targetCollectionId, parsedTracks, {
        sourceUrl: rawUrl,
        driveFolderId: driveFolderId || targetCollection.driveFolderId || ''
      });

      const insertedItems = syncResult?.addedItems || [];
      broadcastRealtime('collections_updated', {
        action: 'import_tracks',
        collectionId: targetCollectionId,
        count: insertedItems.length
      });
      return sendJson(200, {
        success: true,
        collection: syncResult?.collection || targetCollection,
        collectionId: targetCollectionId,
        count: insertedItems.length,
        skipped: syncResult?.skipped || 0,
        totalTracks: syncResult?.totalTracks || insertedItems.length,
        items: insertedItems
      });
    }

    // Poll background Drive sync status: GET /api/collections/:id/sync-status
    const colSyncStatusMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/sync-status$/);
    if (colSyncStatusMatch && req.method === 'GET') {
      if (!requireAuth()) return;
      const colId = colSyncStatusMatch[1];
      const job = driveSyncJobs.get(colId);
      if (!job) {
        return sendJson(200, { status: 'idle', collectionId: colId });
      }
      return sendJson(200, job);
    }

    // Sync Google Drive folder for an existing collection: POST /api/collections/:id/sync
    const colSyncMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/sync$/);
    if (colSyncMatch && req.method === 'POST') {
      if (!requireAuth()) return;
      const colId = colSyncMatch[1];
      const body = await readBody();
      const folderUrl = (body.url || '').trim();
      const removeMissing = Boolean(body.removeMissing);
      const isAsync = query.async === '1' || body.async === true;

      const formatSyncResponse = (result) => {
        const hostUrl = getBaseUrl();
        if (result.collection) {
          result.collection.coverUrl = sanitizeMediaUrl(result.collection.coverUrl);
          result.collection.m3uUrl = `${hostUrl}/api/collections/${result.collection.id}/playlist.m3u`;
          result.collection.shortM3uUrl = `${hostUrl}/api/m3u/${result.collection.slug}.m3u`;
        }
        return {
          success: true,
          added: result.added,
          skipped: result.skipped,
          removed: result.removed,
          lyricsUpdated: result.lyricsUpdated || 0,
          totalTracks: result.totalTracks,
          driveFolderId: result.driveFolderId,
          sourceUrl: result.sourceUrl,
          collection: result.collection
        };
      };

      if (isAsync) {
        const existingJob = driveSyncJobs.get(colId);
        if (existingJob && existingJob.status === 'running') {
          return sendJson(202, { accepted: true, status: 'running', collectionId: colId });
        }
        driveSyncJobs.set(colId, {
          status: 'running',
          collectionId: colId,
          startedAt: Date.now()
        });
        syncCollectionFromDrive(colId, { folderUrl, removeMissing })
          .then(result => {
            if (!result) {
              driveSyncJobs.set(colId, {
                status: 'failed',
                collectionId: colId,
                error: 'Collection not found'
              });
              return;
            }
            driveSyncJobs.set(colId, {
              status: 'completed',
              collectionId: colId,
              finishedAt: Date.now(),
              ...formatSyncResponse(result)
            });
          })
          .catch(err => {
            driveSyncJobs.set(colId, {
              status: 'failed',
              collectionId: colId,
              finishedAt: Date.now(),
              error: err.message || 'Sync failed'
            });
          });
        return sendJson(202, { accepted: true, status: 'running', collectionId: colId });
      }

      try {
        const result = await syncCollectionFromDrive(colId, {
          folderUrl,
          removeMissing
        });
        if (!result) return sendJson(404, { error: 'Collection not found' });
        return sendJson(200, formatSyncResponse(result));
      } catch (err) {
        return sendJson(400, { error: err.message });
      }
    }

    // Collection item reorder: /api/collections/:id/items/reorder
    const itemReorderMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/items\/reorder$/);
    if (itemReorderMatch && req.method === 'POST') {
      if (!requireAuth()) return;
      const colId = itemReorderMatch[1];
      const body = await readBody();
      const orderedIds = Array.isArray(body) ? body : (body.orderedIds || body.ids || []);
      if (!Array.isArray(orderedIds) || orderedIds.length === 0) {
        return sendJson(400, { error: 'orderedIds array is required' });
      }
      await db.reorderCollectionItems(colId, orderedIds);
      broadcastRealtime('collections_updated', { action: 'items_reorder', collectionId: colId });
      return sendJson(200, { success: true, message: 'Collection items reordered' });
    }

    // Add item to collection: /api/collections/:id/items
    const colItemsMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/items$/);
    if (colItemsMatch && req.method === 'POST') {
      if (!requireAuth()) return;
      const colId = colItemsMatch[1];
      const body = await readBody();
      const rawUrl = (body.url || body.streamUrl || body.originalUrl || '').trim();

      // If user pasted a folder link in single track box, automatically sync all folder tracks!
      if (driveStreamer.isDriveFolderUrl(rawUrl)) {
        const folderId = driveStreamer.extractDriveFolderId(rawUrl);
        if (!folderId) return sendJson(400, { error: 'Invalid Google Drive folder URL' });
        try {
          const folderRes = await driveStreamer.listDriveFolderContents(folderId, db);
          const syncRes = await db.syncCollectionTracks(colId, folderRes.items || [], {
            sourceUrl: rawUrl,
            driveFolderId: folderId
          });
          const inserted = syncRes?.addedItems || [];
          broadcastRealtime('collections_updated', { action: 'import_tracks', collectionId: colId, count: inserted.length });
          return sendJson(201, {
            success: true,
            count: inserted.length,
            skipped: syncRes?.skipped || 0,
            lyricsUpdated: syncRes?.lyricsUpdated || 0,
            items: inserted,
            message: `Synced ${inserted.length} new tracks from Google Drive folder`
          });
        } catch (err) {
          return sendJson(400, { error: err.message });
        }
      }

      const item = await db.addCollectionItem(colId, body);
      broadcastRealtime('collections_updated', { action: 'item_add', collectionId: colId, item });
      return sendJson(201, { success: true, item });
    }

    // Update item: /api/collections/:id/items/:itemId
    const colItemDetailMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/items\/([a-zA-Z0-9_\-]+)$/);
    if (colItemDetailMatch && req.method === 'PUT') {
      if (!requireAuth()) return;
      const colId = colItemDetailMatch[1];
      const itemId = colItemDetailMatch[2];
      const body = await readBody();
      const updated = await db.updateCollectionItem(colId, itemId, body);
      if (!updated) return sendJson(404, { error: 'Item not found' });
      for (const k of MEDIA_RESPONSE_CACHE.keys()) {
        if (k.startsWith(`lrc:item:${itemId}:`)) MEDIA_RESPONSE_CACHE.delete(k);
      }
      broadcastRealtime('collections_updated', { action: 'item_update', collectionId: colId, item: updated });
      return sendJson(200, { success: true, item: updated });
    }

    // Delete item: /api/collections/:id/items/:itemId
    if (colItemDetailMatch && req.method === 'DELETE') {
      if (!requireAuth()) return;
      const colId = colItemDetailMatch[1];
      const itemId = colItemDetailMatch[2];
      const ok = await db.deleteCollectionItem(colId, itemId);
      if (!ok) return sendJson(404, { error: 'Item not found' });
      broadcastRealtime('collections_updated', { action: 'item_delete', collectionId: colId, itemId });
      return sendJson(200, { success: true, message: 'Item deleted' });
    }

    // Get single collection
    const colMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)$/);
    if (colMatch && req.method === 'GET') {
      const col = await db.getCollectionByIdOrSlug(colMatch[1], true);
      if (!col) return sendJson(404, { error: 'Collection not found' });
      const hostUrl = getBaseUrl();
      col.coverUrl = sanitizeMediaUrl(col.coverUrl);
      col.m3uUrl = `${hostUrl}/api/collections/${col.id}/playlist.m3u`;
      col.shortM3uUrl = `${hostUrl}/api/m3u/${col.slug}.m3u`;
      return sendJson(200, col);
    }

    // Update collection
    if (colMatch && req.method === 'PUT') {
      if (!requireAuth()) return;
      const body = await readBody();
      const updated = await db.updateCollection(colMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Collection not found' });
      broadcastRealtime('collections_updated', { action: 'update', collection: updated });
      return sendJson(200, { success: true, collection: updated });
    }

    // Delete collection
    if (colMatch && req.method === 'DELETE') {
      if (!requireAuth()) return;
      const ok = await db.deleteCollection(colMatch[1]);
      if (!ok) return sendJson(404, { error: 'Collection not found' });
      broadcastRealtime('collections_updated', { action: 'delete', id: colMatch[1] });
      return sendJson(200, { success: true, message: 'Collection deleted' });
    }

    // ==========================================
    // 11. STATIC WEB DASHBOARD SERVING
    // ==========================================
    let filePath = path.join(PUBLIC_DIR, pathname === '/' ? 'index.html' : pathname);
    if (!filePath.startsWith(PUBLIC_DIR)) {
      res.writeHead(403);
      return res.end('Access denied');
    }

    fs.stat(filePath, (err, stats) => {
      if (err || !stats.isFile()) {
        filePath = path.join(PUBLIC_DIR, 'index.html');
      }
      const contentType = MIME_TYPES[path.extname(filePath).toLowerCase()] || 'application/octet-stream';
      fs.readFile(filePath, (readErr, content) => {
        if (readErr) {
          res.writeHead(404);
          return res.end('Not Found');
        }
        res.writeHead(200, { 'Content-Type': contentType });
        res.end(content);
      });
    });

  } catch (err) {
    console.error('Request handling error:', err);
    sendJson(500, { error: err.message || 'Internal server error' });
  }
});

if (require.main === module) {
  server.listen(PORT, '0.0.0.0', () => {
    console.log(`=======================================================`);
    console.log(`🚀 Isai Paravai FM - MySQL Powered Web Backend Running`);
    console.log(`📡 URL: http://localhost:${PORT}`);
    console.log(`📊 Reseller & Control Dashboard: http://localhost:${PORT}/`);
    console.log(`🗄️ Database: MySQL 8.0 [isai_paravai_radio]`);
    console.log(`=======================================================`);
  });
}

module.exports = server;
