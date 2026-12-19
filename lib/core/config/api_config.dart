class ApiConfig {
  ApiConfig._();

  // Production Vercel live backend URL
  static const String productionBaseUrl =
      'https://sage-lightyellow-antelope-42.hostingersite.com';

  // Load from environment variable (supplied via --dart-define or --dart-define-from-file=.env)
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  // Default backend URL:
  // - If provided via --dart-define-from-file=.env (or --dart-define=API_BASE_URL=...), use that
  // - Otherwise, defaults to live production server (https://isaiparavaifm.vercel.app)
  //   so plain `flutter run` and release APKs always connect to your live Vercel backend!
  static String get defaultBaseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl;
    }
    return productionBaseUrl;
  }

  // Runtime configurable base URL (can be overridden with LAN IP or production server)
  static String baseUrl = defaultBaseUrl;

  static String get stationsUrl => '$baseUrl/api/stations';
  static String get categoriesUrl => '$baseUrl/api/categories';
  static String get configUrl => '$baseUrl/api/config';
  static String get realtimeUrl => '$baseUrl/api/realtime';
  static String get brandingUrl => '$baseUrl/api/branding';
  static String get themeUrl => '$baseUrl/api/theme';
  static String get analyticsTrackUrl => '$baseUrl/api/analytics/track';
  static String get analyticsHeartbeatUrl => '$baseUrl/api/analytics/heartbeat';
  static String get analyticsSummaryUrl => '$baseUrl/api/analytics/summary';
  static String get reviewsUrl => '$baseUrl/api/reviews';
}
