const https = require('https');
const http = require('http');
const path = require('path');
const { URL } = require('url');

/**
 * Extracts Google Drive File ID from various link formats
 */
function extractDriveFileId(input) {
  if (!input || typeof input !== 'string') return null;
  const trimmed = input.trim();
  if (/^[a-zA-Z0-9_\-]{25,45}$/.test(trimmed)) {
    return trimmed;
  }
  const match = trimmed.match(/\/d\/([a-zA-Z0-9_\-]+)/) ||
                trimmed.match(/[?&]id=([a-zA-Z0-9_\-]+)/);
  return match ? match[1] : null;
}

/**
 * Generates Google OAuth2 Authorization URL
 */
function generateOAuthUrl(redirectUri, clientId) {
  const scope = encodeURIComponent('https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/userinfo.email');
  const encodedRedirect = encodeURIComponent(redirectUri);
  return `https://accounts.google.com/o/oauth2/v2/auth?client_id=${encodeURIComponent(clientId)}&redirect_uri=${encodedRedirect}&response_type=code&scope=${scope}&access_type=offline&prompt=consent`;
}

/**
 * HTTPS helper to make POST request with form data
 */
function postForm(urlStr, data) {
  return new Promise((resolve, reject) => {
    const postData = new URLSearchParams(data).toString();
    const url = new URL(urlStr);
    const options = {
      hostname: url.hostname,
      port: 443,
      path: url.pathname + url.search,
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Content-Length': Buffer.byteLength(postData),
        'User-Agent': 'Isai-Paravai-Backend/1.0'
      }
    };

    const req = https.request(options, (res) => {
      let body = '';
      res.on('data', chunk => { body += chunk; });
      res.on('end', () => {
        try {
          const parsed = JSON.parse(body);
          if (res.statusCode >= 200 && res.statusCode < 300) {
            resolve(parsed);
          } else {
            reject(new Error(parsed.error_description || parsed.error || `HTTP ${res.statusCode}: ${body}`));
          }
        } catch (e) {
          reject(new Error(`Failed to parse response: ${body}`));
        }
      });
    });

    req.on('error', reject);
    req.write(postData);
    req.end();
  });
}

/**
 * HTTPS helper to make GET request with headers
 */
function getJson(urlStr, headers = {}) {
  return new Promise((resolve, reject) => {
    const url = new URL(urlStr);
    const options = {
      hostname: url.hostname,
      port: 443,
      path: url.pathname + url.search,
      method: 'GET',
      headers: {
        'User-Agent': 'Isai-Paravai-Backend/1.0',
        ...headers
      }
    };

    https.get(options, (res) => {
      let body = '';
      res.on('data', chunk => { body += chunk; });
      res.on('end', () => {
        try {
          const parsed = JSON.parse(body);
          if (res.statusCode >= 200 && res.statusCode < 300) {
            resolve(parsed);
          } else {
            reject(new Error(parsed.error?.message || parsed.error || `HTTP ${res.statusCode}`));
          }
        } catch (e) {
          reject(new Error(`Failed to parse response: ${body}`));
        }
      });
    }).on('error', reject);
  });
}

/**
 * Exchanges authorization code for access and refresh tokens
 */
async function exchangeCodeForTokens(code, redirectUri, clientId, clientSecret) {
  const tokenData = await postForm('https://oauth2.googleapis.com/token', {
    code,
    client_id: clientId,
    client_secret: clientSecret,
    redirect_uri: redirectUri,
    grant_type: 'authorization_code'
  });
  return tokenData;
}

/**
 * Refreshes access token using refresh token
 */
async function refreshAccessToken(refreshToken, clientId, clientSecret) {
  const tokenData = await postForm('https://oauth2.googleapis.com/token', {
    client_id: clientId,
    client_secret: clientSecret,
    refresh_token: refreshToken,
    grant_type: 'refresh_token'
  });
  return tokenData;
}

/**
 * Retrieves connected Google account email
 */
async function getAccountEmail(accessToken) {
  try {
    const userInfo = await getJson('https://www.googleapis.com/oauth2/v2/userinfo', {
      'Authorization': `Bearer ${accessToken}`
    });
    return userInfo.email || '';
  } catch (_) {
    return '';
  }
}

/**
 * Tests connection to Google Drive API
 */
async function testDriveConnection(accessToken) {
  const about = await getJson('https://www.googleapis.com/drive/v3/about?fields=user,storageQuota', {
    'Authorization': `Bearer ${accessToken}`
  });
  return about;
}

