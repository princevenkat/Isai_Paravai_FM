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

  Future<List<RadioStation>>? _inFlightFetch;
  List<RadioStation>? _memoryCache;
  DateTime? _lastRemoteFetchAt;
  String? _lastRawJson;

  RemoteStationDataSource({http.Client? client})
      : _client = client ?? http.Client();

  @override
  Future<List<RadioStation>> getStations({
    bool forceRefresh = false,
    void Function(List<RadioStation> freshStations)? onBackgroundRefresh,
  }) async {
    // 1. Return in-memory cache immediately if fresh (< 2 min) and not forced
    if (!forceRefresh &&
        _memoryCache != null &&
        _memoryCache!.isNotEmpty &&
        _lastRemoteFetchAt != null &&
        DateTime.now().difference(_lastRemoteFetchAt!).inSeconds < 120) {
      return _memoryCache!;
    }

    // 2. Cache-first: return SharedPreferences cache immediately for instant UI,
    //    then refresh from backend in the background if stale.
    if (!forceRefresh) {
      final cached = _memoryCache ?? await _loadFromCache();
      if (cached.isNotEmpty) {
        _memoryCache = cached;
        final isStale = _lastRemoteFetchAt == null ||
            DateTime.now().difference(_lastRemoteFetchAt!).inSeconds >= 60;
        if (isStale) {
          _refreshInBackground(onBackgroundRefresh);
        }
        return cached;
      }
    }

    // 3. Cold start with empty cache or explicit forceRefresh: fetch remote
    final remote = await _fetchRemoteDeduplicated();
    if (remote.isNotEmpty) {
      return remote;
    }

    // 4. Fallback to cached or bundled stations if offline
    final cached = _memoryCache ?? await _loadFromCache();
    if (cached.isNotEmpty) {
      return cached;
    }
    return LocalStationDataSource().getStations();
  }

  void _refreshInBackground(
    void Function(List<RadioStation> freshStations)? onBackgroundRefresh,
  ) {
    _fetchRemoteDeduplicated().then((fresh) {
      if (fresh.isNotEmpty && onBackgroundRefresh != null) {
        onBackgroundRefresh(fresh);
      }
    }).catchError((_) {});
  }

  Future<List<RadioStation>> _fetchRemoteDeduplicated() {
    if (_inFlightFetch != null) return _inFlightFetch!;

    final future = _fetchRemoteInternal().whenComplete(() {
      _inFlightFetch = null;
    });
    _inFlightFetch = future;
    return future;
  }

  Future<List<RadioStation>> _fetchRemoteInternal() async {
    try {
      final uri = Uri.parse(ApiConfig.stationsUrl);
      final response =
          await _client.get(uri).timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        final contentType = response.headers['content-type'] ?? '';
        if (contentType.contains('application/json')) {
          final rawStr = utf8.decode(response.bodyBytes);
          final decoded = jsonDecode(rawStr);
          if (decoded is Map<String, dynamic> &&
              decoded.containsKey('stations')) {
            final list = (decoded['stations'] as List<dynamic>)
                .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
                .toList();

            if (list.isNotEmpty) {
              _memoryCache = list;
              _lastRemoteFetchAt = DateTime.now();
              if (_lastRawJson != rawStr) {
                _lastRawJson = rawStr;
                _saveToCache(rawStr);
              }
              return list;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Backend fetch notice (falling back to cache/local): $e');
    }
    return const [];
  }

  Future<void> _saveToCache(String rawJson) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, rawJson);
    } catch (_) {}
  }

  Future<List<RadioStation>> _loadFromCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        _lastRawJson = raw;
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic> &&
            decoded.containsKey('stations')) {
          return (decoded['stations'] as List<dynamic>)
              .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }
}
