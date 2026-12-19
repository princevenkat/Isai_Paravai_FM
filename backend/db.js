const mysql = require('mysql2/promise');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { extractDriveFileId } = require('./drive_streamer');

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
      is_visible BOOLEAN DEFAULT TRUE,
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
      device_model VARCHAR(128) DEFAULT '',
      os_version VARCHAR(32) DEFAULT '',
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
      is_visible BOOLEAN DEFAULT TRUE,
      display_order INT DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const homeSectionsTable = `
    CREATE TABLE IF NOT EXISTS home_sections (
      id VARCHAR(64) PRIMARY KEY,
      section_type VARCHAR(32) NOT NULL DEFAULT 'category',
      title VARCHAR(255) NOT NULL,
      subtitle VARCHAR(255) DEFAULT '',
      is_visible BOOLEAN DEFAULT TRUE,
      display_order INT DEFAULT 0,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const adminUsersTable = `
    CREATE TABLE IF NOT EXISTS admin_users (
      id VARCHAR(64) PRIMARY KEY,
      username VARCHAR(64) UNIQUE NOT NULL,
      password_hash VARCHAR(255) NOT NULL,
      salt VARCHAR(64) NOT NULL,
      role VARCHAR(32) DEFAULT 'admin',
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const collectionsTable = `
    CREATE TABLE IF NOT EXISTS collections (
      id VARCHAR(64) PRIMARY KEY,
      name VARCHAR(255) NOT NULL,
      slug VARCHAR(64) UNIQUE NOT NULL,
      description TEXT,
      cover_url TEXT,
      genre VARCHAR(64) DEFAULT 'Tamil',
      source_url TEXT,
      drive_folder_id VARCHAR(128) DEFAULT '',
      auto_sync BOOLEAN DEFAULT TRUE,
      last_synced_at TIMESTAMP NULL,
      is_active BOOLEAN DEFAULT TRUE,
      sort_order INT DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const collectionItemsTable = `
    CREATE TABLE IF NOT EXISTS collection_items (
      id VARCHAR(64) PRIMARY KEY,
      collection_id VARCHAR(64) NOT NULL,
      title VARCHAR(255) NOT NULL,
      artist VARCHAR(255) DEFAULT '',
      album VARCHAR(255) DEFAULT '',
      music_director VARCHAR(255) DEFAULT '',
      original_url TEXT NOT NULL,
      stream_url TEXT NOT NULL,
      gdrive_file_id VARCHAR(128) DEFAULT '',
      lyrics_file_id VARCHAR(128) DEFAULT '',
      lyrics_text MEDIUMTEXT,
      duration_seconds INT DEFAULT 0,
      cover_url TEXT,
      sort_order INT DEFAULT 0,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      INDEX idx_collection (collection_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const gdriveAuthTable = `
    CREATE TABLE IF NOT EXISTS gdrive_auth (
      id VARCHAR(32) PRIMARY KEY DEFAULT 'default',
      client_id TEXT,
      client_secret TEXT,
      api_key TEXT,
      access_token TEXT,
      refresh_token TEXT,
      token_expiry BIGINT DEFAULT 0,
      account_email VARCHAR(255) DEFAULT '',
      is_connected BOOLEAN DEFAULT FALSE,
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const mediaAssetsTable = `
    CREATE TABLE IF NOT EXISTS media_assets (
      filename VARCHAR(255) PRIMARY KEY,
      content_type VARCHAR(100) NOT NULL DEFAULT 'image/jpeg',
      size_bytes INT NOT NULL DEFAULT 0,
      width INT DEFAULT 0,
      height INT DEFAULT 0,
      data MEDIUMBLOB NOT NULL,
      etag VARCHAR(64) DEFAULT '',
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
      updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  const appReviewsTable = `
    CREATE TABLE IF NOT EXISTS app_reviews (
      id VARCHAR(64) PRIMARY KEY,
      rating TINYINT NOT NULL,
      review_text TEXT,
      user_name VARCHAR(120) DEFAULT '',
      device_id VARCHAR(128) DEFAULT '',
      device_model VARCHAR(160) DEFAULT '',
      app_version VARCHAR(32) DEFAULT '',
      created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  `;

  await pool.query(brandingTable);
  await pool.query(themeTable);
  await pool.query(stationsTable);
  await pool.query(analyticsTable);
  await pool.query(categoriesTable);
  await pool.query(homeSectionsTable);
  await pool.query(adminUsersTable);
  await pool.query(collectionsTable);
  await pool.query(collectionItemsTable);
  await pool.query(gdriveAuthTable);
  await pool.query(mediaAssetsTable);
  await pool.query(appReviewsTable);

  // Safe migrations for existing tables
  try {
    await pool.query('ALTER TABLE categories ADD COLUMN is_visible BOOLEAN DEFAULT TRUE');
  } catch (_) {}
  try {
    await pool.query('ALTER TABLE stations ADD COLUMN is_visible BOOLEAN DEFAULT TRUE');
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE analytics_events ADD COLUMN device_model VARCHAR(128) DEFAULT ''");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE analytics_events ADD COLUMN os_version VARCHAR(32) DEFAULT ''");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collections ADD COLUMN source_url TEXT");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collections ADD COLUMN drive_folder_id VARCHAR(128) DEFAULT ''");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collections ADD COLUMN auto_sync BOOLEAN DEFAULT TRUE");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collections ADD COLUMN last_synced_at TIMESTAMP NULL");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collection_items ADD COLUMN lyrics_file_id VARCHAR(128) DEFAULT ''");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collection_items ADD COLUMN lyrics_text MEDIUMTEXT");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collection_items ADD COLUMN album VARCHAR(255) DEFAULT ''");
  } catch (_) {}
  try {
    await pool.query("ALTER TABLE collection_items ADD COLUMN music_director VARCHAR(255) DEFAULT ''");
  } catch (_) {}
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

  // 5. Seed Admin User if empty
  const [adminRows] = await pool.query('SELECT COUNT(*) as cnt FROM admin_users');
  if (adminRows[0].cnt === 0) {
    const defaultPassword = process.env.ADMIN_PASSWORD || 'admin123';
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.pbkdf2Sync(defaultPassword, salt, 1000, 64, 'sha512').toString('hex');
    await pool.query(
      'INSERT INTO admin_users (id, username, password_hash, salt, role) VALUES (?, ?, ?, ?, ?)',
      ['usr_admin', 'admin', hash, salt, 'admin']
    );
    console.log('Seeded default admin user in MySQL (admin / ' + defaultPassword + ')');
  }

  // 6. Seed Collections if empty
  const [colRows] = await pool.query('SELECT COUNT(*) as cnt FROM collections');
  if (colRows[0].cnt === 0) {
    const colSeedFile = path.join(__dirname, 'data', 'collections.json');
    if (fs.existsSync(colSeedFile)) {
      try {
        const collections = JSON.parse(fs.readFileSync(colSeedFile, 'utf-8'));
        for (const c of collections) {
          await pool.query(
            'INSERT INTO collections (id, name, slug, description, cover_url, genre, is_active, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
            [c.id, c.name, c.slug, c.description || '', c.coverUrl || '', c.genre || 'Tamil', c.isActive !== false ? 1 : 0, c.sortOrder || 0]
          );
          if (Array.isArray(c.items)) {
            for (const it of c.items) {
              await pool.query(
                'INSERT INTO collection_items (id, collection_id, title, artist, original_url, stream_url, gdrive_file_id, duration_seconds, cover_url, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
                [it.id, c.id, it.title, it.artist || '', it.originalUrl, it.streamUrl, it.gdriveFileId || '', it.durationSeconds || 0, it.coverUrl || '', it.sortOrder || 0]
              );
            }
          }
        }
        console.log(`Seeded default collections into MySQL`);
      } catch (e) {
        console.error('Seeding collections error:', e.message);
      }
    }
  }

  // 7. Seed GDrive Auth row if empty
  const [gdRows] = await pool.query('SELECT COUNT(*) as cnt FROM gdrive_auth');
  if (gdRows[0].cnt === 0) {
    await pool.query('INSERT INTO gdrive_auth (id, is_connected) VALUES (?, ?)', ['default', 0]);
  }

  // 8. Seed Home Sections if empty / sync with categories
  await syncHomeSectionsWithCategories();
}