/**
 * Gets a guaranteed valid access token, auto-refreshing if expired
 */
async function getValidAccessToken(db) {
  if (!db || typeof db.getGDriveRawTokens !== 'function') return null;
  try {
    const auth = await db.getGDriveRawTokens();
    if (!auth || !auth.isConnected) return null;

    // Check if token is still valid (with 60-second buffer)
    if (auth.accessToken && auth.tokenExpiry && auth.tokenExpiry > (Date.now() + 60000)) {
      return auth.accessToken;
    }

    // Attempt refresh if refresh_token is available
    if (auth.refreshToken && auth.clientId && auth.clientSecret) {
      const refreshed = await refreshAccessToken(auth.refreshToken, auth.clientId, auth.clientSecret);
      if (refreshed && refreshed.access_token) {
        const newExpiry = Date.now() + ((refreshed.expires_in || 3600) * 1000);
        await db.updateGDriveAccessToken(refreshed.access_token, newExpiry);
        return refreshed.access_token;
      }
    }
    return auth.accessToken || null;
  } catch (err) {
    console.error('getValidAccessToken error:', err.message);
    return null;
  }
}

/**
 * Streams audio from Google Drive to HTTP response:
 * - Uses authenticated Google Drive API (if connected)
 * - Supports Range requests for instant seeking in VLC, mobile, and web
 * - Falls back to high-resilience public streaming if OAuth is unconfigured
 */
async function streamDriveFile(fileId, req, res, db) {
  // 1. Try Authenticated Google Drive API first if available
  let accessToken = null;
  if (db) {
    try {
      accessToken = await getValidAccessToken(db);
    } catch (_) {}
  }

  if (accessToken) {
    return streamViaDriveApi(fileId, accessToken, req, res, () => {
      // Fallback to public streamer if Drive API returns error (e.g. 403 / 404)
      const initialUrl = `https://drive.google.com/uc?export=download&id=${fileId}`;
      fetchWithRedirects(initialUrl, req, res, 0);
    });
  }

  // 2. Fallback to resilient public download streamer
  const initialUrl = `https://drive.google.com/uc?export=download&id=${fileId}`;
  fetchWithRedirects(initialUrl, req, res, 0);
}

/**
 * Streams directly using Google Drive v3 media API with Bearer token
 */
function streamViaDriveApi(fileId, accessToken, req, res, onFallback) {
  const apiUrl = `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media`;
  const headers = {
    'Authorization': `Bearer ${accessToken}`,
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/120.0.0.0 Safari/537.36',
    'Accept': '*/*'
  };

  if (req.headers.range) {
    headers['Range'] = req.headers.range;
  }

  const apiReq = https.get(apiUrl, { headers }, (gRes) => {
    // If unauthorized or not found in authenticated account, fallback
    if (gRes.statusCode === 401 || gRes.statusCode === 403 || gRes.statusCode === 404) {
      if (onFallback) return onFallback();
    }

    const contentType = gRes.headers['content-type'] || 'audio/mpeg';
    const responseHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'Range, Content-Type, Accept',
      'Access-Control-Expose-Headers': 'Content-Range, Content-Length, Accept-Ranges',
      'Accept-Ranges': 'bytes',
      'Cache-Control': 'public, max-age=86400',
      'Content-Type': contentType.startsWith('audio/') ? contentType : 'audio/mpeg'
    };

    if (gRes.headers['content-length']) responseHeaders['Content-Length'] = gRes.headers['content-length'];
    if (gRes.headers['content-range']) responseHeaders['Content-Range'] = gRes.headers['content-range'];

    res.writeHead(gRes.statusCode || 200, responseHeaders);
    gRes.pipe(res);

    req.on('close', () => {
      try { gRes.destroy(); } catch (_) {}
    });
  });

  apiReq.on('error', (err) => {
    console.error('Drive API streaming error, attempting fallback:', err.message);
    if (onFallback) onFallback();
    else if (!res.headersSent) {
      res.writeHead(502, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: err.message }));
    }
  });
}

/**
 * Public streaming fallback with anti-virus bypass & redirect following
 */
