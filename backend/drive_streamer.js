const https = require('https');
const http = require('http');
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

module.exports = {
  extractDriveFileId,
  generateOAuthUrl,
  exchangeCodeForTokens,
  refreshAccessToken,
  getAccountEmail,
  testDriveConnection,
  getValidAccessToken,
  streamDriveFile
};