const DEFAULT_SPECIAL_HOME_SECTIONS = [
  {
    id: 'category_pills',
    sectionType: 'special',
    title: 'Quick Category Pills',
    subtitle: 'Horizontal category filter chips at top of Home',
    isVisible: true,
    displayOrder: 0
  },
  {
    id: 'featured_carousel',
    sectionType: 'special',
    title: 'Featured Hero Carousel',
    subtitle: 'Auto-scrolling featured stations showcase banner',
    isVisible: true,
    displayOrder: 1
  },
  {
    id: 'quick_picks',
    sectionType: 'special',
    title: 'Quick Picks Grid',
    subtitle: '2-column Spotify-style quick play stations',
    isVisible: true,
    displayOrder: 2
  },
  {
    id: 'recently_played',
    sectionType: 'special',
    title: 'Recently Played',
    subtitle: 'User personal listening history shelf',
    isVisible: true,
    displayOrder: 3
  },
  {
    id: 'favorites',
    sectionType: 'special',
    title: 'Your Favorites',
    subtitle: 'User starred favorite stations shelf',
    isVisible: true,
    displayOrder: 4
  }
];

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
  { id: 'tamil_fm', nameEn: 'Tamil FM', nameTa: 'தமிழ் FM', iconName: 'location_city', imageUrl: '', displayOrder: 1 },
  { id: 'my_playlists', nameEn: 'My Playlists', nameTa: 'My Playlists', iconName: 'album', imageUrl: '', displayOrder: 2 },
  { id: 'artists', nameEn: 'Artists', nameTa: 'கலைஞர்கள்', iconName: 'mic', imageUrl: '', displayOrder: 3 },
  { id: 'tamil_hits', nameEn: 'Tamil Hits', nameTa: 'தமிழ் ஹிட்ஸ்', iconName: 'music_note', imageUrl: '', displayOrder: 4 },
  { id: 'music_directors', nameEn: 'Music Directors', nameTa: 'இசையமைப்பாளர்கள்', iconName: 'music_note', imageUrl: '', displayOrder: 5 },
  { id: 'old_is_gold', nameEn: 'Old is Gold', nameTa: 'பழையவை என்றும் பொக்கிஷம்', iconName: 'music_note', imageUrl: '', displayOrder: 6 },
  { id: 'independent', nameEn: 'Independent', nameTa: 'சுயாதீன வானொலி', iconName: 'cell_tower', imageUrl: '', displayOrder: 7 },
  { id: 'comedy', nameEn: 'Comedy', nameTa: 'நகைச்சுவை', iconName: 'radio', imageUrl: '', displayOrder: 8 },
  { id: 'news', nameEn: 'News', nameTa: 'செய்திகள்', iconName: 'newspaper', imageUrl: '', displayOrder: 9 },
  { id: 'srilanka', nameEn: 'Ceylon', nameTa: 'இலங்கை', iconName: 'radio', imageUrl: '', displayOrder: 10 },
  { id: 'instrumental', nameEn: 'Instrumental', nameTa: 'இசைக்கருவி', iconName: 'music_note', imageUrl: '', displayOrder: 11 },
  { id: 'devotional', nameEn: 'Devotional', nameTa: 'பக்திப் பாடல்கள்', iconName: 'temple_hindu', imageUrl: '', displayOrder: 12 },
  { id: 'christian', nameEn: 'Christian', nameTa: 'கிறிஸ்தவர்', iconName: 'star', imageUrl: '', displayOrder: 13 },
  { id: 'muslim', nameEn: 'Muslim', nameTa: 'இசுலாமியர்', iconName: 'star', imageUrl: '', displayOrder: 14 }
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
      if (filter.visibleOnly) {
        query += ' AND (is_visible IS NULL OR is_visible = 1)';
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
        isVisible: r.is_visible === undefined || r.is_visible === null ? true : Boolean(r.is_visible),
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
        isVisible: s.isVisible !== false,
        views: s.views || 0,
        totalListenSeconds: Number(s.totalListenSeconds || 0),
        playCount: s.playCount || 0,
        sortOrder: s.sortOrder || 0
      }));
      if (filter.visibleOnly) {
        list = list.filter(s => s.isVisible !== false);
      }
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
    isVisible: r.is_visible === undefined || r.is_visible === null ? true : Boolean(r.is_visible),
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
      logo_url, stream_url, website_url, status, frequency, bitrate, is_featured, is_visible
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
    data.isFeatured ? 1 : 0,
    data.isVisible === false ? 0 : 1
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
      is_visible = COALESCE(?, is_visible),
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
    data.isVisible !== undefined ? (data.isVisible ? 1 : 0) : null,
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
      id, type, station_id, station_name, duration_seconds, device_id, device_model, os_version, platform
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  `, [
    id,
    event.type,
    event.stationId,
    event.stationName,
    event.durationSeconds || 0,
    event.deviceId || '',
    event.deviceModel || event.deviceName || '',
    event.osVersion || '',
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

async function getAnalyticsSummary(activeParam = 0) {
  const activeCount = typeof activeParam === 'object' ? (activeParam.count || 0) : Number(activeParam || 0);
  const activeListRaw = typeof activeParam === 'object' ? (activeParam.activeList || []) : [];

  if (pool) {
    try {
      // 1. Station Totals
      const [stationStats] = await pool.query(`
        SELECT
          COUNT(*) as total_stations,
          COALESCE(SUM(views), 0) as total_views,
          COALESCE(SUM(play_count), 0) as total_plays,
          COALESCE(SUM(total_listen_seconds), 0) as total_listen_seconds
        FROM stations
      `);

      // 2. Unique Devices / Listeners
      const [deviceStats] = await pool.query(`
        SELECT COUNT(DISTINCT device_id) as count
        FROM analytics_events
        WHERE device_id IS NOT NULL AND device_id != ''
      `);

      // 3. Last 24 Hours / Today Metrics
      const [todayStats] = await pool.query(`
        SELECT
          COUNT(*) as today_events,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as today_plays,
          COALESCE(SUM(CASE WHEN type = 'view' THEN 1 ELSE 0 END), 0) as today_views,
          COALESCE(SUM(duration_seconds), 0) as today_listen_seconds,
          COUNT(DISTINCT device_id) as today_devices
        FROM analytics_events
        WHERE created_at >= NOW() - INTERVAL 24 HOUR
      `);

      // 4. Top Stations by Listen Time
      const [topByListen] = await pool.query(`
        SELECT id, name, tamil_name, logo_url, category, total_listen_seconds, play_count, views
        FROM stations
        ORDER BY total_listen_seconds DESC, play_count DESC
        LIMIT 15
      `);

      // 5. Top Stations by Plays
      const [topByPlays] = await pool.query(`
        SELECT id, name, tamil_name, logo_url, category, total_listen_seconds, play_count, views
        FROM stations
        ORDER BY play_count DESC, views DESC
        LIMIT 15
      `);

      // 6. Top Stations by Views
      const [topByViews] = await pool.query(`
        SELECT id, name, tamil_name, logo_url, category, total_listen_seconds, play_count, views
        FROM stations
        ORDER BY views DESC, play_count DESC
        LIMIT 15
      `);

      // 7. Platforms Breakdown
      const [platformStats] = await pool.query(`
        SELECT platform, COUNT(*) as count
        FROM analytics_events
        WHERE platform IS NOT NULL AND platform != ''
        GROUP BY platform
        ORDER BY count DESC
      `);

      // 8. 7-Day Daily History Trends
      const [historyResult] = await pool.query(`
        SELECT
          DATE(created_at) as date,
          COUNT(*) as events,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as plays,
          COALESCE(SUM(CASE WHEN type = 'view' THEN 1 ELSE 0 END), 0) as views,
          COALESCE(SUM(duration_seconds), 0) as listen_seconds
        FROM analytics_events
        WHERE created_at >= NOW() - INTERVAL 7 DAY
        GROUP BY DATE(created_at)
        ORDER BY date ASC
      `);

      // 9. Recent Telemetry Events
      const [recentEvents] = await pool.query(`
        SELECT id, type, station_id as stationId, station_name as stationName,
               duration_seconds as durationSeconds, device_id as deviceId,
               device_model as deviceModel, os_version as osVersion,
               platform, created_at as timestamp
        FROM analytics_events
        ORDER BY created_at DESC
        LIMIT 40
      `);

      const totalSecs = Number(stationStats[0]?.total_listen_seconds || 0);
      const totalViews = Number(stationStats[0]?.total_views || 0);
      const totalPlays = Number(stationStats[0]?.total_plays || 0);
      const totalStations = Number(stationStats[0]?.total_stations || 0);
      const uniqueDevices = Number(deviceStats[0]?.count || 0);

      const todayPlays = Number(todayStats[0]?.today_plays || 0);
      const todayViews = Number(todayStats[0]?.today_views || 0);
      const todaySecs = Number(todayStats[0]?.today_listen_seconds || 0);
      const todayDevices = Number(todayStats[0]?.today_devices || 0);
      const todayEvents = Number(todayStats[0]?.today_events || 0);

      // Map active listener details with station metadata
      const allStationsList = await getAllStations();
      const stationMap = new Map(allStationsList.map(s => [s.id, s]));
      const activeSessions = activeListRaw.map(item => {
        const st = stationMap.get(item.stationId);
        return {
          deviceId: item.deviceId,
          deviceModel: item.deviceModel || '',
          osVersion: item.osVersion || '',
          stationId: item.stationId,
          secondsAgo: item.secondsAgo,
          stationName: st ? st.name : item.stationId,
          tamilName: st ? st.tamilName : '',
          logoUrl: st ? st.logoUrl : ''
        };
      });

      // Calculate total platform events for percentages
      const totalPlatformEvents = platformStats.reduce((acc, p) => acc + Number(p.count), 0);
      const platforms = platformStats.map(p => ({
        platform: p.platform || 'android',
        count: Number(p.count),
        percentage: totalPlatformEvents > 0 ? Math.round((Number(p.count) / totalPlatformEvents) * 100) : 0
      }));

      const mapStation = s => ({
        id: s.id,
        name: s.name,
        tamilName: s.tamil_name,
        logoUrl: s.logo_url || '',
        category: s.category || '',
        totalListenSeconds: Number(s.total_listen_seconds || 0),
        formattedTime: formatSeconds(Number(s.total_listen_seconds || 0)),
        playCount: Number(s.play_count || 0),
        views: Number(s.views || 0)
      });

      return {
        totalStations,
        totalViews,
        totalPlays,
        totalListenSeconds: totalSecs,
        formattedTotalListenTime: formatSeconds(totalSecs),
        uniqueDevices,
        activeListenersNow: activeCount,
        activeSessions,
        today: {
          events: todayEvents,
          plays: todayPlays,
          views: todayViews,
          listenSeconds: todaySecs,
          formattedTime: formatSeconds(todaySecs),
          devices: todayDevices
        },
        topStations: {
          byListen: topByListen.map(mapStation),
          byPlays: topByPlays.map(mapStation),
          byViews: topByViews.map(mapStation)
        },
        topByListenTime: topByListen.map(mapStation),
        platforms,
        history: historyResult.map(h => ({
          date: h.date instanceof Date ? h.date.toISOString().split('T')[0] : String(h.date).split('T')[0],
          events: Number(h.events || 0),
          plays: Number(h.plays || 0),
          views: Number(h.views || 0),
          listenSeconds: Number(h.listen_seconds || 0),
          formattedTime: formatSeconds(Number(h.listen_seconds || 0))
        })),
        recentEvents: recentEvents.map(e => ({
          id: e.id,
          type: e.type,
          stationId: e.stationId,
          stationName: e.stationName,
          durationSeconds: Number(e.durationSeconds || 0),
          formattedDuration: formatSeconds(Number(e.durationSeconds || 0)),
          deviceId: e.deviceId,
          deviceModel: e.deviceModel || '',
          osVersion: e.osVersion || '',
          platform: e.platform || 'android',
          timestamp: e.timestamp
        })),
        userChannelStats: await getUserChannelStats({ period: 'all', page: 1, pageSize: 10 })
      };
    } catch (err) {
      console.error('getAnalyticsSummary error:', err);
    }
  }

  const stations = await getAllStations();
  return {
    totalStations: stations.length,
    totalViews: 0,
    totalPlays: 0,
    totalListenSeconds: 0,
    formattedTotalListenTime: '0s',
    uniqueDevices: 0,
    activeListenersNow: activeCount,
    activeSessions: [],
    today: { events: 0, plays: 0, views: 0, listenSeconds: 0, formattedTime: '0s', devices: 0 },
    topStations: { byListen: [], byPlays: [], byViews: [] },
    topByListenTime: [],
    platforms: [],
    history: [],
    recentEvents: [],
    userChannelStats: { users: [], rows: [], totalUsers: 0, totalPairs: 0, page: 1, pageSize: 10, totalPages: 1 }
  };
}

function breakdownHMS(totalSeconds) {
  const s = Math.max(0, Math.floor(Number(totalSeconds) || 0));
  const hours = Math.floor(s / 3600);
  const minutes = Math.floor((s % 3600) / 60);
  const seconds = s % 60;
  const pad = n => String(n).padStart(2, '0');
  return {
    totalSeconds: s,
    hours,
    minutes,
    seconds,
    formattedHMS: `${hours}h ${pad(minutes)}m ${pad(seconds)}s`
  };
}

function formatDeviceTag(deviceId) {
  if (!deviceId) return 'Anonymous';
  const parts = String(deviceId).split('_');
  if (parts.length >= 3 && parts[parts.length - 1]) {
    return `Device #${parts[parts.length - 1]}`;
  }
  if (deviceId.length > 10) {
    return `Device …${deviceId.slice(-6)}`;
  }
  return String(deviceId);
}