function fetchWithRedirects(targetUrl, req, res, redirectCount) {
  if (redirectCount > 6) {
    res.writeHead(502, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'Too many redirects from Google Drive' }));
    return;
  }

  const parsedUrl = new URL(targetUrl);
  const headers = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
    'Accept': '*/*'
  };

  if (req.headers.range) {
    headers['Range'] = req.headers.range;
  }

  const client = parsedUrl.protocol === 'https:' ? https : http;

  const request = client.get(targetUrl, { headers }, (gRes) => {
    // 1. Follow HTTP Redirects
    if (gRes.statusCode >= 300 && gRes.statusCode < 400 && gRes.headers.location) {
      let nextUrl = gRes.headers.location;
      if (!nextUrl.startsWith('http')) {
        nextUrl = new URL(nextUrl, targetUrl).toString();
      }
      return fetchWithRedirects(nextUrl, req, res, redirectCount + 1);
    }

    const contentType = gRes.headers['content-type'] || '';

    // 2. Check for Google Anti-Virus Warning Page (HTML)
    if (contentType.includes('text/html') && gRes.statusCode === 200) {
      let htmlBody = '';
      gRes.on('data', chunk => { htmlBody += chunk; });
      gRes.on('end', () => {
        const confirmMatch = htmlBody.match(/href="(\/uc\?export=download[^"]+)"/) ||
                             htmlBody.match(/action="([^"]+)"/);
        const tokenMatch = htmlBody.match(/name="confirm" value="([^"]+)"/) ||
                           htmlBody.match(/confirm=([0-9A-Za-z_\-]+)/);

        if (tokenMatch) {
          const confirmCode = tokenMatch[1];
          const confirmUrl = `https://drive.google.com/uc?export=download&confirm=${confirmCode}&id=${extractDriveFileId(targetUrl) || ''}`;
          return fetchWithRedirects(confirmUrl, req, res, redirectCount + 1);
        } else if (confirmMatch) {
          const nextUrl = new URL(confirmMatch[1].replace(/&amp;/g, '&'), 'https://drive.google.com').toString();
          return fetchWithRedirects(nextUrl, req, res, redirectCount + 1);
        }

        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({
          error: 'Google Drive file is not accessible. Connect your Google Account in the Admin Panel or set file sharing to "Anyone with the link can view".'
        }));
      });
      return;
    }

    // 3. Pipe Audio Stream directly to Client
    const responseHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'Range, Content-Type, Accept',
      'Access-Control-Expose-Headers': 'Content-Range, Content-Length, Accept-Ranges',
      'Accept-Ranges': 'bytes',
      'Cache-Control': 'public, max-age=86400',
      'Content-Type': contentType.startsWith('audio/') ? contentType : 'audio/mpeg'
    };

    if (gRes.headers['content-length']) responseHeaders['Content-Length'] = gRes.headers['content-length'];
    if (gRes.headers['content-range']) responseHeaders['Content-Range'] = gRes.headers['content-range'];

    res.writeHead(gRes.statusCode || 200, responseHeaders);
    gRes.pipe(res);

    req.on('close', () => {
      try { gRes.destroy(); } catch (_) {}
    });
  });

  request.on('error', (err) => {
    console.error('Drive stream request error:', err.message);
    if (!res.headersSent) {
      res.writeHead(502, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: 'Failed to stream Google Drive file: ' + err.message }));
    }
  });
}

/**
 * Detects if a URL is a Google Drive Folder URL
 */
function isDriveFolderUrl(input) {
  if (!input || typeof input !== 'string') return false;
  return input.includes('/folders/') || input.includes('folderview') || input.includes('drive.google.com/drive/u/');
}

/**
 * Extracts Google Drive Folder ID
 */
function extractDriveFolderId(input) {
  if (!input || typeof input !== 'string') return null;
  const trimmed = input.trim();
  const match = trimmed.match(/\/folders\/([a-zA-Z0-9_\-]+)/) ||
                trimmed.match(/[?&]id=([a-zA-Z0-9_\-]+)/);
  if (match) return match[1];
  if (/^[a-zA-Z0-9_\-]{25,45}$/.test(trimmed)) return trimmed;
  return null;
}

function fetchTextWithRedirects(targetUrl, headers = {}, redirectCount = 0) {
  return new Promise((resolve, reject) => {
    if (redirectCount > 6) return reject(new Error('Too many redirects'));
    const parsedUrl = new URL(targetUrl);
    const client = parsedUrl.protocol === 'https:' ? https : http;
    const req = client.get(targetUrl, {
      headers: {
        'User-Agent': 'Isai-Paravai-Backend/1.0',
        ...headers
      }
    }, (res) => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        res.resume();
        const nextUrl = res.headers.location.startsWith('http')
          ? res.headers.location
          : new URL(res.headers.location, targetUrl).toString();
        return fetchTextWithRedirects(nextUrl, headers, redirectCount + 1).then(resolve).catch(reject);
      }
      const chunks = [];
      res.on('data', chunk => chunks.push(chunk));
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8');
        if (res.statusCode >= 200 && res.statusCode < 300) {
          resolve({ text, contentType: res.headers['content-type'] || '' });
        } else {
          reject(new Error(`HTTP ${res.statusCode}: ${text.slice(0, 200)}`));
        }
      });
    });
    req.on('error', reject);
  });
}

