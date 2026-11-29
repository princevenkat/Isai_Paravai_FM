const http = require('http');
const fs = require('fs');
const path = require('path');
const db = require('./db');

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
      const body = await readBody();
      if (!body.name || !body.streamUrl) {
        return sendJson(400, { error: 'Name and streamUrl are required' });
      }
      const created = await db.addStation(body);
      broadcastRealtime('stations_updated', { action: 'add', station: created });
      return sendJson(201, { success: true, station: created });
    }

    if (stationMatch && req.method === 'PUT') {
      const body = await readBody();
      const updated = await db.updateStation(stationMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Station not found' });
      broadcastRealtime('stations_updated', { action: 'update', station: updated });
      return sendJson(200, { success: true, station: updated });
    }

    if (stationMatch && req.method === 'DELETE') {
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
      const body = await readBody();
      if (!body.nameEn && !body.name) {
        return sendJson(400, { error: 'Category name is required' });
      }
      const created = await db.addCategory(body);
      broadcastRealtime('categories_updated', { action: 'add', category: created });
      return sendJson(201, { success: true, category: created });
    }

    if (catMatch && req.method === 'PUT') {
      const body = await readBody();
      const updated = await db.updateCategory(catMatch[1], body);
      if (!updated) return sendJson(404, { error: 'Category not found' });
      broadcastRealtime('categories_updated', { action: 'update', category: updated });
      return sendJson(200, { success: true, category: updated });
    }

    if (catMatch && req.method === 'DELETE') {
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
    // 7. STATIC WEB DASHBOARD SERVING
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