async function getUserChannelStats({
  period = 'all',
  page = 1,
  pageSize = 10,
  search = '',
  stationId = 'all',
  sortBy = 'time',
  view = 'users'
} = {}) {
  const safePageSize = Math.min(Math.max(parseInt(pageSize, 10) || 10, 5), 50);
  const safePage = Math.max(parseInt(page, 10) || 1, 1);
  const offset = (safePage - 1) * safePageSize;

  if (!pool) {
    return {
      users: [],
      rows: [],
      totalUsers: 0,
      totalPairs: 0,
      page: safePage,
      pageSize: safePageSize,
      totalPages: 1
    };
  }

  try {
    let timeClause = '';
    if (period === '24h') {
      timeClause = 'AND created_at >= NOW() - INTERVAL 24 HOUR';
    } else if (period === '7d') {
      timeClause = 'AND created_at >= NOW() - INTERVAL 7 DAY';
    } else if (period === '30d') {
      timeClause = 'AND created_at >= NOW() - INTERVAL 30 DAY';
    }

    const params = [];
    let filterClause = '';

    if (stationId && stationId !== 'all') {
      filterClause += ' AND station_id = ?';
      params.push(stationId);
    }

    const cleanSearch = String(search || '').trim();
    if (cleanSearch) {
      filterClause += ' AND (device_id LIKE ? OR device_model LIKE ? OR station_name LIKE ? OR station_id LIKE ?)';
      const likeTerm = `%${cleanSearch}%`;
      params.push(likeTerm, likeTerm, likeTerm, likeTerm);
    }

    const orderExpr = sortBy === 'plays'
      ? 'total_plays DESC, total_seconds DESC'
      : (sortBy === 'recent'
        ? 'last_active DESC, total_seconds DESC'
        : 'total_seconds DESC, total_plays DESC');

    const allStationsList = await getAllStations();
    const stationMap = new Map(allStationsList.map(st => [st.id, st]));

    // 1. Flat User x Channel Paginated View (for table mode)
    if (view === 'table') {
      const [countRows] = await pool.query(`
        SELECT COUNT(*) as total FROM (
          SELECT device_id, station_id,
            COALESCE(SUM(CASE WHEN type = 'listen' THEN duration_seconds ELSE 0 END), 0) as total_seconds,
            COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as total_plays
          FROM analytics_events
          WHERE device_id IS NOT NULL AND device_id != '' ${timeClause} ${filterClause}
          GROUP BY device_id, station_id
          HAVING total_seconds > 0 OR total_plays > 0
        ) sub
      `, params);

      const totalPairs = Number(countRows[0]?.total || 0);
      const totalPages = Math.max(1, Math.ceil(totalPairs / safePageSize));

      const [rawRows] = await pool.query(`
        SELECT
          device_id,
          station_id,
          MAX(station_name) as station_name,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN duration_seconds ELSE 0 END), 0) as total_seconds,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as total_plays,
          COALESCE(SUM(CASE WHEN type = 'view' THEN 1 ELSE 0 END), 0) as view_count,
          MAX(platform) as platform,
          MAX(NULLIF(device_model, '')) as device_model,
          MAX(NULLIF(os_version, '')) as os_version,
          MAX(created_at) as last_active
        FROM analytics_events
        WHERE device_id IS NOT NULL AND device_id != '' ${timeClause} ${filterClause}
        GROUP BY device_id, station_id
        HAVING total_seconds > 0 OR total_plays > 0
        ORDER BY ${orderExpr}
        LIMIT ? OFFSET ?
      `, [...params, safePageSize, offset]);

      const rows = rawRows.map(r => {
        const secs = Number(r.total_seconds || 0);
        const hms = breakdownHMS(secs);
        const st = stationMap.get(r.station_id);
        return {
          deviceId: r.device_id,
          userLabel: formatDeviceTag(r.device_id),
          deviceModel: r.device_model || '',
          osVersion: r.os_version || '',
          platform: r.platform || 'android',
          stationId: r.station_id,
          stationName: st ? st.name : (r.station_name || r.station_id),
          tamilName: st ? st.tamilName : '',
          logoUrl: st ? st.logoUrl : '',
          playCount: Number(r.total_plays || 0),
          viewCount: Number(r.view_count || 0),
          ...hms,
          lastActive: r.last_active
        };
      });

      return {
        users: [],
        rows,
        totalUsers: totalPairs,
        totalPairs,
        page: safePage,
        pageSize: safePageSize,
        totalPages
      };
    }

    // 2. Paginated Grouped-By-User View (Master-Detail: scalable to 100k+ users!)
    const [userCountRes] = await pool.query(`
      SELECT COUNT(*) as total FROM (
        SELECT device_id,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN duration_seconds ELSE 0 END), 0) as total_seconds,
          COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as total_plays
        FROM analytics_events
        WHERE device_id IS NOT NULL AND device_id != '' ${timeClause} ${filterClause}
        GROUP BY device_id
        HAVING total_seconds > 0 OR total_plays > 0
      ) u
    `, params);

    const totalUsers = Number(userCountRes[0]?.total || 0);
    const totalPages = Math.max(1, Math.ceil(totalUsers / safePageSize));

    const [pagedUserRows] = await pool.query(`
      SELECT
        device_id,
        MAX(platform) as platform,
        MAX(NULLIF(device_model, '')) as device_model,
        MAX(NULLIF(os_version, '')) as os_version,
        COALESCE(SUM(CASE WHEN type = 'listen' THEN duration_seconds ELSE 0 END), 0) as total_seconds,
        COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as total_plays,
        COUNT(DISTINCT CASE WHEN type = 'listen' THEN station_id ELSE NULL END) as channel_count,
        MAX(created_at) as last_active
      FROM analytics_events
      WHERE device_id IS NOT NULL AND device_id != '' ${timeClause} ${filterClause}
      GROUP BY device_id
      HAVING total_seconds > 0 OR total_plays > 0
      ORDER BY ${orderExpr}
      LIMIT ? OFFSET ?
    `, [...params, safePageSize, offset]);

    if (!pagedUserRows || pagedUserRows.length === 0) {
      return {
        users: [],
        rows: [],
        totalUsers,
        totalPairs: 0,
        page: safePage,
        pageSize: safePageSize,
        totalPages
      };
    }

    // Fetch per-channel breakdown ONLY for the users on this current page
    const deviceIds = pagedUserRows.map(r => r.device_id);
    const placeholders = deviceIds.map(() => '?').join(',');
    const chParams = [...deviceIds];
    let chExtra = '';
    if (stationId && stationId !== 'all') {
      chExtra += ' AND station_id = ?';
      chParams.push(stationId);
    }

    const [channelRows] = await pool.query(`
      SELECT
        device_id,
        station_id,
        MAX(station_name) as station_name,
        COALESCE(SUM(CASE WHEN type = 'listen' THEN duration_seconds ELSE 0 END), 0) as total_seconds,
        COALESCE(SUM(CASE WHEN type = 'listen' THEN 1 ELSE 0 END), 0) as play_count,
        COALESCE(SUM(CASE WHEN type = 'view' THEN 1 ELSE 0 END), 0) as view_count,
        MAX(created_at) as last_active
      FROM analytics_events
      WHERE device_id IN (${placeholders}) ${timeClause} ${chExtra}
      GROUP BY device_id, station_id
      HAVING total_seconds > 0 OR play_count > 0
      ORDER BY total_seconds DESC, play_count DESC
    `, chParams);

    const channelsByDevice = new Map();
    for (const r of channelRows) {
      if (!channelsByDevice.has(r.device_id)) {
        channelsByDevice.set(r.device_id, []);
      }
      const secs = Number(r.total_seconds || 0);
      const hms = breakdownHMS(secs);
      const st = stationMap.get(r.station_id);
      channelsByDevice.get(r.device_id).push({
        stationId: r.station_id,
        stationName: st ? st.name : (r.station_name || r.station_id),
        tamilName: st ? st.tamilName : '',
        logoUrl: st ? st.logoUrl : '',
        playCount: Number(r.play_count || 0),
        viewCount: Number(r.view_count || 0),
        ...hms,
        lastActive: r.last_active
      });
    }

    const users = pagedUserRows.map(u => {
      const totalSecs = Number(u.total_seconds || 0);
      const hms = breakdownHMS(totalSecs);
      const chList = (channelsByDevice.get(u.device_id) || []).map(ch => ({
        ...ch,
        sharePercent: totalSecs > 0 ? Math.round((ch.totalSeconds / totalSecs) * 100) : 0
      }));
      return {
        deviceId: u.device_id,
        userLabel: formatDeviceTag(u.device_id),
        deviceModel: u.device_model || '',
        osVersion: u.os_version || '',
        platform: u.platform || 'android',
        ...hms,
        totalPlays: Number(u.total_plays || 0),
        channelCount: chList.length || Number(u.channel_count || 0),
        lastActive: u.last_active,
        topChannel: chList[0] ? chList[0].stationName : '',
        channels: chList
      };
    });

    return {
      users,
      rows: [],
      totalUsers,
      totalPairs: channelRows.length,
      page: safePage,
      pageSize: safePageSize,
      totalPages
    };
  } catch (err) {
    console.error('getUserChannelStats error:', err.message);
    return {
      users: [],
      rows: [],
      totalUsers: 0,
      totalPairs: 0,
      page: safePage,
      pageSize: safePageSize,
      totalPages: 1
    };
  }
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
          isVisible: r.is_visible === undefined || r.is_visible === null ? true : (r.is_visible !== 0 && r.is_visible !== false),
          displayOrder: r.display_order || 0
        }));
      }
    } catch (_) {}
  }
  return DEFAULT_CATEGORIES.map(c => ({ ...c, isVisible: true }));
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
    isVisible: r.is_visible === undefined || r.is_visible === null ? true : (r.is_visible !== 0 && r.is_visible !== false),
    displayOrder: r.display_order || 0
  };
}