async function fetchDriveTextFile(fileId, db) {
  let accessToken = null;
  let apiKey = '';
  if (db) {
    try {
      accessToken = await getValidAccessToken(db);
      const conf = await db.getGDriveConfig();
      apiKey = conf.apiKey || process.env.GOOGLE_API_KEY || '';
    } catch (_) {}
  }

  if (accessToken || apiKey) {
    const headers = accessToken ? { 'Authorization': `Bearer ${accessToken}` } : {};
    const keyParam = (!accessToken && apiKey) ? `&key=${encodeURIComponent(apiKey)}` : '';
    try {
      const { text } = await fetchTextWithRedirects(
        `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileId)}?alt=media${keyParam}`,
        headers
      );
      return text;
    } catch (_) {}
  }

  const { text, contentType } = await fetchTextWithRedirects(
    `https://drive.google.com/uc?export=download&id=${encodeURIComponent(fileId)}`
  );
  if (contentType.includes('text/html') && text.includes('<html')) {
    throw new Error('Lyrics file is not accessible from Google Drive');
  }
  return text;
}

function parseLrcContent(rawText) {
  const raw = String(rawText || '').replace(/^\uFEFF/, '');
  const lines = [];
  const plainLines = [];
  const timeTagRegex = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;
  const metaTagRegex = /^\[(ar|ti|al|au|by|offset|length|re|ve):/i;

  let offsetMs = 0;
  const offsetMatch = raw.match(/^\[offset\s*:\s*([+-]?\d+)\s*\]/im);
  if (offsetMatch) {
    offsetMs = parseInt(offsetMatch[1], 10) || 0;
  }

  for (const rawLine of raw.split(/\r?\n/)) {
    const trimmed = rawLine.trim();
    if (!trimmed) continue;
    if (metaTagRegex.test(trimmed)) continue;

    const tags = [...trimmed.matchAll(timeTagRegex)];
    const lyricText = trimmed.replace(timeTagRegex, '').trim();
    if (tags.length > 0) {
      const isBreak = !lyricText;
      for (const m of tags) {
        const min = parseInt(m[1], 10) || 0;
        const sec = parseInt(m[2], 10) || 0;
        let ms = 0;
        if (m[3]) {
          const frac = m[3];
          ms = frac.length === 1 ? parseInt(frac, 10) * 100
             : frac.length === 2 ? parseInt(frac, 10) * 10
             : parseInt(frac.slice(0, 3), 10);
        }
        const adjustedMs = Math.max(0, (min * 60 + sec) * 1000 + ms - offsetMs);
        lines.push({
          timeMs: adjustedMs,
          text: lyricText,
          ...(isBreak ? { isBreak: true } : {})
        });
      }
    } else if (!trimmed.startsWith('[')) {
      plainLines.push({ timeMs: null, text: trimmed });
    }
  }

  if (lines.length > 0) {
    lines.sort((a, b) => a.timeMs - b.timeMs);
    return { isSynced: true, format: 'lrc', raw, lines };
  }

  return { isSynced: false, format: 'text', raw, lines: plainLines };
}

/**
 * Cleans audio filename into title and artist
 */
function cleanTrackName(rawName) {
  if (!rawName) return { title: 'Unknown Track', artist: '', album: '' };
  let clean = rawName.replace(/\.(mp3|m4a|aac|wav|flac|ogg|opus|wma|mp4|lrc|txt)$/i, '').trim();
  clean = clean.replace(/^[0-9]{1,3}[\s\-._]+/, '').trim();
  let artist = '';
  let album = '';
  let title = clean;

  const fromMatch = clean.match(/[\(\[](?:from\s+)?["']?([^"'\]\)]+)["']?[\)\]]/i);
  if (fromMatch) {
    album = fromMatch[1].replace(/^from\s+/i, '').trim();
  }

  if (clean.includes(' - ')) {
    const parts = clean.split(' - ');
    artist = parts[0].trim();
    title = parts.slice(1).join(' - ').trim();
  }
  return { title: title || rawName, artist, album, raw: rawName };
}

/**
 * Lists all audio files from a Google Drive folder
 */
async function listDriveFolderContents(folderId, db) {
  let accessToken = null;
  let apiKey = '';
  if (db) {
    try {
      accessToken = await getValidAccessToken(db);
      const conf = await db.getGDriveConfig();
      apiKey = conf.apiKey || process.env.GOOGLE_API_KEY || '';
    } catch (_) {}
  }

  // 1. Try Google Drive API v3
  if (accessToken || apiKey) {
    const authHeaders = accessToken ? { 'Authorization': `Bearer ${accessToken}` } : {};
    const keyParam = (!accessToken && apiKey) ? `&key=${encodeURIComponent(apiKey)}` : '';

    try {
      let folderName = 'Google Drive Playlist';
      try {
        const meta = await getJson(`https://www.googleapis.com/drive/v3/files/${folderId}?fields=name${keyParam}`, authHeaders);
        if (meta && meta.name) folderName = meta.name;
      } catch (_) {}

      const query = encodeURIComponent(`'${folderId}' in parents and trashed = false`);
      const allFiles = [];
      let pageToken = '';
      do {
        const pageParam = pageToken ? `&pageToken=${encodeURIComponent(pageToken)}` : '';
        const listUrl = `https://www.googleapis.com/drive/v3/files?q=${query}&fields=nextPageToken,files(id,name,mimeType,size)&pageSize=1000&orderBy=name${pageParam}${keyParam}`;
        const res = await getJson(listUrl, authHeaders);
        if (res && Array.isArray(res.files)) {
          allFiles.push(...res.files);
          pageToken = res.nextPageToken || '';
        } else {
          pageToken = '';
        }
      } while (pageToken);

      if (allFiles.length > 0 || !pageToken) {
        const lrcByStem = new Map();
        const lrcByTitle = new Map();
        for (const f of allFiles) {
          if (/\.lrc$/i.test(f.name || '')) {
            const stem = f.name.replace(/\.lrc$/i, '').trim().toLowerCase();
            if (stem) lrcByStem.set(stem, f);
            const cleanTitle = cleanTrackName(f.name).title.toLowerCase().trim();
            if (cleanTitle && !lrcByTitle.has(cleanTitle)) {
              lrcByTitle.set(cleanTitle, f);
            }
          }
        }

        const audioFiles = allFiles.filter(f => {
          const isAudioMime = f.mimeType && f.mimeType.startsWith('audio/');
          const isAudioExt = /\.(mp3|m4a|aac|wav|flac|ogg|opus|wma)$/i.test(f.name);
          return isAudioMime || isAudioExt;
        });

        const items = audioFiles.map((f, idx) => {
          const { title, artist, album } = cleanTrackName(f.name);
          const audioStem = (f.name || '').replace(/\.[^.]+$/, '').trim().toLowerCase();
          const matchedLrc = lrcByStem.get(audioStem) || lrcByTitle.get(title.toLowerCase().trim()) || null;
          return {
            id: `itm_${Date.now()}_${idx}_${Math.random().toString(36).substring(2, 5)}`,
            title,
            artist,
            album: album || folderName,
            originalUrl: `https://drive.google.com/file/d/${f.id}/view`,
            streamUrl: `/api/drive/stream?id=${f.id}`,
            gdriveFileId: f.id,
            lyricsFileId: matchedLrc ? matchedLrc.id : '',
            sortOrder: idx,
            durationSeconds: 0
          };
        });

        return {
          folderName,
          items,
          total: items.length
        };
      }
    } catch (apiErr) {
      console.error('Drive API folder list error:', apiErr.message);
      if (apiErr.message.includes('404') || apiErr.message.includes('403') || apiErr.message.includes('not found')) {
        throw new Error(
          `Google Drive folder is restricted (Private). To import, either:\n` +
          `1. In Google Drive, click Share -> change General Access from "Restricted" to "Anyone with the link can view"\n` +
          `2. OR click "🔗 Connect Google Drive" in the Admin Panel to authorize access to your private folders.`
        );
      }
      throw apiErr;
    }
  }

  // 2. If no OAuth token and no API key configured
  throw new Error(
    `Google Drive is not authenticated. To import this folder:\n` +
    `1. In Google Drive, click Share -> change "Restricted" to "Anyone with the link can view", and configure an API Key in settings, OR\n` +
    `2. Click "🔗 Connect Google Drive" in the Admin Panel to connect your Google Account.`
  );
}

/**
 * Parses remote M3U / M3U8 playlist URL into tracks
 */
async function parseM3uUrl(urlStr) {
  const parsed = new URL(urlStr);
  const client = parsed.protocol === 'https:' ? https : http;

  const content = await new Promise((resolve, reject) => {
    client.get(urlStr, { headers: { 'User-Agent': 'Mozilla/5.0' } }, (res) => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
        return parseM3uUrl(new URL(res.headers.location, urlStr).toString()).then(resolve).catch(reject);
      }
      let body = '';
      res.on('data', chunk => { body += chunk; });
      res.on('end', () => resolve(body));
    }).on('error', reject);
  });

  const lines = content.split(/\r?\n/);
  let playlistName = path.basename(parsed.pathname, path.extname(parsed.pathname)).replace(/[_-]+/g, ' ');
  const items = [];
  let currentExtinf = null;

  for (let line of lines) {
    line = line.trim();
    if (!line) continue;
    if (line.startsWith('#PLAYLIST:')) {
      playlistName = line.substring(10).trim();
    } else if (line.startsWith('#EXTINF:')) {
      currentExtinf = line;
    } else if (!line.startsWith('#') && (line.startsWith('http://') || line.startsWith('https://') || line.startsWith('/'))) {
      let title = `Track ${items.length + 1}`;
      let artist = '';
      let album = '';
      let coverUrl = '';
      let durationSeconds = 0;

      if (currentExtinf) {
        const albumMatch = currentExtinf.match(/(?:album|group-title)="([^"]+)"/i);
        if (albumMatch) album = albumMatch[1].trim();

        const commaIdx = currentExtinf.indexOf(',');
        if (commaIdx !== -1) {
          const rawTitle = currentExtinf.substring(commaIdx + 1).trim();

          const fromMatch = rawTitle.match(/[\(\[](?:from\s+)?["']?([^"'\]\)]+)["']?[\)\]]/i);
          if (fromMatch && !album) {
            album = fromMatch[1].replace(/^from\s+/i, '').trim();
          }

          if (rawTitle.includes(' - ')) {
            const p = rawTitle.split(' - ');
            artist = p[0].trim();
            title = p.slice(1).join(' - ').trim();
          } else {
            title = rawTitle;
          }
        }
        const logoMatch = currentExtinf.match(/tvg-logo="([^"]+)"/);
        if (logoMatch) coverUrl = logoMatch[1];
        const durMatch = currentExtinf.match(/#EXTINF:(-?[0-9]+)/);
        if (durMatch) {
          const d = parseInt(durMatch[1], 10);
          if (d > 0) durationSeconds = d;
        }
      }

      let playUrl = line;
      if (playUrl.startsWith('/') && !playUrl.startsWith('//')) {
        playUrl = new URL(playUrl, urlStr).toString();
      }

      const gdriveFileId = extractDriveFileId(playUrl) || '';
      const streamUrl = gdriveFileId ? `/api/drive/stream?id=${gdriveFileId}` : playUrl;

      items.push({
        id: `itm_${Date.now()}_${items.length}_${Math.random().toString(36).substring(2, 5)}`,
        title,
        artist,
        album: album || playlistName,
        originalUrl: playUrl,
        streamUrl,
        gdriveFileId,
        coverUrl,
        durationSeconds,
        sortOrder: items.length
      });
      currentExtinf = null;
    }
  }

  return { playlistName, items, total: items.length };
}

