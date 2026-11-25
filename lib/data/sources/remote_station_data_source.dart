import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config.dart';
import '../models/radio_station.dart';
import 'station_data_source.dart';

class RemoteStationDataSource implements StationDataSource {
  final http.Client _client;
  static const String _cacheKey = 'cached_remote_stations_v1';

  RemoteStationDataSource({http.Client? client}) : _client = client ?? http.Client();

  @override
  Future<List<RadioStation>> getStations() async {
    // 1. Attempt to fetch dynamic station list from the web backend
    try {
      final uri = Uri.parse(ApiConfig.stationsUrl);
      final response = await _client.get(uri).timeout(const Duration(seconds: 4));

      if (response.statusCode == 200) {
        final contentType = response.headers['content-type'] ?? '';
        if (contentType.contains('application/json')) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded is Map<String, dynamic> && decoded.containsKey('stations')) {
            final list = (decoded['stations'] as List<dynamic>)
                .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
                .toList();

            if (list.isNotEmpty) {
              // Save to offline persistent cache
              _saveToCache(response.body);
              return list;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Backend fetch notice (falling back to cache/local): $e');
    }

    // 2. Fallback to cached stations if network is offline or server unreachable
    final cached = await _loadFromCache();
    if (cached.isNotEmpty) {
      return cached;
    }

    // 3. Ultimate offline fallback: bundled curated station list
    return LocalStationDataSource().getStations();
  }

  Future<void> _saveToCache(String rawJson) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, rawJson);
    } catch (_) {
      // Ignore cache write errors
    }
  }

  Future<List<RadioStation>> _loadFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> && decoded.containsKey('stations')) {
          return (decoded['stations'] as List<dynamic>)
              .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      }
    } catch (_) {
      // Fallback
    }
    return [];
  }
}