async function addCategory(data) {
  if (!pool) return null;
  const id = data.id || (data.nameEn || data.name || '').toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
  const isVis = data.isVisible !== undefined ? (data.isVisible ? 1 : 0) : 1;
  await pool.query(
    'INSERT INTO categories (id, name_en, name_ta, icon_name, image_url, is_visible, display_order) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [
      id,
      data.nameEn || data.name || '',
      data.nameTa || data.tamilName || '',
      data.iconName || 'radio',
      data.imageUrl || '',
      isVis,
      data.displayOrder !== undefined ? parseInt(data.displayOrder, 10) : 0
    ]
  );

  // Sync to home_sections
  if (id !== 'all' && id !== 'chennai_fm') {
    try {
      const [maxRows] = await pool.query('SELECT COALESCE(MAX(display_order), 4) as max_order FROM home_sections');
      const nextOrder = (maxRows[0]?.max_order || 4) + 1;
      await pool.query(
        'INSERT IGNORE INTO home_sections (id, section_type, title, subtitle, is_visible, display_order) VALUES (?, ?, ?, ?, ?, ?)',
        [id, 'category', data.nameEn || data.name || id, data.nameTa || data.tamilName || '', isVis, nextOrder]
      );
    } catch (_) {}
  }

  return getCategoryById(id);
}

async function updateCategory(id, data) {
  if (!pool) return null;
  const isVisVal = data.isVisible !== undefined ? (data.isVisible ? 1 : 0) : null;
  await pool.query(`
    UPDATE categories SET
      name_en = COALESCE(?, name_en),
      name_ta = COALESCE(?, name_ta),
      icon_name = COALESCE(?, icon_name),
      image_url = COALESCE(?, image_url),
      is_visible = COALESCE(?, is_visible),
      display_order = COALESCE(?, display_order)
    WHERE id = ?
  `, [
    data.nameEn !== undefined ? data.nameEn : (data.name !== undefined ? data.name : null),
    data.nameTa !== undefined ? data.nameTa : (data.tamilName !== undefined ? data.tamilName : null),
    data.iconName !== undefined ? data.iconName : null,
    data.imageUrl !== undefined ? data.imageUrl : null,
    isVisVal,
    data.displayOrder !== undefined ? parseInt(data.displayOrder, 10) : null,
    id
  ]);

  // Sync title/subtitle to home_sections if present
  try {
    await pool.query(`
      UPDATE home_sections SET
        title = COALESCE(?, title),
        subtitle = COALESCE(?, subtitle)
      WHERE id = ? AND section_type = 'category'
    `, [
      data.nameEn !== undefined ? data.nameEn : (data.name !== undefined ? data.name : null),
      data.nameTa !== undefined ? data.nameTa : (data.tamilName !== undefined ? data.tamilName : null),
      id
    ]);
  } catch (_) {}

  return getCategoryById(id);
}