function cleanAudioTagValue(raw) {
  if (!raw || typeof raw !== 'string') return '';
  let val = raw.replace(/\u0000+/g, '').replace(/\s+/g, ' ').trim();
  if (!val) return '';

  // Strip common rip/site suffixes attached with dash or brackets
  val = val
    .replace(/\s*[-–|•]\s*(?:https?:\/\/|www\.)\S+$/gi, '')
    .replace(/\s*[-–|•]\s*(?:masstamilan|starmusiq|1?tamilmv|isaimini|tamiltunes)\S*$/gi, '')
    .trim();

  const lower = val.toLowerCase();
  if (
    !val ||
    /^https?:\/\//i.test(val) ||
    /^www\./i.test(val) ||
    /\.(com|in|org|net|io|me|autos|info)\b/i.test(val) ||
    lower.includes('avs4you') ||
    lower.includes('ascensio') ||
    lower.includes('masstamilan') ||
    lower.includes('starmusiq') ||
    lower.includes('tamilmv')
  ) {
    return '';
  }
  return val;
}

function decodeId3TextFrame(payload) {
  if (!payload || payload.length < 2) return '';
  const encoding = payload[0];
  let body = payload.subarray(1);
  if (encoding === 0) {
    return cleanAudioTagValue(body.toString('latin1'));
  }
  if (encoding === 3) {
    return cleanAudioTagValue(body.toString('utf8'));
  }
  if (encoding === 1 || encoding === 2) {
    let isBe = encoding === 2;
    if (encoding === 1 && body.length >= 2) {
      if (body[0] === 0xFE && body[1] === 0xFF) {
        isBe = true;
        body = body.subarray(2);
      } else if (body[0] === 0xFF && body[1] === 0xFE) {
        isBe = false;
        body = body.subarray(2);
      }
    }
    const evenLen = body.length - (body.length % 2);
    const view = Buffer.from(body.subarray(0, evenLen));
    if (isBe) {
      for (let i = 0; i < view.length; i += 2) {
        const tmp = view[i];
        view[i] = view[i + 1];
        view[i + 1] = tmp;
      }
    }
    return cleanAudioTagValue(view.toString('utf16le'));
  }
  return cleanAudioTagValue(body.toString('utf8'));
}

