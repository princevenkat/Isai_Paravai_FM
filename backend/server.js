const http = require('http');
const fs = require('fs');
const path = require('path');
const db = require('./db');
const driveStreamer = require('./drive_streamer');

const PORT = process.env.PORT || 3000;
const PUBLIC_DIR = path.join(__dirname, 'public');
const UPLOADS_DIR = path.join(PUBLIC_DIR, 'uploads');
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

  function sanitizeMediaUrl(mediaUrl) {
    if (!mediaUrl || typeof mediaUrl !== 'string') return mediaUrl;
    if (mediaUrl.includes('.private.blob.vercel-storage.com')) {
      const host = req.headers.host || `localhost:${PORT}`;
      const protocol = req.headers['x-forwarded-proto'] || 'https';
      return `${protocol}://${host}/api/media/blob?url=${encodeURIComponent(mediaUrl)}`;
    }
    return mediaUrl;
  }

  function getBaseUrl() {
    const host = req.headers.host || `localhost:${PORT}`;
    const protocol = req.headers['x-forwarded-proto'] || (req.connection?.encrypted ? 'https' : 'http');
    return `${protocol}://${host}`;
  }

  function checkAuth() {
    const authHeader = req.headers['authorization'] || req.headers['x-admin-token'] || '';
    let token = '';
    if (authHeader.startsWith('Bearer ')) {
      token = authHeader.substring(7).trim();
    } else {
      token = authHeader.trim();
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
      return sendJson(200, resLogin);
    }

    if (pathname === '/api/auth/verify' && req.method === 'GET') {
      const user = checkAuth();
      if (!user) {
        return sendJson(401, { authenticated: false });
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
      return sendJson(200, { success: true, message: 'Password updated successfully' });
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
      return sendJson(200, {
        branding: branding || {},
        theme: theme || {},
        categories: sanitizedCategories || [],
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
      const stations = await db.getAllStations(query);

      pruneActiveListeners();
      const activeMap = {};
      for (const session of activeListeners.values()) {
        activeMap[session.stationId] = (activeMap[session.stationId] || 0) + 1;
      }

      const enhanced = stations.map(st => ({
        ...st,
        logoUrl: sanitizeMediaUrl(st.logoUrl),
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
      return sendJson(200, station);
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
      return sendJson(200, { total: categories.length, categories });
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
      return sendJson(200, cat);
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
    // 7. FILE UPLOAD (FOR LOGO, LAUNCHER, STATIONS & CATEGORIES)
    // ==========================================
    if (pathname === '/api/media/blob' && req.method === 'GET') {
      const blobUrl = query.url;
      if (!blobUrl) return sendJson(400, { error: 'url parameter required' });

      try {
        const { get } = require('@vercel/blob');
        const result = await get(blobUrl, { access: 'private' });
        if (!result) return sendJson(404, { error: 'Image not found in blob store' });

        const contentType = result.blob?.contentType || 'image/png';
        res.writeHead(200, {
          'Content-Type': contentType,
          'Cache-Control': 'public, max-age=31536000, immutable',
          'Access-Control-Allow-Origin': '*'
        });

        const { Readable } = require('stream');
        if (result.stream && typeof Readable.fromWeb === 'function') {
          Readable.fromWeb(result.stream).pipe(res);
        } else {
          res.end();
        }
        return;
      } catch (err) {
        console.error('Blob proxy fetch error:', err.message);
        return sendJson(500, { error: err.message });
      }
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

      const ext = path.extname(body.filename) || '.png';
      const cleanBase = path.basename(body.filename, ext).replace(/[^a-zA-Z0-9_\-]/g, '_');
      const safeFilename = `${Date.now()}_${cleanBase}${ext}`;
      const buffer = Buffer.from(base64Data, 'base64');

      // 1. Vercel Blob Storage Integration
      // When BLOB_READ_WRITE_TOKEN is set (in Vercel Dashboard > Storage > Blob),
      // files are uploaded directly to Vercel's global CDN.
      if (process.env.BLOB_READ_WRITE_TOKEN) {
        try {
          const { put } = require('@vercel/blob');
          const contentType = MIME_TYPES[ext.toLowerCase()] || 'image/png';
          let blob;
          try {
            blob = await put(`uploads/${safeFilename}`, buffer, {
              access: 'public',
              contentType,
              addRandomSuffix: false
            });
          } catch (pubErr) {
            // Support stores created with Private access mode
            blob = await put(`uploads/${safeFilename}`, buffer, {
              access: 'private',
              contentType,
              addRandomSuffix: false
            });
          }

          let fileUrl = blob.url || blob.downloadUrl;

          // If store is Private, convert to public proxy URL so <img> and mobile app load it directly
          if (fileUrl && fileUrl.includes('.private.blob.vercel-storage.com')) {
            const host = req.headers.host || `localhost:${PORT}`;
            const protocol = req.headers['x-forwarded-proto'] || 'https';
            fileUrl = `${protocol}://${host}/api/media/blob?url=${encodeURIComponent(fileUrl)}`;
          }

          return sendJson(200, {
            success: true,
            filename: safeFilename,
            url: fileUrl,
            fullUrl: fileUrl,
            storage: 'vercel-blob'
          });
        } catch (blobErr) {
          console.error('Vercel Blob upload failed:', blobErr.message);
          return sendJson(500, { error: `Vercel Blob storage error: ${blobErr.message}` });
        }
      }

      // 2. Serverless Detection (Vercel / AWS Lambda)
      // On Vercel, the filesystem (/var/task) is strictly read-only.
      // If BLOB_READ_WRITE_TOKEN is missing, return a clear, actionable guide.
      const isServerless = Boolean(process.env.VERCEL || process.env.AWS_LAMBDA_FUNCTION_NAME || process.env.NOW_REGION);
      if (isServerless) {
        return sendJson(400, {
          error: 'Vercel Blob Storage is not enabled. In Vercel Dashboard, go to Storage -> Create Store -> Blob, link it to your project, then redeploy. Alternatively, paste an image URL directly into the field.'
        });
      }

      // 3. Local Filesystem Storage (Development fallback)
      try {
        const filePath = path.join(UPLOADS_DIR, safeFilename);
        fs.writeFileSync(filePath, buffer);

        const relativeUrl = `/uploads/${safeFilename}`;
        const host = req.headers.host || `localhost:${PORT}`;
        const protocol = req.headers['x-forwarded-proto'] || 'http';
        const fullUrl = `${protocol}://${host}${relativeUrl}`;

        return sendJson(200, {
          success: true,
          filename: safeFilename,
          url: relativeUrl,
          fullUrl: fullUrl,
          storage: 'local'
        });
      } catch (fsErr) {
        return sendJson(500, {
          error: `Storage write failed: ${fsErr.message}. If deploying to cloud, enable Vercel Blob Storage.`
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
        lastHeartbeat: Date.now()
      });
      return sendJson(200, { success: true, activeListeners: activeListeners.size });
    }

    if (pathname === '/api/analytics/summary' && req.method === 'GET') {
      pruneActiveListeners();
      const summary = await db.getAnalyticsSummary(activeListeners.size);
      return sendJson(200, summary || {});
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

    // ==========================================
    // 10. COLLECTIONS & M3U PLAYLISTS
    // ==========================================
    // Direct short M3U URL: /api/m3u/:slug.m3u
    const shortM3uMatch = pathname.match(/^\/api\/m3u\/([a-zA-Z0-9_\-]+)\.m3u$/);
    if (shortM3uMatch && req.method === 'GET') {
      const slug = shortM3uMatch[1];
      const m3uContent = await db.generateCollectionM3U(slug, getBaseUrl());
      if (!m3uContent) return sendJson(404, { error: 'Collection not found' });
      res.writeHead(200, {
        'Content-Type': 'audio/x-mpegurl; charset=utf-8',
        'Content-Disposition': `inline; filename="${slug}.m3u"`,
        'Cache-Control': 'no-cache, must-revalidate',
        'Access-Control-Allow-Origin': '*'
      });
      return res.end(m3uContent);
    }

    // Collection M3U URL: /api/collections/:idOrSlug/playlist.m3u
    const colM3uMatch = pathname.match(/^\/api\/collections\/([a-zA-Z0-9_\-]+)\/playlist\.m3u$/);
    if (colM3uMatch && req.method === 'GET') {
      const idOrSlug = colM3uMatch[1];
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

    // List all collections
    if (pathname === '/api/collections' && req.method === 'GET') {
      const withItems = query.items === 'true' || query.items === '1';
      const collections = await db.getAllCollections(withItems);
      const hostUrl = getBaseUrl();
      const enriched = collections.map(c => ({
        ...c,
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

      if (driveStreamer.isDriveFolderUrl(rawUrl)) {
        const folderId = driveStreamer.extractDriveFolderId(rawUrl);
        if (!folderId) return sendJson(400, { error: 'Could not extract Google Drive folder ID from link' });
        try {
          const folderRes = await driveStreamer.listDriveFolderContents(folderId, db);
          parsedTracks = folderRes.items || [];
          detectedName = folderRes.folderName || 'Google Drive Playlist';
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
          isActive: true
        });
        targetCollectionId = targetCollection.id;
      }

      // Insert all tracks into the collection
      const insertedItems = [];
      for (const track of parsedTracks) {
        const it = await db.addCollectionItem(targetCollectionId, {
          title: track.title,
          artist: track.artist || '',
          originalUrl: track.originalUrl,
          streamUrl: track.streamUrl,
          coverUrl: track.coverUrl || '',
          durationSeconds: track.durationSeconds || 0
        });
        if (it) insertedItems.push(it);
      }

      broadcastRealtime('collections_updated', { action: 'import_tracks', collectionId: targetCollectionId, count: insertedItems.length });
      return sendJson(200, {
        success: true,
        collection: targetCollection,
        collectionId: targetCollectionId,
        count: insertedItems.length,
        items: insertedItems
      });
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

      // If user pasted a folder link in single track box, automatically import all folder tracks!
      if (driveStreamer.isDriveFolderUrl(rawUrl)) {
        const folderId = driveStreamer.extractDriveFolderId(rawUrl);
        if (!folderId) return sendJson(400, { error: 'Invalid Google Drive folder URL' });
        try {
          const folderRes = await driveStreamer.listDriveFolderContents(folderId, db);
          const inserted = [];
          for (const track of (folderRes.items || [])) {
            const it = await db.addCollectionItem(colId, track);
            if (it) inserted.push(it);
          }
          broadcastRealtime('collections_updated', { action: 'import_tracks', collectionId: colId, count: inserted.length });
          return sendJson(201, { success: true, count: inserted.length, items: inserted, message: `Imported ${inserted.length} tracks from Google Drive folder` });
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