async function deleteCategory(id) {
  if (!pool) return false;
  const [res] = await pool.query('DELETE FROM categories WHERE id = ?', [id]);
  try {
    await pool.query('DELETE FROM home_sections WHERE id = ? AND section_type = ?', [id, 'category']);
  } catch (_) {}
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

// ==========================================
// HOME SCREEN SECTIONS SERVICE METHODS
// ==========================================

async function syncHomeSectionsWithCategories() {
  if (!pool) return;
  try {
    // 1. Ensure special top widgets exist
    const [existingRows] = await pool.query('SELECT id, display_order FROM home_sections');
    const existingIds = new Set(existingRows.map(r => r.id));

    for (const s of DEFAULT_SPECIAL_HOME_SECTIONS) {
      if (!existingIds.has(s.id)) {
        await pool.query(
          'INSERT IGNORE INTO home_sections (id, section_type, title, subtitle, is_visible, display_order) VALUES (?, ?, ?, ?, ?, ?)',
          [s.id, s.sectionType, s.title, s.subtitle, s.isVisible ? 1 : 0, s.displayOrder]
        );
        existingIds.add(s.id);
      }
    }

    // 2. Ensure all categories (except 'all' & 'chennai_fm') exist in home_sections
    const [catRows] = await pool.query('SELECT * FROM categories ORDER BY display_order ASC, name_en ASC');
    let maxOrder = existingRows.reduce((max, r) => Math.max(max, Number(r.display_order || 0)), 4);

    for (const c of catRows) {
      const normId = String(c.id || '').trim().toLowerCase();
      if (normId === 'all' || normId === 'chennai_fm') continue;

      if (!existingIds.has(c.id)) {
        maxOrder += 1;
        await pool.query(
          'INSERT IGNORE INTO home_sections (id, section_type, title, subtitle, is_visible, display_order) VALUES (?, ?, ?, ?, ?, ?)',
          [c.id, 'category', c.name_en || c.id, c.name_ta || '', 1, maxOrder]
        );
        existingIds.add(c.id);
      }
    }
  } catch (e) {
    console.error('syncHomeSectionsWithCategories error:', e.message);
  }
}

async function getHomeSections() {
  if (pool) {
    try {
      await syncHomeSectionsWithCategories();
      const [rows] = await pool.query('SELECT * FROM home_sections ORDER BY display_order ASC, title ASC');
      if (rows && rows.length > 0) {
        return rows.map(r => ({
          id: r.id,
          sectionType: r.section_type || 'category',
          title: r.title || r.id,
          subtitle: r.subtitle || '',
          isVisible: r.is_visible !== 0 && r.is_visible !== false,
          displayOrder: Number(r.display_order || 0)
        }));
      }
    } catch (e) {
      console.error('getHomeSections error:', e.message);
    }
  }
  return [
    ...DEFAULT_SPECIAL_HOME_SECTIONS,
    ...DEFAULT_CATEGORIES.filter(c => c.id !== 'all' && c.id !== 'chennai_fm').map((c, idx) => ({
      id: c.id,
      sectionType: 'category',
      title: c.nameEn,
      subtitle: c.nameTa || '',
      isVisible: true,
      displayOrder: 5 + idx
    }))
  ];
}

async function updateHomeSection(id, data) {
  if (!pool) return null;
  const isVisVal = data.isVisible !== undefined ? (data.isVisible ? 1 : 0) : null;
  await pool.query(`
    UPDATE home_sections SET
      title = COALESCE(?, title),
      subtitle = COALESCE(?, subtitle),
      is_visible = COALESCE(?, is_visible),
      display_order = COALESCE(?, display_order)
    WHERE id = ?
  `, [
    data.title !== undefined ? data.title : null,
    data.subtitle !== undefined ? data.subtitle : null,
    isVisVal,
    data.displayOrder !== undefined ? parseInt(data.displayOrder, 10) : null,
    id
  ]);
  const [rows] = await pool.query('SELECT * FROM home_sections WHERE id = ?', [id]);
  if (!rows[0]) return null;
  const r = rows[0];
  return {
    id: r.id,
    sectionType: r.section_type || 'category',
    title: r.title || r.id,
    subtitle: r.subtitle || '',
    isVisible: r.is_visible !== 0 && r.is_visible !== false,
    displayOrder: Number(r.display_order || 0)
  };
}

async function reorderHomeSections(orderedIds) {
  if (!Array.isArray(orderedIds) || orderedIds.length === 0) return false;
  if (pool) {
    try {
      const connection = await pool.getConnection();
      try {
        await connection.beginTransaction();
        for (let i = 0; i < orderedIds.length; i++) {
          await connection.query('UPDATE home_sections SET display_order = ? WHERE id = ?', [i, orderedIds[i]]);
        }
        await connection.commit();
      } catch (err) {
        await connection.rollback();
        console.error('MySQL reorderHomeSections transaction error:', err.message);
        return false;
      } finally {
        connection.release();
      }
    } catch (e) {
      console.error('MySQL pool reorderHomeSections error:', e.message);
      return false;
    }
  }
  return true;
}

async function resetHomeSections() {
  if (!pool) return false;
  try {
    await pool.query('DELETE FROM home_sections');
    await syncHomeSectionsWithCategories();
    return true;
  } catch (e) {
    console.error('resetHomeSections error:', e.message);
    return false;
  }
}

// ==========================================
// ADMIN AUTH SERVICE
// ==========================================
const AUTH_SECRET = process.env.JWT_SECRET || process.env.AUTH_SECRET || 'isai-paravai-super-secret-key-2026';

function generateAuthToken(user) {
  const payload = {
    id: user.id,
    username: user.username,
    role: user.role || 'admin',
    exp: Date.now() + 7 * 24 * 60 * 60 * 1000 // 7 days
  };
  const str = Buffer.from(JSON.stringify(payload)).toString('base64url');
  const signature = crypto.createHmac('sha256', AUTH_SECRET).update(str).digest('base64url');
  return `${str}.${signature}`;
}

function verifyAuthToken(token) {
  if (!token || typeof token !== 'string') return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const [data, sig] = parts;
  const expectedSig = crypto.createHmac('sha256', AUTH_SECRET).update(data).digest('base64url');
  if (sig !== expectedSig) return null;
  try {
    const payload = JSON.parse(Buffer.from(data, 'base64url').toString('utf8'));
    if (payload.exp && Date.now() > payload.exp) return null;
    return payload;
  } catch (_) {
    return null;
  }
}

async function verifyAdminLogin(username, password) {
  const adminUser = process.env.ADMIN_USER || 'admin';
  const adminPass = process.env.ADMIN_PASSWORD;

  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM admin_users WHERE username = ?', [username]);
      if (rows && rows.length > 0) {
        const u = rows[0];
        const computedHash = crypto.pbkdf2Sync(password, u.salt, 1000, 64, 'sha512').toString('hex');
        if (computedHash === u.password_hash) {
          const userObj = { id: u.id, username: u.username, role: u.role };
          const token = generateAuthToken(userObj);
          return { success: true, user: userObj, token };
        }
        // User exists in MySQL - password did not match. Reject immediately!
        return { success: false, message: 'Invalid admin username or password' };
      }
    } catch (e) {
      console.error('MySQL verifyAdminLogin error:', e.message);
    }
  }

  // Fallback check against env defaults ONLY IF MySQL is offline or admin_users is empty
  if (adminPass && username === adminUser && password === adminPass) {
    const userObj = { id: 'usr_admin', username: adminUser, role: 'admin' };
    const token = generateAuthToken(userObj);
    return { success: true, user: userObj, token };
  }

  return { success: false, message: 'Invalid admin username or password' };
}

async function updateAdminPassword(username, oldPassword, newPassword) {
  if (!newPassword || newPassword.length < 4) {
    return { success: false, message: 'New password must be at least 4 characters long' };
  }
  const loginCheck = await verifyAdminLogin(username, oldPassword);
  if (!loginCheck.success) {
    return { success: false, message: 'Current password is incorrect' };
  }
  if (pool) {
    try {
      const salt = crypto.randomBytes(16).toString('hex');
      const hash = crypto.pbkdf2Sync(newPassword, salt, 1000, 64, 'sha512').toString('hex');
      const [res] = await pool.query(
        'UPDATE admin_users SET password_hash = ?, salt = ? WHERE username = ?',
        [hash, salt, username]
      );
      if (res.affectedRows === 0) {
        await pool.query(
          'INSERT INTO admin_users (id, username, password_hash, salt, role) VALUES (?, ?, ?, ?, ?)',
          ['usr_' + Date.now().toString(36), username, hash, salt, 'admin']
        );
      }
      return { success: true, message: 'Password updated successfully' };
    } catch (e) {
      console.error('MySQL updateAdminPassword error:', e.message);
      return { success: false, message: 'Failed to update password in database: ' + e.message };
    }
  }
  return { success: true, message: 'Password updated successfully' };
}

// ==========================================
// COLLECTIONS SERVICE (MULTI-COLLECTION & M3U)
// ==========================================

function formatCollectionItem(r) {
  const lyricsFileId = r.lyrics_file_id || '';
  const lyricsText = r.lyrics_text || '';
  return {
    id: r.id,
    collectionId: r.collection_id,
    title: r.title,
    artist: r.artist || '',
    album: r.album || '',
    musicDirector: r.music_director || '',
    originalUrl: r.original_url,
    streamUrl: r.stream_url,
    gdriveFileId: r.gdrive_file_id || '',
    lyricsFileId,
    lyricsText,
    hasLyrics: Boolean(lyricsFileId || lyricsText.trim()),
    isGoogleDrive: Boolean(r.gdrive_file_id),
    durationSeconds: r.duration_seconds || 0,
    coverUrl: r.cover_url || '',
    sortOrder: r.sort_order || 0,
    createdAt: r.created_at
  };
}

function formatCollectionRow(r) {
  return {
    id: r.id,
    name: r.name,
    slug: r.slug,
    description: r.description || '',
    coverUrl: r.cover_url || '',
    genre: r.genre || 'Tamil',
    sourceUrl: r.source_url || '',
    driveFolderId: r.drive_folder_id || '',
    autoSync: r.auto_sync === undefined ? true : Boolean(r.auto_sync),
    lastSyncedAt: r.last_synced_at || null,
    isActive: Boolean(r.is_active),
    sortOrder: r.sort_order || 0,
    itemCount: r.item_count !== undefined ? (parseInt(r.item_count, 10) || 0) : undefined,
    createdAt: r.created_at
  };
}

async function getAllCollections(includeItems = false) {
  let collections = [];
  if (pool) {
    try {
      const [rows] = await pool.query(`
        SELECT c.*, COUNT(ci.id) as item_count 
        FROM collections c 
        LEFT JOIN collection_items ci ON c.id = ci.collection_id 
        GROUP BY c.id 
        ORDER BY c.sort_order ASC, c.created_at ASC
      `);
      collections = rows.map(formatCollectionRow);

      if (includeItems && collections.length > 0) {
        for (const col of collections) {
          const [items] = await pool.query(
            'SELECT * FROM collection_items WHERE collection_id = ? ORDER BY sort_order ASC, created_at ASC',
            [col.id]
          );
          col.items = items.map(formatCollectionItem);
        }
      }
      return collections;
    } catch (e) {
      console.error('MySQL getAllCollections error:', e.message);
    }
  }
  return collections;
}