/**
 * Extracts Title, Singers (Artist), Album, and Music Director (Composer)
 * from ID3v2 headers (MP3/FLAC-with-ID3) or native FLAC Vorbis Comments.
 */
function parseAudioHeaderTags(buf) {
  const tags = { title: '', artist: '', album: '', musicDirector: '' };
  if (!Buffer.isBuffer(buf) || buf.length < 16) return tags;

  const magic3 = buf.subarray(0, 3).toString('ascii');
  if (magic3 === 'ID3') {
    const versionMajor = buf[3];
    const flags = buf[5];
    const tagSize =
      ((buf[6] & 0x7f) << 21) |
      ((buf[7] & 0x7f) << 14) |
      ((buf[8] & 0x7f) << 7) |
      (buf[9] & 0x7f);
    let offset = 10;
    if ((flags & 0x40) !== 0 && offset + 4 <= buf.length) {
      const extSize =
        versionMajor === 4
          ? ((buf[offset] & 0x7f) << 21) |
            ((buf[offset + 1] & 0x7f) << 14) |
            ((buf[offset + 2] & 0x7f) << 7) |
            (buf[offset + 3] & 0x7f)
          : buf.readUInt32BE(offset);
      offset += Math.max(4, extSize);
    }

    const tagEnd = Math.min(buf.length, 10 + tagSize);
    const isV2 = versionMajor === 2;
    const headerLen = isV2 ? 6 : 10;

    while (offset + headerLen <= tagEnd) {
      if (buf[offset] === 0) break;
      const frameId = buf.subarray(offset, offset + (isV2 ? 3 : 4)).toString('ascii');
      if (!/^[A-Z0-9]+$/.test(frameId)) break;

      let frameSize = 0;
      if (isV2) {
        frameSize = (buf[offset + 3] << 16) | (buf[offset + 4] << 8) | buf[offset + 5];
      } else if (versionMajor === 4) {
        frameSize =
          ((buf[offset + 4] & 0x7f) << 21) |
          ((buf[offset + 5] & 0x7f) << 14) |
          ((buf[offset + 6] & 0x7f) << 7) |
          (buf[offset + 7] & 0x7f);
      } else {
        frameSize = buf.readUInt32BE(offset + 4);
      }

      offset += headerLen;
      if (frameSize <= 0 || offset + frameSize > tagEnd) {
        // Large APIC picture frame often exceeds initial 64KB slice — stop cleanly
        break;
      }

      if (frameId === 'TIT2' || frameId === 'TT2') {
        tags.title = decodeId3TextFrame(buf.subarray(offset, offset + frameSize)) || tags.title;
      } else if (frameId === 'TPE1' || frameId === 'TP1') {
        tags.artist = decodeId3TextFrame(buf.subarray(offset, offset + frameSize)) || tags.artist;
      } else if (frameId === 'TALB' || frameId === 'TAL') {
        tags.album = decodeId3TextFrame(buf.subarray(offset, offset + frameSize)) || tags.album;
      } else if (frameId === 'TCOM' || frameId === 'TCM') {
        tags.musicDirector = decodeId3TextFrame(buf.subarray(offset, offset + frameSize)) || tags.musicDirector;
      } else if ((frameId === 'TPE2' || frameId === 'TP2') && !tags.musicDirector) {
        const val = decodeId3TextFrame(buf.subarray(offset, offset + frameSize));
        if (val) tags.musicDirector = val;
      }

      offset += frameSize;
    }
    return tags;
  }

  const magic4 = buf.subarray(0, 4).toString('ascii');
  if (magic4 === 'fLaC') {
    let offset = 4;
    while (offset + 4 <= buf.length) {
      const header = buf[offset];
      const isLast = (header & 0x80) !== 0;
      const blockType = header & 0x7f;
      const blockLen = (buf[offset + 1] << 16) | (buf[offset + 2] << 8) | buf[offset + 3];
      offset += 4;
      if (offset + blockLen > buf.length) break;

      if (blockType === 4 && blockLen >= 8) {
        let p = offset;
        const blockEnd = offset + blockLen;
        const vendorLen = buf.readUInt32LE(p);
        p += 4 + vendorLen;
        if (p + 4 <= blockEnd) {
          const count = buf.readUInt32LE(p);
          p += 4;
          for (let i = 0; i < count && p + 4 <= blockEnd; i++) {
            const len = buf.readUInt32LE(p);
            p += 4;
            if (p + len > blockEnd) break;
            const entry = buf.subarray(p, p + len).toString('utf8');
            p += len;
            const eq = entry.indexOf('=');
            if (eq > 0) {
              const key = entry.slice(0, eq).toUpperCase().trim();
              const val = cleanAudioTagValue(entry.slice(eq + 1));
              if (!val) continue;
              if (key === 'TITLE' && !tags.title) tags.title = val;
              else if ((key === 'ARTIST' || key === 'PERFORMER') && !tags.artist) tags.artist = val;
              else if (key === 'ALBUM' && !tags.album) tags.album = val;
              else if ((key === 'COMPOSER' || key === 'MUSICDIRECTOR' || key === 'MUSIC_DIRECTOR') && !tags.musicDirector) {
                tags.musicDirector = val;
              }
            }
          }
        }
        break;
      }

      offset += blockLen;
      if (isLast) break;
    }
  }

  return tags;
}

