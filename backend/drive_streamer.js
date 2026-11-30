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
 * Streams audio from Google Drive to the HTTP response, supporting:
 * - Redirect following (up to 5 redirects)
 * - HTTP Range requests for seeking in VLC, mobile players, and web
 * - Content-Type detection
 * - Anti-virus confirmation bypass for Google Drive downloads
 */
function streamDriveFile(fileId, req, res) {
  const initialUrl = `https://drive.google.com/uc?export=download&id=${fileId}`;
  fetchWithRedirects(initialUrl, req, res, 0);
}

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

  // Forward Range header if requested by audio player
  if (req.headers.range) {
    headers['Range'] = req.headers.range;
  }

  const client = parsedUrl.protocol === 'https:' ? https : http;

  const request = client.get(targetUrl, { headers }, (gRes) => {
    // 1. Follow HTTP Redirects (301, 302, 303, 307, 308)
    if (gRes.statusCode >= 300 && gRes.statusCode < 400 && gRes.headers.location) {
      let nextUrl = gRes.headers.location;
      if (!nextUrl.startsWith('http')) {
        nextUrl = new URL(nextUrl, targetUrl).toString();
      }
      return fetchWithRedirects(nextUrl, req, res, redirectCount + 1);
    }

    const contentType = gRes.headers['content-type'] || '';

    // 2. Check if Google returned a virus scan confirmation page (HTML) instead of the file
    if (contentType.includes('text/html') && gRes.statusCode === 200) {
      let htmlBody = '';
      gRes.on('data', chunk => { htmlBody += chunk; });
      gRes.on('end', () => {
        // Look for confirm token or form action in Google Drive warning page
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

        // If it really is just HTML error
        res.writeHead(404, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({
          error: 'Google Drive file is not accessible. Make sure the file sharing is set to "Anyone with the link can view".'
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

    if (gRes.headers['content-length']) {
      responseHeaders['Content-Length'] = gRes.headers['content-length'];
    }
    if (gRes.headers['content-range']) {
      responseHeaders['Content-Range'] = gRes.headers['content-range'];
    }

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
  streamDriveFile
};