async function getCollectionByIdOrSlug(idOrSlug, includeItems = true) {
  if (!pool) return null;
  try {
    const [rows] = await pool.query(
      'SELECT * FROM collections WHERE id = ? OR slug = ? LIMIT 1',
      [idOrSlug, idOrSlug]
    );
    if (!rows || rows.length === 0) return null;
    const r = rows[0];
    const col = formatCollectionRow(r);
    col.items = [];
    if (includeItems) {
      const [items] = await pool.query(
        'SELECT * FROM collection_items WHERE collection_id = ? ORDER BY sort_order ASC, created_at ASC',
        [r.id]
      );
      col.items = items.map(formatCollectionItem);
      col.itemCount = col.items.length;
    }
    return col;
  } catch (e) {
    console.error('MySQL getCollectionByIdOrSlug error:', e.message);
    return null;
  }
}

async function addCollection(data) {
  if (!pool) return null;
  const name = (data.name || '').trim();
  if (!name) throw new Error('Collection name is required');
  let slug = (data.slug || name).toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '') || ('col-' + Date.now());
  const id = data.id || ('col_' + Date.now() + '_' + Math.random().toString(36).substring(2, 6));

  // Ensure unique slug
  let finalSlug = slug;
  let counter = 1;
  while (true) {
    const [existing] = await pool.query('SELECT id FROM collections WHERE slug = ?', [finalSlug]);
    if (!existing || existing.length === 0) break;
    finalSlug = `${slug}-${counter++}`;
  }

  const [maxOrder] = await pool.query('SELECT MAX(sort_order) as m FROM collections');
  const sortOrder = data.sortOrder !== undefined ? parseInt(data.sortOrder, 10) : ((maxOrder[0].m || 0) + 1);

  await pool.query(
    'INSERT INTO collections (id, name, slug, description, cover_url, genre, source_url, drive_folder_id, auto_sync, last_synced_at, is_active, sort_order) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      id,
      name,
      finalSlug,
      data.description || '',
      data.coverUrl || '',
      data.genre || 'Tamil',
      data.sourceUrl || '',
      data.driveFolderId || '',
      data.autoSync !== false ? 1 : 0,
      data.lastSyncedAt || null,
      data.isActive !== false ? 1 : 0,
      sortOrder
    ]
  );
  return getCollectionByIdOrSlug(id, true);
}

async function updateCollection(id, data) {
  if (!pool) return null;
  const fields = [];
  const params = [];
  if (data.name !== undefined) { fields.push('name = ?'); params.push(data.name); }
  if (data.slug !== undefined) {
    let slug = data.slug.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '');
    fields.push('slug = ?'); params.push(slug);
  }
  if (data.description !== undefined) { fields.push('description = ?'); params.push(data.description); }
  if (data.coverUrl !== undefined) { fields.push('cover_url = ?'); params.push(data.coverUrl); }
  if (data.genre !== undefined) { fields.push('genre = ?'); params.push(data.genre); }
  if (data.sourceUrl !== undefined) { fields.push('source_url = ?'); params.push(data.sourceUrl); }
  if (data.driveFolderId !== undefined) { fields.push('drive_folder_id = ?'); params.push(data.driveFolderId); }
  if (data.autoSync !== undefined) { fields.push('auto_sync = ?'); params.push(data.autoSync ? 1 : 0); }
  if (data.lastSyncedAt !== undefined) { fields.push('last_synced_at = ?'); params.push(data.lastSyncedAt); }
  if (data.isActive !== undefined) { fields.push('is_active = ?'); params.push(data.isActive ? 1 : 0); }
  if (data.sortOrder !== undefined) { fields.push('sort_order = ?'); params.push(parseInt(data.sortOrder, 10)); }

  if (fields.length > 0) {
    params.push(id);
    await pool.query(`UPDATE collections SET ${fields.join(', ')} WHERE id = ?`, params);
  }
  return getCollectionByIdOrSlug(id, true);
}

async function deleteCollection(id) {
  if (!pool) return false;
  await pool.query('DELETE FROM collection_items WHERE collection_id = ?', [id]);
  const [res] = await pool.query('DELETE FROM collections WHERE id = ?', [id]);
  return res.affectedRows > 0;
}

async function reorderCollections(orderedIds) {
  if (!pool || !Array.isArray(orderedIds)) return false;
  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();
    for (let i = 0; i < orderedIds.length; i++) {
      await conn.query('UPDATE collections SET sort_order = ? WHERE id = ?', [i, orderedIds[i]]);
    }
    await conn.commit();
    return true;
  } catch (err) {
    await conn.rollback();
    console.error('reorderCollections error:', err.message);
    return false;
  } finally {
    conn.release();
  }
}

async function addCollectionItem(collectionId, itemData) {
  if (!pool) return null;
  const rawUrl = (itemData.url || itemData.streamUrl || itemData.originalUrl || '').trim();
  if (!rawUrl) throw new Error('Stream URL or Google Drive link is required');

  const gdriveFileId = extractDriveFileId(rawUrl) || '';
  const lyricsFileId = (itemData.lyricsFileId || (itemData.lyricsUrl ? extractDriveFileId(itemData.lyricsUrl) : '') || '').trim();
  const lyricsText = itemData.lyricsText !== undefined ? String(itemData.lyricsText) : '';
  let streamUrl = rawUrl;
  if (gdriveFileId) {
    streamUrl = `/api/drive/stream?id=${gdriveFileId}`;
  }

  const title = (itemData.title || (gdriveFileId ? `Drive Track ${gdriveFileId.substring(0, 6)}` : 'Audio Track')).trim();
  const artist = (itemData.artist || '').trim();
  const album = (itemData.album || '').trim();
  const musicDirector = (itemData.musicDirector || '').trim();
  const coverUrl = (itemData.coverUrl || '').trim();
  const id = itemData.id || ('itm_' + Date.now() + '_' + Math.random().toString(36).substring(2, 6));

  const [maxOrder] = await pool.query('SELECT MAX(sort_order) as m FROM collection_items WHERE collection_id = ?', [collectionId]);
  const sortOrder = itemData.sortOrder !== undefined ? parseInt(itemData.sortOrder, 10) : ((maxOrder[0].m || 0) + 1);

  await pool.query(`
    INSERT INTO collection_items (
      id, collection_id, title, artist, album, music_director, original_url, stream_url, gdrive_file_id, lyrics_file_id, lyrics_text, duration_seconds, cover_url, sort_order
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  `, [
    id,
    collectionId,
    title,
    artist,
    album,
    musicDirector,
    rawUrl,
    streamUrl,
    gdriveFileId,
    lyricsFileId,
    lyricsText,
    parseInt(itemData.durationSeconds, 10) || 0,
    coverUrl,
    sortOrder
  ]);

  const [row] = await pool.query('SELECT * FROM collection_items WHERE id = ?', [id]);
  return row[0] ? formatCollectionItem(row[0]) : null;
}

async function updateCollectionItem(collectionId, itemId, itemData) {
  if (!pool) return null;
  const fields = [];
  const params = [];
  if (itemData.title !== undefined) { fields.push('title = ?'); params.push(itemData.title); }
  if (itemData.artist !== undefined) { fields.push('artist = ?'); params.push(itemData.artist); }
  if (itemData.album !== undefined) { fields.push('album = ?'); params.push(itemData.album); }
  if (itemData.musicDirector !== undefined) { fields.push('music_director = ?'); params.push(itemData.musicDirector); }
  if (itemData.url !== undefined || itemData.originalUrl !== undefined) {
    const rawUrl = (itemData.url || itemData.originalUrl).trim();
    const gdriveFileId = extractDriveFileId(rawUrl) || '';
    const streamUrl = gdriveFileId ? `/api/drive/stream?id=${gdriveFileId}` : rawUrl;
    fields.push('original_url = ?', 'stream_url = ?', 'gdrive_file_id = ?');
    params.push(rawUrl, streamUrl, gdriveFileId);
  }
  if (itemData.lyricsFileId !== undefined) {
    fields.push('lyrics_file_id = ?');
    params.push(String(itemData.lyricsFileId || '').trim());
  } else if (itemData.lyricsUrl !== undefined) {
    const lid = extractDriveFileId(itemData.lyricsUrl) || '';
    fields.push('lyrics_file_id = ?');
    params.push(lid);
  }
  if (itemData.lyricsText !== undefined) {
    fields.push('lyrics_text = ?');
    params.push(String(itemData.lyricsText || ''));
  }
  if (itemData.coverUrl !== undefined) { fields.push('cover_url = ?'); params.push(itemData.coverUrl); }
  if (itemData.durationSeconds !== undefined) { fields.push('duration_seconds = ?'); params.push(parseInt(itemData.durationSeconds, 10) || 0); }
  if (itemData.sortOrder !== undefined) { fields.push('sort_order = ?'); params.push(parseInt(itemData.sortOrder, 10) || 0); }

  if (fields.length > 0) {
    params.push(itemId, collectionId);
    await pool.query(`UPDATE collection_items SET ${fields.join(', ')} WHERE id = ? AND collection_id = ?`, params);
  }
  const [row] = await pool.query('SELECT * FROM collection_items WHERE id = ?', [itemId]);
  return row[0] ? formatCollectionItem(row[0]) : null;
}