/**
 * Downloads the first 64KB of a Google Drive audio file via HTTP Range
 * and extracts embedded ID3v2 / FLAC Vorbis metadata.
 */
async function fetchDriveAudioTags(fileId, db, authContext = null) {
  if (!fileId) return {};
  try {
    let accessToken = authContext?.accessToken || '';
    let apiKey = authContext?.apiKey || '';
    if (!accessToken && !apiKey && db) {
      try {
        accessToken = await getValidAccessToken(db);
        const conf = await db.getGDriveConfig();
        apiKey = conf.apiKey || process.env.GOOGLE_API_KEY || '';
      } catch (_) {}
    }

    const headers = {
      'Range': 'bytes=0-65535',
      'User-Agent': 'Isai-Paravai-Backend/1.0'
    };
    let url = '';
    if (accessToken) {
      url = `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media`;
      headers['Authorization'] = `Bearer ${accessToken}`;
    } else if (apiKey) {
      url = `https://www.googleapis.com/drive/v3/files/${fileId}?alt=media&key=${encodeURIComponent(apiKey)}`;
    } else {
      return {};
    }

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 8000);
    try {
      const resp = await fetch(url, { headers, signal: controller.signal });
      if (!resp.ok && resp.status !== 206) return {};
      const arr = await resp.arrayBuffer();
      return parseAudioHeaderTags(Buffer.from(arr));
    } finally {
      clearTimeout(timer);
    }
  } catch (_) {
    return {};
  }
}

