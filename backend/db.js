const mysql = require('mysql2/promise');
const fs = require('fs');
const path = require('path');

// Auto-load .env file if present in backend directory
const envPath = path.join(__dirname, '.env');
if (fs.existsSync(envPath)) {
  const envContent = fs.readFileSync(envPath, 'utf8');
  for (const line of envContent.split('\n')) {
    const trimmed = line.trim();
    if (trimmed && !trimmed.startsWith('#') && trimmed.includes('=')) {
      const idx = trimmed.indexOf('=');
      const key = trimmed.substring(0, idx).trim();
      const val = trimmed.substring(idx + 1).trim().replace(/^['"]|['"]$/g, '');
      if (process.env[key] === undefined) {
        process.env[key] = val;
      }
    }
  }
}

// MySQL Configuration
const dbConfig = {
  host: process.env.DB_HOST || 'localhost',
  user: process.env.DB_USER || 'root',
  password: process.env.DB_PASSWORD !== undefined ? process.env.DB_PASSWORD : 'root',
  port: parseInt(process.env.DB_PORT, 10) || 3306,
  database: process.env.DB_NAME || 'isai_paravai_radio',
  waitForConnections: true,
  connectionLimit: 10,
  queueLimit: 0,
  ...(process.env.DB_SSL === 'true' || process.env.DB_SSL === '1' ? {
    ssl: { rejectUnauthorized: false }
  } : {})
};

// Cloud connection string support (e.g. DATABASE_URL / MYSQL_URL from TiDB, Railway, PlanetScale, Aiven, Render)
const connectionString = process.env.DATABASE_URL || process.env.MYSQL_URL;
if (connectionString) {
  try {
    const parsed = new URL(connectionString);
    dbConfig.host = parsed.hostname;
    dbConfig.port = parseInt(parsed.port, 10) || 3306;
    if (parsed.username) dbConfig.user = decodeURIComponent(parsed.username);
    if (parsed.password) dbConfig.password = decodeURIComponent(parsed.password);
    const dbPath = parsed.pathname.replace(/^\//, '');
    if (dbPath) dbConfig.database = dbPath;
    if (parsed.searchParams.has('ssl') || process.env.DB_SSL === 'true') {
      dbConfig.ssl = { rejectUnauthorized: false };
    }
  } catch (err) {
    console.warn('⚠️  Could not parse DATABASE_URL, using individual DB_* vars:', err.message);
  }
}

let pool = null;
let isConnected = false;
let lastError = null;

async function initDatabase() {
  try {
    // 1. Try connecting directly to configured database via pool
    pool = mysql.createPool(dbConfig);
    const testConn = await pool.getConnection();
    testConn.release();

    // 2. Create tables if not exist
    await createTables();

    // 3. Seed initial default data if empty
    await seedDefaultData();

    isConnected = true;
    lastError = null;
    console.log(`✅ MySQL Connected successfully to database: ${dbConfig.database} on ${dbConfig.host}:${dbConfig.port}`);
    return true;
  } catch (err) {
    // If database does not exist and running on local machine, attempt automatic creation
    if ((err.code === 'ER_BAD_DB_ERROR' || err.errno === 1049) && (dbConfig.host === 'localhost' || dbConfig.host === '127.0.0.1')) {
      try {
        const rootConn = await mysql.createConnection({
          host: dbConfig.host,
          user: dbConfig.user,
          password: dbConfig.password,
          port: dbConfig.port
        });
        await rootConn.query(`CREATE DATABASE IF NOT EXISTS \`${dbConfig.database}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci`);
        await rootConn.end();

        pool = mysql.createPool(dbConfig);
        await createTables();
        await seedDefaultData();
        isConnected = true;
        lastError = null;
        console.log(`✅ MySQL Database created and connected on ${dbConfig.host}:${dbConfig.port}`);
        return true;
      } catch (rootErr) {
        err = rootErr;
      }
    }

    isConnected = false;
    lastError = err.message;
    console.error('❌ MySQL Connection Error:', err.message);

    if (dbConfig.host === 'localhost' || dbConfig.host === '127.0.0.1') {
      console.warn('⚠️  Notice: Running on cloud host (e.g. Vercel). Localhost MySQL (127.0.0.1) does not exist on cloud servers.');
      console.warn('💡 Set DB_HOST or DATABASE_URL in your Vercel Project Settings > Environment Variables.');
      console.warn('🔄 Backend will gracefully serve fallback data from local files.');
    }
    return false;
  }
}

async function createTables() {
  const brandingTable = `
    CREATE TABLE IF NOT EXISTS app_branding (
      id VARCHAR(32) PRIMARY KEY DEFAULT 'default',
      app_name VARCHAR(255) NOT NULL,
      app_subtitle VARCHAR(255) DEFAULT '',
      app_tagline VARCHAR(255) DEFAULT '',
      app_tagline_en VARCHAR(255) DEFAULT '',
      author VARCHAR(255) DEFAULT '',
      logo_url TEXT,
      launcher_icon_url TEXT,
      support_email VARCHAR(255) DEFAULT '',
      website_url VARCHAR(255) DEFAULT '',
      announcement TEXT,
      stream_timeout_ms INT DEFAULT 12000,
      version VARCHAR(32) DEFAULT '1.0.0',
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const themeTable = `
    CREATE TABLE IF NOT EXISTS app_theme (
      id VARCHAR(32) PRIMARY KEY DEFAULT 'default',
      theme_name VARCHAR(128) DEFAULT 'Modern Brand',
      midnight_purple VARCHAR(16) DEFAULT '#18002F',
      deep_violet VARCHAR(16) DEFAULT '#4B087A',
      electric_magenta VARCHAR(16) DEFAULT '#E6007E',
      sunset_orange VARCHAR(16) DEFAULT '#FF5A24',
      bright_gold VARCHAR(16) DEFAULT '#FFD21F',
      white VARCHAR(16) DEFAULT '#FFFFFF',
      text_secondary VARCHAR(16) DEFAULT '#D8CBEB',
      card_background VARCHAR(16) DEFAULT '#2A084E',
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const stationsTable = `
    CREATE TABLE IF NOT EXISTS stations (
      id VARCHAR(64) PRIMARY KEY,
      name VARCHAR(255) NOT NULL,
      tamil_name VARCHAR(255) DEFAULT '',
      description TEXT,
      language VARCHAR(64) DEFAULT 'Tamil',
      category VARCHAR(64) NOT NULL,
      location VARCHAR(128) DEFAULT '',
      logo_url TEXT NOT NULL,
      stream_url TEXT NOT NULL,
      website_url TEXT,
      status VARCHAR(32) DEFAULT 'verifiedLive',
      frequency VARCHAR(64) DEFAULT '',
      bitrate INT DEFAULT 128,
      is_featured BOOLEAN DEFAULT FALSE,
      views INT DEFAULT 0,
      total_listen_seconds BIGINT DEFAULT 0,
      play_count INT DEFAULT 0,
      sort_order INT DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const analyticsTable = `
    CREATE TABLE IF NOT EXISTS analytics_events (
      id VARCHAR(64) PRIMARY KEY,
      type VARCHAR(32) NOT NULL,
      station_id VARCHAR(64) NOT NULL,
      station_name VARCHAR(255) NOT NULL,
      duration_seconds INT DEFAULT 0,
      device_id VARCHAR(128) DEFAULT '',
      platform VARCHAR(32) DEFAULT 'android',
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      INDEX idx_station (station_id),
      INDEX idx_type (type),
      INDEX idx_created (created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const categoriesTable = `
    CREATE TABLE IF NOT EXISTS categories (
      id VARCHAR(64) PRIMARY KEY,
      name_en VARCHAR(255) NOT NULL,
      name_ta VARCHAR(255) NOT NULL,
      icon_name VARCHAR(64) DEFAULT 'radio',
      image_url TEXT,
      display_order INT DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  await pool.query(brandingTable);
  await pool.query(themeTable);
  await pool.query(stationsTable);
  await pool.query(analyticsTable);
  await pool.query(categoriesTable);
}

async function seedDefaultData() {
  // 1. Seed Branding if empty
  const [brandingRows] = await pool.query('SELECT id FROM app_branding WHERE id = ?', ['default']);
  if (brandingRows.length === 0) {
    await pool.query(`
      INSERT INTO app_branding (
        id, app_name, app_subtitle, app_tagline, app_tagline_en, author,
        logo_url, launcher_icon_url, support_email, website_url, announcement, version
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `, [
      'default',
      'Isai Paravai FM',
      'Tamil Radio',
      'உங்கள் இசை... உங்கள் வானொலி',
      'Your Music... Your Radio',
      'Isai Paravai Media Group',
      'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=400&q=80',
      'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=400&q=80',
      'support@tamilradioisai.com',
      'https://tamilradioisai.com',
      'Welcome to Isai Paravai FM! 24x7 Non-Stop High Definition Tamil Radio.',
      '1.0.0'
    ]);
    console.log('Seeded default app branding in MySQL');
  }

  // 2. Seed Theme if empty
  const [themeRows] = await pool.query('SELECT id FROM app_theme WHERE id = ?', ['default']);
  if (themeRows.length === 0) {
    await pool.query(`
      INSERT INTO app_theme (
        id, theme_name, midnight_purple, deep_violet, electric_magenta,
        sunset_orange, bright_gold, white, text_secondary, card_background
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `, [
      'default',
      'Default Brand Theme',
      '#18002F', // midnight_purple
      '#4B087A', // deep_violet
      '#E6007E', // electric_magenta
      '#FF5A24', // sunset_orange
      '#FFD21F', // bright_gold
      '#FFFFFF', // white
      '#D8CBEB', // text_secondary
      '#2A084E'  // card_background
    ]);
    console.log('Seeded default app theme in MySQL');
  }

  // 3. Seed Stations if table is empty
  const [stRows] = await pool.query('SELECT COUNT(*) as cnt FROM stations');
  if (stRows[0].cnt === 0) {
    const seedFile = path.join(__dirname, 'data', 'stations.json');
    if (fs.existsSync(seedFile)) {
      const stations = JSON.parse(fs.readFileSync(seedFile, 'utf-8'));
      for (const s of stations) {
        await pool.query(`
          INSERT INTO stations (
            id, name, tamil_name, description, language, category, location,
            logo_url, stream_url, website_url, status, frequency, bitrate, is_featured,
            views, total_listen_seconds, play_count
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `, [
          s.id,
          s.name,
          s.tamilName || '',
          s.description || '',
          s.language || 'Tamil',
          s.category,
          s.location || '',
          s.logoUrl,
          s.streamUrl,
          s.websiteUrl || '',
          s.status || 'verifiedLive',
          s.frequency || '',
          s.bitrate || 128,
          s.isFeatured ? 1 : 0,
          s.views || 0,
          s.totalListenSeconds || 0,
          s.playCount || 0
        ]);
      }
      console.log(`Seeded ${stations.length} stations into MySQL`);
    }
  }

  // 4. Seed Categories if empty
  const [catRows] = await pool.query('SELECT COUNT(*) as cnt FROM categories');
  if (catRows[0].cnt === 0) {
    const defaultCats = [
      { id: 'all', nameEn: 'All Stations', nameTa: 'அனைத்தும்', iconName: 'radio', displayOrder: 0 },
      { id: 'chennai_fm', nameEn: 'Chennai FM', nameTa: 'சென்னை FM', iconName: 'location_city', displayOrder: 1 },
      { id: 'tamil_hits', nameEn: 'Tamil Hits', nameTa: 'தமிழ் ஹிட்ஸ்', iconName: 'music_note', displayOrder: 2 },
      { id: 'melody', nameEn: 'Melody Songs', nameTa: 'மெலடி பாடல்கள்', iconName: 'queue_music', displayOrder: 3 },
      { id: '90s_tamil', nameEn: '90s Tamil Songs', nameTa: '90களின் பாடல்கள்', iconName: 'album', displayOrder: 4 },
      { id: '2000s_hits', nameEn: '2000s Hits', nameTa: '2000களின் ஹிட்ஸ்', iconName: 'library_music', displayOrder: 5 },
      { id: 'ilaiyaraaja', nameEn: 'Ilaiyaraaja Classics', nameTa: 'இளையராஜா பாடல்கள்', iconName: 'star', displayOrder: 6 },
      { id: 'ar_rahman', nameEn: 'A.R. Rahman Hits', nameTa: 'ஏ.ஆர். ரஹ்மான் ஹிட்ஸ்', iconName: 'workspace_premium', displayOrder: 7 },
      { id: 'devotional', nameEn: 'Devotional', nameTa: 'பக்திப் பாடல்கள்', iconName: 'temple_hindu', displayOrder: 8 },
      { id: 'news', nameEn: 'Tamil News', nameTa: 'தமிழ் செய்திகள்', iconName: 'newspaper', displayOrder: 9 },
      { id: 'classical', nameEn: 'Classical Tamil', nameTa: 'செவ்வியல் தமிழ்', iconName: 'audiotrack', displayOrder: 10 },
      { id: 'independent', nameEn: 'Non-stop & Indie', nameTa: 'இணைய வானொலி', iconName: 'cell_tower', displayOrder: 11 },
    ];
    for (const c of defaultCats) {
      await pool.query(
        'INSERT INTO categories (id, name_en, name_ta, icon_name, image_url, display_order) VALUES (?, ?, ?, ?, ?, ?)',
        [c.id, c.nameEn, c.nameTa, c.iconName, '', c.displayOrder]
      );
    }
    console.log('Seeded default categories in MySQL');
  }
}

const DEFAULT_BRANDING = {
  id: 'default',
  app_name: 'Isai Paravai FM',
  app_subtitle: 'Tamil Radio',
  app_tagline: 'இசை உங்கள் சிறகுகள்',
  app_tagline_en: 'Music Your Wings',
  author: 'Isai Paravai Media',
  logo_url: '/uploads/logo.png',
  launcher_icon_url: '/uploads/launcher.png',
  support_email: 'support@isaiparavai.fm',
  website_url: 'https://isaiparavai.fm',
  announcement: 'Welcome to Isai Paravai FM!',
  stream_timeout_ms: 12000,
  version: '1.0.0'
};

const DEFAULT_THEME = {
  id: 'default',
  theme_name: 'Modern Brand',
  midnight_purple: '#18002F',
  deep_violet: '#4B087A',
  electric_magenta: '#E6007E',
  sunset_orange: '#FF5A24',
  bright_gold: '#FFD21F',
  white: '#FFFFFF',
  text_secondary: '#D8CBEB',
  card_background: '#2A084E'
};

const DEFAULT_CATEGORIES = [
  { id: 'all', nameEn: 'All Stations', nameTa: 'அனைத்தும்', iconName: 'radio', imageUrl: '', displayOrder: 0 },
  { id: 'chennai_fm', nameEn: 'Chennai FM', nameTa: 'சென்னை FM', iconName: 'location_city', imageUrl: '', displayOrder: 1 },
  { id: 'tamil_hits', nameEn: 'Tamil Hits', nameTa: 'தமிழ் ஹிட்ஸ்', iconName: 'music_note', imageUrl: '', displayOrder: 2 },
  { id: 'melody', nameEn: 'Melody Songs', nameTa: 'மெலடி பாடல்கள்', iconName: 'queue_music', imageUrl: '', displayOrder: 3 },
  { id: '90s_tamil', nameEn: '90s Tamil Songs', nameTa: '90களின் பாடல்கள்', iconName: 'album', imageUrl: '', displayOrder: 4 },
  { id: '2000s_hits', nameEn: '2000s Hits', nameTa: '2000களின் ஹிட்ஸ்', iconName: 'library_music', imageUrl: '', displayOrder: 5 },
  { id: 'ilaiyaraaja', nameEn: 'Ilaiyaraaja Classics', nameTa: 'இளையராஜா பாடல்கள்', iconName: 'star', imageUrl: '', displayOrder: 6 },
  { id: 'ar_rahman', nameEn: 'A.R. Rahman Hits', nameTa: 'ஏ.ஆர். ரஹ்மான் ஹிட்ஸ்', iconName: 'workspace_premium', imageUrl: '', displayOrder: 7 },
  { id: 'devotional', nameEn: 'Devotional', nameTa: 'பக்திப் பாடல்கள்', iconName: 'temple_hindu', imageUrl: '', displayOrder: 8 },
  { id: 'news', nameEn: 'Tamil News', nameTa: 'தமிழ் செய்திகள்', iconName: 'newspaper', imageUrl: '', displayOrder: 9 },
  { id: 'classical', nameEn: 'Classical Tamil', nameTa: 'செவ்வியல் தமிழ்', iconName: 'audiotrack', imageUrl: '', displayOrder: 10 },
  { id: 'independent', nameEn: 'Non-stop & Indie', nameTa: 'இணைய வானொலி', iconName: 'cell_tower', imageUrl: '', displayOrder: 11 }
];

// ==========================================
// DB SERVICE METHODS
// ==========================================

async function getBranding() {
  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM app_branding WHERE id = ?', ['default']);
      if (rows && rows.length > 0) return rows[0];
    } catch (_) {}
  }
  return DEFAULT_BRANDING;
}

async function updateBranding(data) {
  if (!pool) return false;
  await pool.query(`
    UPDATE app_branding SET
      app_name = COALESCE(?, app_name),
      app_subtitle = COALESCE(?, app_subtitle),
      app_tagline = COALESCE(?, app_tagline),
      app_tagline_en = COALESCE(?, app_tagline_en),
      author = COALESCE(?, author),
      logo_url = COALESCE(?, logo_url),
      launcher_icon_url = COALESCE(?, launcher_icon_url),
      support_email = COALESCE(?, support_email),
      website_url = COALESCE(?, website_url),
      announcement = COALESCE(?, announcement),
      version = COALESCE(?, version)
    WHERE id = 'default'
  `, [
    data.appName,
    data.appSubtitle,
    data.appTagline,
    data.appTaglineEn,
    data.author,
    data.logoUrl,
    data.launcherIconUrl,
    data.supportEmail,
    data.websiteUrl,
    data.announcement,
    data.version
  ]);
  return getBranding();
}

async function getTheme() {
  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM app_theme WHERE id = ?', ['default']);
      if (rows && rows.length > 0) return rows[0];
    } catch (_) {}
  }
  return DEFAULT_THEME;
}

async function updateTheme(data) {
  if (!pool) return false;
  await pool.query(`
    UPDATE app_theme SET
      theme_name = COALESCE(?, theme_name),
      midnight_purple = COALESCE(?, midnight_purple),
      deep_violet = COALESCE(?, deep_violet),
      electric_magenta = COALESCE(?, electric_magenta),
      sunset_orange = COALESCE(?, sunset_orange),
      bright_gold = COALESCE(?, bright_gold),
      white = COALESCE(?, white),
      text_secondary = COALESCE(?, text_secondary),
      card_background = COALESCE(?, card_background)
    WHERE id = 'default'
  `, [
    data.themeName,
    data.midnightPurple,
    data.deepViolet,
    data.electricMagenta,
    data.sunsetOrange,
    data.brightGold,
    data.white,
    data.textSecondary,
    data.cardBackground
  ]);
  return getTheme();
}

async function getAllStations(filter = {}) {
  if (pool) {
    try {
      let query = 'SELECT * FROM stations WHERE 1=1';
      const params = [];

      if (filter.category && filter.category !== 'all') {
        query += ' AND category = ?';
        params.push(filter.category);
      }
      if (filter.featured === 'true' || filter.featured === true) {
        query += ' AND is_featured = 1';
      }
      if (filter.city) {
        query += ' AND location LIKE ?';
        params.push(`%${filter.city}%`);
      }
      if (filter.search) {
        query += ' AND (name LIKE ? OR tamil_name LIKE ? OR location LIKE ? OR category LIKE ?)';
        const s = `%${filter.search}%`;
        params.push(s, s, s, s);
      }

      query += ' ORDER BY sort_order ASC, is_featured DESC, play_count DESC, name ASC';
      const [rows] = await pool.query(query, params);

      return rows.map(r => ({
        id: r.id,
        name: r.name,
        tamilName: r.tamil_name,
        description: r.description,
        language: r.language,
        category: r.category,
        location: r.location,
        logoUrl: r.logo_url,
        streamUrl: r.stream_url,
        websiteUrl: r.website_url,
        status: r.status,
        frequency: r.frequency,
        bitrate: r.bitrate,
        isFeatured: Boolean(r.is_featured),
        views: r.views,
        totalListenSeconds: Number(r.total_listen_seconds),
        playCount: r.play_count,
        sortOrder: r.sort_order,
        createdAt: r.created_at,
        updatedAt: r.updated_at
      }));
    } catch (_) {}
  }

  // Graceful fallback to stations.json
  const seedFile = path.join(__dirname, 'data', 'stations.json');
  if (fs.existsSync(seedFile)) {
    try {
      const stations = JSON.parse(fs.readFileSync(seedFile, 'utf-8'));
      let list = stations.map(s => ({
        id: s.id,
        name: s.name,
        tamilName: s.tamilName || '',
        description: s.description || '',
        language: s.language || 'Tamil',
        category: s.category,
        location: s.location || '',
        logoUrl: s.logoUrl,
        streamUrl: s.streamUrl,
        websiteUrl: s.websiteUrl || '',
        status: s.status || 'verifiedLive',
        frequency: s.frequency || '',
        bitrate: s.bitrate || 128,
        isFeatured: Boolean(s.isFeatured),
        views: s.views || 0,
        totalListenSeconds: Number(s.totalListenSeconds || 0),
        playCount: s.playCount || 0,
        sortOrder: s.sortOrder || 0
      }));
      if (filter.category && filter.category !== 'all') {
        list = list.filter(s => s.category === filter.category);
      }
      if (filter.search) {
        const q = filter.search.toLowerCase();
        list = list.filter(s => (s.name || '').toLowerCase().includes(q) || (s.tamilName || '').includes(q));
      }
      return list;
    } catch (_) {}
  }
  return [];
}

async function getStationById(id) {
  if (!pool) return null;
  const [rows] = await pool.query('SELECT * FROM stations WHERE id = ?', [id]);
  if (rows.length === 0) return null;
  const r = rows[0];
  return {
    id: r.id,
    name: r.name,
    tamilName: r.tamil_name,
    description: r.description,
    language: r.language,
    category: r.category,
    location: r.location,
    logoUrl: r.logo_url,
    streamUrl: r.stream_url,
    websiteUrl: r.website_url,
    status: r.status,
    frequency: r.frequency,
    bitrate: r.bitrate,
    isFeatured: Boolean(r.is_featured),
    views: r.views,
    totalListenSeconds: Number(r.total_listen_seconds),
    playCount: r.play_count,
    sortOrder: r.sort_order
  };
}

async function addStation(data) {
  if (!pool) return null;
  const newId = data.id || ('st_' + Date.now().toString(36) + Math.random().toString(36).substring(2, 6));
  await pool.query(`
    INSERT INTO stations (
      id, name, tamil_name, description, language, category, location,
      logo_url, stream_url, website_url, status, frequency, bitrate, is_featured
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `, [
    newId,
    data.name,
    data.tamilName || '',
    data.description || '',
    data.language || 'Tamil',
    data.category || 'tamil_hits',
    data.location || '',
    data.logoUrl,
    data.streamUrl,
    data.websiteUrl || '',
    data.status || 'verifiedLive',
    data.frequency || '',
    data.bitrate || 128,
    data.isFeatured ? 1 : 0
  ]);
  return getStationById(newId);
}

async function updateStation(id, data) {
  if (!pool) return null;
  await pool.query(`
    UPDATE stations SET
      name = COALESCE(?, name),
      tamil_name = COALESCE(?, tamil_name),
      description = COALESCE(?, description),
      category = COALESCE(?, category),
      location = COALESCE(?, location),
      logo_url = COALESCE(?, logo_url),
      stream_url = COALESCE(?, stream_url),
      website_url = COALESCE(?, website_url),
      status = COALESCE(?, status),
      frequency = COALESCE(?, frequency),
      bitrate = COALESCE(?, bitrate),
      is_featured = COALESCE(?, is_featured),
      sort_order = COALESCE(?, sort_order)
    WHERE id = ?
  `, [
    data.name,
    data.tamilName,
    data.description,
    data.category,
    data.location,
    data.logoUrl,
    data.streamUrl,
    data.websiteUrl,
    data.status,
    data.frequency,
    data.bitrate,
    data.isFeatured !== undefined ? (data.isFeatured ? 1 : 0) : null,
    data.sortOrder !== undefined ? parseInt(data.sortOrder, 10) : null,
    id
  ]);
  return getStationById(id);
}

async function deleteStation(id) {
  if (!pool) return false;
  const [res] = await pool.query('DELETE FROM stations WHERE id = ?', [id]);
  return res.affectedRows > 0;
}

async function reorderStations(orderedIds) {
  if (!Array.isArray(orderedIds) || orderedIds.length === 0) return false;

  if (pool) {
    try {
      const connection = await pool.getConnection();
      try {
        await connection.beginTransaction();
        for (let i = 0; i < orderedIds.length; i++) {
          await connection.query('UPDATE stations SET sort_order = ? WHERE id = ?', [i, orderedIds[i]]);
        }
        await connection.commit();
      } catch (err) {
        await connection.rollback();
        console.error('MySQL reorderStations transaction error:', err.message);
      } finally {
        connection.release();
      }
    } catch (e) {
      console.error('MySQL pool reorderStations error:', e.message);
    }
  }

  // Also update stations.json fallback file so ordering persists without MySQL
  try {
    const seedFile = path.join(__dirname, 'data', 'stations.json');
    if (fs.existsSync(seedFile)) {
      const stations = JSON.parse(fs.readFileSync(seedFile, 'utf-8'));
      const idMap = new Map();
      orderedIds.forEach((id, idx) => idMap.set(id, idx));
      stations.forEach(s => {
        if (idMap.has(s.id)) s.sortOrder = idMap.get(s.id);
      });
      stations.sort((a, b) => {
        const orderA = idMap.has(a.id) ? idMap.get(a.id) : 9999;
        const orderB = idMap.has(b.id) ? idMap.get(b.id) : 9999;
        return orderA - orderB;
      });
      fs.writeFileSync(seedFile, JSON.stringify(stations, null, 2));
    }
  } catch (err) {
    console.error('File fallback reorderStations error:', err.message);
  }
  return true;
}

async function recordAnalyticsEvent(event) {
  if (!pool) return false;
  const id = event.id || (Date.now().toString(36) + Math.random().toString(36).substring(2, 6));

  // 1. Insert into analytics_events
  await pool.query(`
    INSERT INTO analytics_events (
      id, type, station_id, station_name, duration_seconds, device_id, platform
    ) VALUES (?, ?, ?, ?, ?, ?, ?)
  `, [
    id,
    event.type,
    event.stationId,
    event.stationName,
    event.durationSeconds || 0,
    event.deviceId || '',
    event.platform || 'android'
  ]);

  // 2. Increment station metrics
  if (event.type === 'view') {
    await pool.query('UPDATE stations SET views = views + 1 WHERE id = ?', [event.stationId]);
  } else if (event.type === 'listen') {
    const secs = Math.max(0, Math.round(Number(event.durationSeconds) || 0));
    await pool.query(`
      UPDATE stations SET
        play_count = play_count + 1,
        total_listen_seconds = total_listen_seconds + ?
      WHERE id = ?
    `, [secs, event.stationId]);
  }

  return true;
}

async function getAnalyticsSummary(activeListenersCount = 0) {
  if (pool) {
    try {
      const [stationStats] = await pool.query(`
        SELECT
          COUNT(*) as total_stations,
          SUM(views) as total_views,
          SUM(play_count) as total_plays,
          SUM(total_listen_seconds) as total_listen_seconds
        FROM stations
      `);

      const [topByListen] = await pool.query(`
        SELECT id, name, tamil_name, total_listen_seconds, play_count, views
        FROM stations
        ORDER BY total_listen_seconds DESC
        LIMIT 8
      `);

      const [recentEvents] = await pool.query(`
        SELECT id, type, station_id as stationId, station_name as stationName,
               duration_seconds as durationSeconds, device_id as deviceId, platform, created_at as timestamp
        FROM analytics_events
        ORDER BY created_at DESC
        LIMIT 30
      `);

      const totalSecs = Number(stationStats[0]?.total_listen_seconds || 0);

      return {
        totalStations: stationStats[0]?.total_stations || 0,
        totalViews: stationStats[0]?.total_views || 0,
        totalPlays: stationStats[0]?.total_plays || 0,
        totalListenSeconds: totalSecs,
        formattedTotalListenTime: formatSeconds(totalSecs),
        activeListenersNow: activeListenersCount,
        topByListenTime: topByListen.map(s => ({
          id: s.id,
          name: s.name,
          tamilName: s.tamil_name,
          totalListenSeconds: Number(s.total_listen_seconds),
          formattedTime: formatSeconds(Number(s.total_listen_seconds)),
          playCount: s.play_count,
          views: s.views
        })),
        recentEvents: recentEvents.map(e => ({
          id: e.id,
          type: e.type,
          stationId: e.stationId,
          stationName: e.stationName,
          durationSeconds: e.durationSeconds,
          deviceId: e.deviceId,
          platform: e.platform,
          timestamp: e.timestamp
        }))
      };
    } catch (_) {}
  }

  const stations = await getAllStations();
  return {
    totalStations: stations.length,
    totalViews: 0,
    totalPlays: 0,
    totalListenSeconds: 0,
    formattedTotalListenTime: '0s',
    activeListenersNow: activeListenersCount,
    topByListenTime: [],
    recentEvents: []
  };
}

function formatSeconds(totalSeconds) {
  const hrs = Math.floor(totalSeconds / 3600);
  const mins = Math.floor((totalSeconds % 3600) / 60);
  const secs = Math.floor(totalSeconds % 60);
  if (hrs > 0) return `${hrs}h ${mins}m ${secs}s`;
  if (mins > 0) return `${mins}m ${secs}s`;
  return `${secs}s`;
}

// ==========================================
// CATEGORIES SERVICE METHODS
// ==========================================

async function getAllCategories() {
  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM categories ORDER BY display_order ASC, name_en ASC');
      if (rows && rows.length > 0) {
        return rows.map(r => ({
          id: r.id,
          nameEn: r.name_en,
          nameTa: r.name_ta,
          iconName: r.icon_name || 'radio',
          imageUrl: r.image_url || '',
          displayOrder: r.display_order || 0
        }));
      }
    } catch (_) {}
  }
  return DEFAULT_CATEGORIES;
}

async function getCategoryById(id) {
  if (!pool) return null;
  const [rows] = await pool.query('SELECT * FROM categories WHERE id = ?', [id]);
  if (!rows[0]) return null;
  const r = rows[0];
  return {
    id: r.id,
    nameEn: r.name_en,
    nameTa: r.name_ta,
    iconName: r.icon_name || 'radio',
    imageUrl: r.image_url || '',
    displayOrder: r.display_order || 0
  };
}

async function addCategory(data) {
  if (!pool) return null;
  const id = data.id || (data.nameEn || data.name || '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
  await pool.query(
    'INSERT INTO categories (id, name_en, name_ta, icon_name, image_url, display_order) VALUES (?, ?, ?, ?, ?, ?)',
    [
      id,
      data.nameEn || data.name || '',
      data.nameTa || data.tamilName || '',
      data.iconName || 'radio',
      data.imageUrl || '',
      data.displayOrder !== undefined ? parseInt(data.displayOrder, 10) : 0
    ]
  );
  return getCategoryById(id);
}

async function updateCategory(id, data) {
  if (!pool) return null;
  await pool.query(`
    UPDATE categories SET
      name_en = COALESCE(?, name_en),
      name_ta = COALESCE(?, name_ta),
      icon_name = COALESCE(?, icon_name),
      image_url = COALESCE(?, image_url),
      display_order = COALESCE(?, display_order)
    WHERE id = ?
  `, [
    data.nameEn || data.name,
    data.nameTa || data.tamilName,
    data.iconName,
    data.imageUrl,
    data.displayOrder !== undefined ? parseInt(data.displayOrder, 10) : null,
    id
  ]);
  return getCategoryById(id);
}

async function deleteCategory(id) {
  if (!pool) return false;
  const [res] = await pool.query('DELETE FROM categories WHERE id = ?', [id]);
  return res.affectedRows > 0;
}

async function reorderCategories(orderedIds) {
  if (!Array.isArray(orderedIds) || orderedIds.length === 0) return false;

  if (pool) {
    try {
      const connection = await pool.getConnection();
      try {
        await connection.beginTransaction();
        for (let i = 0; i < orderedIds.length; i++) {
          await connection.query('UPDATE categories SET display_order = ? WHERE id = ?', [i, orderedIds[i]]);
        }
        await connection.commit();
      } catch (err) {
        await connection.rollback();
        console.error('MySQL reorderCategories transaction error:', err.message);
      } finally {
        connection.release();
      }
    } catch (e) {
      console.error('MySQL pool reorderCategories error:', e.message);
    }
  }

  // Also update in-memory DEFAULT_CATEGORIES
  try {
    const idMap = new Map();
    orderedIds.forEach((id, idx) => idMap.set(id, idx));
    DEFAULT_CATEGORIES.forEach(c => {
      if (idMap.has(c.id)) c.displayOrder = idMap.get(c.id);
    });
    DEFAULT_CATEGORIES.sort((a, b) => a.displayOrder - b.displayOrder);
  } catch (_) {}

  return true;
}

function getStatus() {
  return {
    connected: isConnected,
    host: dbConfig.host,
    port: dbConfig.port,
    database: dbConfig.database,
    user: dbConfig.user,
    lastError
  };
}

module.exports = {
  dbConfig,
  initDatabase,
  getStatus,
  getBranding,
  updateBranding,
  getTheme,
  updateTheme,
  getAllStations,
  getStationById,
  addStation,
  updateStation,
  deleteStation,
  reorderStations,
  getAllCategories,
  getCategoryById,
  addCategory,
  updateCategory,
  deleteCategory,
  reorderCategories,
  recordAnalyticsEvent,
  getAnalyticsSummary
};