async function getCollectionItemById(itemId) {
  if (!pool || !itemId) return null;
  const [rows] = await pool.query('SELECT * FROM collection_items WHERE id = ? LIMIT 1', [itemId]);
  return rows[0] ? formatCollectionItem(rows[0]) : null;
}

async function getCollectionItemByTrackRef(trackRef) {
  if (!pool || !trackRef) return null;
  const trimmed = String(trackRef).trim();
  const driveId = extractDriveFileId(trimmed);
  if (driveId) {
    const [rows] = await pool.query(
      'SELECT * FROM collection_items WHERE gdrive_file_id = ? ORDER BY created_at DESC LIMIT 1',
      [driveId]
    );
    if (rows[0]) return formatCollectionItem(rows[0]);
  }
  let pathOnly = trimmed;
  try {
    const u = new URL(trimmed);
    pathOnly = `${u.pathname}${u.search}`;
  } catch (_) {}
  const [rows] = await pool.query(
    'SELECT * FROM collection_items WHERE stream_url = ? OR stream_url = ? OR original_url = ? LIMIT 1',
    [trimmed, pathOnly, trimmed]
  );
  return rows[0] ? formatCollectionItem(rows[0]) : null;
}

async function deleteCollectionItem(collectionId, itemId) {
  if (!pool) return false;
  const [res] = await pool.query('DELETE FROM collection_items WHERE id = ? AND collection_id = ?', [itemId, collectionId]);
  return res.affectedRows > 0;
}

async function syncCollectionTracks(collectionId, remoteTracks, options = {}) {
  if (!pool) return null;
  const { removeMissing = false, sourceUrl, driveFolderId } = options;

  const [existingRows] = await pool.query(
    'SELECT id, gdrive_file_id, lyrics_file_id, artist, album, music_director, stream_url, original_url, sort_order FROM collection_items WHERE collection_id = ?',
    [collectionId]
  );

  const existingByDriveId = new Map();
  const existingByUrl = new Map();
  let nextSortOrder = 0;

  for (const r of existingRows) {
    if (r.gdrive_file_id) existingByDriveId.set(r.gdrive_file_id, r);
    if (r.stream_url) existingByUrl.set(r.stream_url, r);
    if (r.original_url) existingByUrl.set(r.original_url, r);
    if ((r.sort_order || 0) >= nextSortOrder) {
      nextSortOrder = (r.sort_order || 0) + 1;
    }
  }

  const remoteDriveIds = new Set();
  const addedItems = [];
  let skipped = 0;
  let lyricsUpdated = 0;

  for (const track of (remoteTracks || [])) {
    const rawUrl = (track.url || track.streamUrl || track.originalUrl || '').trim();
    if (!rawUrl) continue;
    const gdriveFileId = (track.gdriveFileId || extractDriveFileId(rawUrl) || '').trim();
    const streamUrl = gdriveFileId ? `/api/drive/stream?id=${gdriveFileId}` : rawUrl;
    if (gdriveFileId) remoteDriveIds.add(gdriveFileId);

    const existingMatch =
      (gdriveFileId && existingByDriveId.get(gdriveFileId)) ||
      existingByUrl.get(streamUrl) ||
      existingByUrl.get(rawUrl);

    if (existingMatch) {
      const updateCols = [];
      const updateVals = [];
      const remoteLyricsId = (track.lyricsFileId || '').trim();
      if (remoteLyricsId && existingMatch.lyrics_file_id !== remoteLyricsId) {
        updateCols.push('lyrics_file_id = ?');
        updateVals.push(remoteLyricsId);
        existingMatch.lyrics_file_id = remoteLyricsId;
        lyricsUpdated++;
      }
      if (!existingMatch.artist && track.artist) {
        updateCols.push('artist = ?');
        updateVals.push(String(track.artist).trim());
        existingMatch.artist = track.artist;
      }
      if (track.album && (!existingMatch.album || existingMatch.album !== track.album)) {
        updateCols.push('album = ?');
        updateVals.push(String(track.album).trim());
        existingMatch.album = track.album;
      }
      if (!existingMatch.music_director && track.musicDirector) {
        updateCols.push('music_director = ?');
        updateVals.push(String(track.musicDirector).trim());
        existingMatch.music_director = track.musicDirector;
      }
      if (updateCols.length > 0) {
        updateVals.push(existingMatch.id);
        await pool.query(`UPDATE collection_items SET ${updateCols.join(', ')} WHERE id = ?`, updateVals);
      }
      skipped++;
      continue;
    }

    const inserted = await addCollectionItem(collectionId, {
      ...track,
      originalUrl: rawUrl,
      streamUrl,
      sortOrder: nextSortOrder++
    });
    if (inserted) {
      addedItems.push(inserted);
      const rowRef = { id: inserted.id, lyrics_file_id: inserted.lyricsFileId || '' };
      if (gdriveFileId) existingByDriveId.set(gdriveFileId, rowRef);
      existingByUrl.set(streamUrl, rowRef);
      existingByUrl.set(rawUrl, rowRef);
    }
  }

  let removed = 0;
  if (removeMissing && remoteDriveIds.size > 0) {
    for (const r of existingRows) {
      if (r.gdrive_file_id && !remoteDriveIds.has(r.gdrive_file_id)) {
        const [delRes] = await pool.query(
          'DELETE FROM collection_items WHERE id = ? AND collection_id = ?',
          [r.id, collectionId]
        );
        if (delRes.affectedRows > 0) removed++;
      }
    }
  }

  const updateFields = ['last_synced_at = CURRENT_TIMESTAMP'];
  const updateParams = [];
  if (sourceUrl !== undefined) { updateFields.push('source_url = ?'); updateParams.push(sourceUrl); }
  if (driveFolderId !== undefined) { updateFields.push('drive_folder_id = ?'); updateParams.push(driveFolderId); }
  updateParams.push(collectionId);
  await pool.query(`UPDATE collections SET ${updateFields.join(', ')} WHERE id = ?`, updateParams);

  const updatedCol = await getCollectionByIdOrSlug(collectionId, true);
  return {
    added: addedItems.length,
    skipped,
    removed,
    lyricsUpdated,
    addedItems,
    totalTracks: updatedCol ? updatedCol.items.length : (existingRows.length + addedItems.length - removed),
    collection: updatedCol
  };
}

async function reorderCollectionItems(collectionId, orderedIds) {
  if (!pool || !Array.isArray(orderedIds)) return false;
  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();
    for (let i = 0; i < orderedIds.length; i++) {
      await conn.query('UPDATE collection_items SET sort_order = ? WHERE id = ? AND collection_id = ?', [i, orderedIds[i], collectionId]);
    }
    await conn.commit();
    return true;
  } catch (err) {
    await conn.rollback();
    console.error('reorderCollectionItems error:', err.message);
    return false;
  } finally {
    conn.release();
  }
}

async function generateCollectionM3U(idOrSlug, baseUrl = '') {
  const col = await getCollectionByIdOrSlug(idOrSlug, true);
  if (!col) return null;

  const cleanBase = baseUrl.replace(/\/+$/, '');
  let m3u = `#EXTM3U\n`;
  m3u += `#PLAYLIST:${col.name}\n`;
  if (col.description) m3u += `#COMMENT:${col.description.replace(/\r?\n/g, ' ')}\n`;

  for (const item of (col.items || [])) {
    let playUrl = item.streamUrl;
    if (playUrl.startsWith('/')) {
      playUrl = `${cleanBase}${playUrl}`;
    }
    const cleanAttr = s => String(s || '').replace(/"/g, "'").replace(/\r?\n/g, ' ').trim();
    const logoAttr = (item.coverUrl || col.coverUrl) ? ` tvg-logo="${cleanAttr(item.coverUrl || col.coverUrl)}"` : '';
    const groupAttr = ` group-title="${cleanAttr(col.name)}"`;
    const albumAttr = item.album ? ` album="${cleanAttr(item.album)}"` : '';
    const artistAttr = item.artist ? ` tvg-name="${cleanAttr(`${item.artist} - ${item.title}`)}" artist="${cleanAttr(item.artist)}"` : '';
    const musicDirAttr = item.musicDirector ? ` music-director="${cleanAttr(item.musicDirector)}"` : '';
    const lyricsAttr = (item.lyricsFileId || (item.lyricsText && item.lyricsText.trim()))
      ? ` lyrics-url="${cleanBase}/api/drive/lyrics?itemId=${item.id}"`
      : '';
    const duration = item.durationSeconds > 0 ? item.durationSeconds : -1;
    const displayName = item.artist ? `${item.artist} - ${item.title}` : item.title;

    m3u += `#EXTINF:${duration}${logoAttr}${groupAttr}${albumAttr}${artistAttr}${musicDirAttr}${lyricsAttr},${displayName}\n`;
    m3u += `${playUrl}\n`;
  }
  return m3u;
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

// ==========================================
// GOOGLE DRIVE AUTH & TOKEN PERSISTENCE
// ==========================================
async function getGDriveConfig() {
  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM gdrive_auth WHERE id = ?', ['default']);
      if (rows && rows.length > 0) {
        const r = rows[0];
        return {
          clientId: r.client_id || process.env.GOOGLE_CLIENT_ID || '',
          hasClientSecret: Boolean(r.client_secret || process.env.GOOGLE_CLIENT_SECRET),
          apiKey: r.api_key || process.env.GOOGLE_API_KEY || '',
          accountEmail: r.account_email || '',
          isConnected: Boolean(r.is_connected),
          tokenExpiry: Number(r.token_expiry) || 0,
          updatedAt: r.updated_at
        };
      }
    } catch (e) {
      console.error('MySQL getGDriveConfig error:', e.message);
    }
  }
  return {
    clientId: process.env.GOOGLE_CLIENT_ID || '',
    hasClientSecret: Boolean(process.env.GOOGLE_CLIENT_SECRET),
    apiKey: process.env.GOOGLE_API_KEY || '',
    accountEmail: '',
    isConnected: false,
    tokenExpiry: 0
  };
}