async function getFileParentFolderId(fileId, db) {
  if (!fileId || !db) return '';
  try {
    const accessToken = await getValidAccessToken(db);
    const conf = await db.getGDriveConfig();
    const apiKey = conf.apiKey || process.env.GOOGLE_API_KEY || '';
    if (!accessToken && !apiKey) return '';
    const authHeaders = accessToken ? { 'Authorization': `Bearer ${accessToken}` } : {};
    const keyParam = (!accessToken && apiKey) ? `&key=${encodeURIComponent(apiKey)}` : '';
    const meta = await getJson(`https://www.googleapis.com/drive/v3/files/${fileId}?fields=parents${keyParam}`, authHeaders);
    if (meta && Array.isArray(meta.parents) && meta.parents.length > 0) {
      return meta.parents[0];
    }
  } catch (_) {}
  return '';
}

module.exports = {
  extractDriveFileId,
  isDriveFolderUrl,
  extractDriveFolderId,
  cleanTrackName,
  listDriveFolderContents,
  getFileParentFolderId,
  parseM3uUrl,
  generateOAuthUrl,
  exchangeCodeForTokens,
  refreshAccessToken,
  getAccountEmail,
  testDriveConnection,
  getValidAccessToken,
  streamDriveFile,
  fetchDriveTextFile,
  parseLrcContent,
  parseAudioHeaderTags,
  fetchDriveAudioTags
};
