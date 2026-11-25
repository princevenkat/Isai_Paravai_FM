import 'dart:io';
import 'package:flutter/foundation.dart';

class ApiConfig {
  ApiConfig._();

  // Default development backend URLs:
  // - Android Emulator maps host localhost to 10.0.2.2
  // - iOS Simulator & Web & Desktop use localhost
  static String get defaultBaseUrl {
    if (kIsWeb) {
      return 'http://localhost:3000';
    }
    if (Platform.isAndroid) {
      return 'http://10.0.2.2:3000';
    }
    return 'http://localhost:3000';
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
}