async function getGDriveRawTokens() {
  if (pool) {
    try {
      const [rows] = await pool.query('SELECT * FROM gdrive_auth WHERE id = ?', ['default']);
      if (rows && rows.length > 0) {
        const r = rows[0];
        return {
          clientId: r.client_id || process.env.GOOGLE_CLIENT_ID || '',
          clientSecret: r.client_secret || process.env.GOOGLE_CLIENT_SECRET || '',
          apiKey: r.api_key || process.env.GOOGLE_API_KEY || '',
          accessToken: r.access_token || '',
          refreshToken: r.refresh_token || '',
          tokenExpiry: Number(r.token_expiry) || 0,
          accountEmail: r.account_email || '',
          isConnected: Boolean(r.is_connected)
        };
      }
    } catch (e) {
      console.error('MySQL getGDriveRawTokens error:', e.message);
    }
  }
  return {
    clientId: process.env.GOOGLE_CLIENT_ID || '',
    clientSecret: process.env.GOOGLE_CLIENT_SECRET || '',
    apiKey: process.env.GOOGLE_API_KEY || '',
    accessToken: '',
    refreshToken: '',
    tokenExpiry: 0,
    accountEmail: '',
    isConnected: false
  };
}

async function saveGDriveConfig(data) {
  if (!pool) return false;
  const updates = [];
  const params = [];
  if (data.clientId !== undefined) { updates.push('client_id = ?'); params.push(data.clientId.trim()); }
  if (data.clientSecret !== undefined && data.clientSecret.trim() !== '') {
    updates.push('client_secret = ?'); params.push(data.clientSecret.trim());
  }
  if (data.apiKey !== undefined) { updates.push('api_key = ?'); params.push(data.apiKey.trim()); }

  if (updates.length > 0) {
    params.push('default');
    await pool.query(`UPDATE gdrive_auth SET ${updates.join(', ')} WHERE id = ?`, params);
  }
  return getGDriveConfig();
}

async function saveGDriveTokens(tokens) {
  if (!pool) return false;
  const updates = [
    'access_token = ?',
    'refresh_token = COALESCE(?, refresh_token)',
    'token_expiry = ?',
    'account_email = ?',
    'is_connected = 1'
  ];
  const params = [
    tokens.accessToken,
    tokens.refreshToken || null,
    tokens.tokenExpiry || 0,
    tokens.accountEmail || '',
    'default'
  ];
  await pool.query(`UPDATE gdrive_auth SET ${updates.join(', ')} WHERE id = ?`, params);
  return getGDriveConfig();
}

async function updateGDriveAccessToken(accessToken, tokenExpiry) {
  if (!pool) return false;
  await pool.query(
    'UPDATE gdrive_auth SET access_token = ?, token_expiry = ? WHERE id = ?',
    [accessToken, tokenExpiry, 'default']
  );
  return true;
}

async function disconnectGDrive() {
  if (!pool) return false;
  await pool.query(`
    UPDATE gdrive_auth SET
      access_token = '',
      refresh_token = '',
      token_expiry = 0,
      account_email = '',
      is_connected = 0
    WHERE id = ?
  `, ['default']);
  return true;
}

// ==========================================
// PERSISTENT MEDIA ASSETS (MySQL BLOB CACHE)
// ==========================================
async function saveMediaAsset({ filename, contentType, data, width = 0, height = 0, etag = '' }) {
  if (!pool || !filename || !data) return false;
  await pool.query(`
    INSERT INTO media_assets (filename, content_type, size_bytes, width, height, data, etag)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON DUPLICATE KEY UPDATE
      content_type = VALUES(content_type),
      size_bytes = VALUES(size_bytes),
      width = VALUES(width),
      height = VALUES(height),
      data = VALUES(data),
      etag = VALUES(etag)
  `, [filename, contentType || 'image/jpeg', data.length, width || 0, height || 0, data, etag || '']);
  return true;
}

async function getMediaAsset(filename) {
  if (!pool || !filename) return null;
  const cleanName = String(filename).trim();
  if (!cleanName) return null;

  const [rows] = await pool.query(
    'SELECT filename, content_type, size_bytes, width, height, data, etag FROM media_assets WHERE filename = ? LIMIT 1',
    [cleanName]
  );
  if (rows.length > 0) return rows[0];

  // Fallback: match by original filename suffix if prefixed with migration timestamp
  const suffixMatch = cleanName.match(/^\d+_(.+)$/);
  if (suffixMatch) {
    const [altRows] = await pool.query(
      'SELECT filename, content_type, size_bytes, width, height, data, etag FROM media_assets WHERE filename = ? OR filename LIKE ? LIMIT 1',
      [suffixMatch[1], `%_${suffixMatch[1]}`]
    );
    if (altRows.length > 0) return altRows[0];
  }
  return null;
}

// ==========================================
// IN-APP USER RATINGS & REVIEWS
// ==========================================
async function addAppReview(data) {
  const id = `rev_${Date.now()}_${Math.random().toString(36).slice(2, 7)}`;
  const rating = Math.min(5, Math.max(1, parseInt(data.rating, 10) || 5));
  const reviewText = String(data.reviewText || '').trim().slice(0, 2000);
  const userName = String(data.userName || '').trim().slice(0, 120);
  const deviceId = String(data.deviceId || '').trim().slice(0, 128);
  const deviceModel = String(data.deviceModel || '').trim().slice(0, 160);
  const appVersion = String(data.appVersion || '').trim().slice(0, 32);

  await pool.query(
    `INSERT INTO app_reviews (id, rating, review_text, user_name, device_id, device_model, app_version)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
    [id, rating, reviewText, userName, deviceId, deviceModel, appVersion]
  );

  return {
    id,
    rating,
    reviewText,
    userName,
    deviceId,
    deviceModel,
    appVersion,
    createdAt: new Date().toISOString()
  };
}

async function getAppReviews(limit = 100) {
  const safeLimit = Math.min(500, Math.max(1, parseInt(limit, 10) || 100));
  const [rows] = await pool.query(
    `SELECT id, rating, review_text, user_name, device_id, device_model, app_version, created_at
     FROM app_reviews
     ORDER BY created_at DESC
     LIMIT ?`,
    [safeLimit]
  );
  const [statsRows] = await pool.query(
    'SELECT COUNT(*) AS totalCount, COALESCE(AVG(rating), 0) AS averageRating FROM app_reviews'
  );
  const stats = statsRows[0] || { totalCount: 0, averageRating: 0 };
  return {
    totalCount: Number(stats.totalCount || 0),
    averageRating: Number(Number(stats.averageRating || 0).toFixed(2)),
    reviews: rows.map(r => ({
      id: r.id,
      rating: Number(r.rating),
      reviewText: r.review_text || '',
      userName: r.user_name || '',
      deviceId: r.device_id || '',
      deviceModel: r.device_model || '',
      appVersion: r.app_version || '',
      createdAt: r.created_at
    }))
  };
}

async function deleteAppReview(id) {
  const [res] = await pool.query('DELETE FROM app_reviews WHERE id = ?', [id]);
  return res.affectedRows > 0;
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
  // Home Sections
  getHomeSections,
  updateHomeSection,
  reorderHomeSections,
  resetHomeSections,
  recordAnalyticsEvent,
  getAnalyticsSummary,
  getUserChannelStats,
  // Auth
  generateAuthToken,
  verifyAuthToken,
  verifyAdminLogin,
  updateAdminPassword,
  // Collections & M3U
  getAllCollections,
  getCollectionByIdOrSlug,
  addCollection,
  updateCollection,
  deleteCollection,
  reorderCollections,
  addCollectionItem,
  updateCollectionItem,
  deleteCollectionItem,
  getCollectionItemById,
  getCollectionItemByTrackRef,
  reorderCollectionItems,
  syncCollectionTracks,
  generateCollectionM3U,
  // Google Drive Auth
  getGDriveConfig,
  getGDriveRawTokens,
  saveGDriveConfig,
  saveGDriveTokens,
  updateGDriveAccessToken,
  disconnectGDrive,
  // Media Assets
  saveMediaAsset,
  getMediaAsset,
  // App Reviews
  addAppReview,
  getAppReviews,
  deleteAppReview,
  getPool: () => pool
};
