import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config.dart';
import '../../data/models/radio_station.dart';

class AnalyticsService {
  AnalyticsService._();
  static final AnalyticsService instance = AnalyticsService._();

  static const String _deviceIdKey = 'user_analytics_device_id';
  static const String _deviceModelKey = 'user_analytics_device_model';
  static const String _offlineQueueKey = 'user_analytics_offline_queue';
  static const MethodChannel _deviceInfoChannel =
      MethodChannel('com.tamilradio.isai.fmradio/device_info');

  final http.Client _httpClient = http.Client();
  String? _deviceId;
  String _deviceModel = '';
  String _osVersion = '';
  RadioStation? _activeListeningStation;
  DateTime? _listeningStartTime;
  Timer? _heartbeatTimer;
  bool _isFlushingQueue = false;
  String? _lastViewedStationId;
  DateTime? _lastViewedAt;

  /// Initializes the service and loads or generates device ID & mobile model
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _deviceId = prefs.getString(_deviceIdKey);
      if (_deviceId == null || _deviceId!.isEmpty) {
        final rand = Random().nextInt(999999).toString().padLeft(6, '0');
        _deviceId = 'client_${DateTime.now().millisecondsSinceEpoch}_$rand';
        await prefs.setString(_deviceIdKey, _deviceId!);
      }

      _deviceModel = prefs.getString(_deviceModelKey) ?? '';
      await _loadNativeDeviceInfo(prefs);

      // Attempt to flush any previously queued offline events
      flushOfflineQueue();
    } catch (e) {
      debugPrint('Analytics init error: $e');
    }
  }

  Future<void> _loadNativeDeviceInfo(SharedPreferences prefs) async {
    try {
      if (!kIsWeb && Platform.isAndroid) {
        final info = await _deviceInfoChannel.invokeMethod<Map<dynamic, dynamic>>(
          'getDeviceInfo',
        );
        if (info != null) {
          final model = (info['deviceModel'] as String? ?? '').trim();
          final os = (info['osVersion'] as String? ?? '').trim();
          if (model.isNotEmpty) {
            _deviceModel = model;
            await prefs.setString(_deviceModelKey, _deviceModel);
          }
          if (os.isNotEmpty) {
            _osVersion = os;
          }
        }
      } else if (!kIsWeb && Platform.isIOS) {
        _deviceModel = 'Apple iOS';
        _osVersion = Platform.operatingSystemVersion;
      } else if (kIsWeb) {
        _deviceModel = 'Web Browser';
      }
    } catch (e) {
      debugPrint('Device info notice: $e');
    }
  }

  String get deviceId => _deviceId ?? 'anonymous_mobile_client';
  String get deviceModel => _deviceModel;

  String get _platformName {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'desktop';
  }

  /// Track when a station is viewed / tapped by the user (deduplicated within 10s)
  Future<void> trackStationView(RadioStation station) async {
    final now = DateTime.now();
    if (_lastViewedStationId == station.id &&
        _lastViewedAt != null &&
        now.difference(_lastViewedAt!).inSeconds < 10) {
      return;
    }
    _lastViewedStationId = station.id;
    _lastViewedAt = now;

    final payload = {
      'type': 'view',
      'stationId': station.id,
      'stationName': station.name,
      'deviceId': deviceId,
      'deviceModel': _deviceModel,
      'osVersion': _osVersion,
      'platform': _platformName,
      'timestamp': now.toUtc().toIso8601String(),
    };
    await _sendOrQueueEvent(payload);
  }

  /// Call when audio begins playing
  void startListening(RadioStation station) {
    // If previously listening to another station without stopping, commit that session
    if (_activeListeningStation != null && _activeListeningStation!.id != station.id) {
      stopListening();
    }

    _activeListeningStation = station;
    _listeningStartTime = DateTime.now();

    // Start periodic 60-second heartbeat to reduce battery & network wakeups
    _heartbeatTimer?.cancel();
    _sendHeartbeat(station.id);
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (_activeListeningStation != null) {
        _sendHeartbeat(_activeListeningStation!.id);
      }
    });
  }

  /// Call when audio pauses, stops, errors, or switches stations
  Future<void> stopListening() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    final station = _activeListeningStation;
    final startTime = _listeningStartTime;

    _activeListeningStation = null;
    _listeningStartTime = null;

    if (station == null || startTime == null) return;

    final durationSeconds = DateTime.now().difference(startTime).inSeconds;
    // Log listen duration if user listened for at least 3 seconds
    if (durationSeconds >= 3) {
      final payload = {
        'type': 'listen',
        'stationId': station.id,
        'stationName': station.name,
        'durationSeconds': durationSeconds,
        'deviceId': deviceId,
        'deviceModel': _deviceModel,
        'osVersion': _osVersion,
        'platform': _platformName,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };
      await _sendOrQueueEvent(payload);
    }
  }

  /// Sends a real-time heartbeat to register active listener
  Future<void> _sendHeartbeat(String stationId) async {
    try {
      final uri = Uri.parse(ApiConfig.analyticsHeartbeatUrl);
      await _httpClient.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'stationId': stationId,
          'deviceId': deviceId,
          'deviceModel': _deviceModel,
          'osVersion': _osVersion,
        }),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Heartbeats are ephemeral; silently ignore connection errors
    }
  }

  /// Sends event to backend; if offline or fails, saves to persistent queue
  Future<void> _sendOrQueueEvent(Map<String, dynamic> event) async {
    try {
      final uri = Uri.parse(ApiConfig.analyticsTrackUrl);
      final response = await _httpClient.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(event),
      ).timeout(const Duration(seconds: 5));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        // Successful; flush pending offline queue if any
        flushOfflineQueue();
        return;
      }
    } catch (_) {
      // Network unreachable
    }

    // Queue offline event locally
    await _queueOfflineEvent(event);
  }

  Future<void> _queueOfflineEvent(Map<String, dynamic> event) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_offlineQueueKey) ?? [];
      list.add(jsonEncode(event));
      // Cap offline queue at 100 events to prevent memory bloat
      if (list.length > 100) {
        list.removeRange(0, list.length - 100);
      }
      await prefs.setStringList(_offlineQueueKey, list);
    } catch (e) {
      debugPrint('Error queueing offline analytics event: $e');
    }
  }

  /// Flushes queued events when back online
  Future<void> flushOfflineQueue() async {
    if (_isFlushingQueue) return;
    _isFlushingQueue = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_offlineQueueKey);
      if (list == null || list.isEmpty) {
        _isFlushingQueue = false;
        return;
      }

      final remaining = <String>[];
      final uri = Uri.parse(ApiConfig.analyticsTrackUrl);

      for (final raw in list) {
        try {
          final event = jsonDecode(raw) as Map<String, dynamic>;
          final res = await _httpClient.post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(event),
          ).timeout(const Duration(seconds: 4));

          if (res.statusCode < 200 || res.statusCode >= 300) {
            remaining.add(raw);
          }
        } catch (_) {
          remaining.add(raw);
        }
      }

      await prefs.setStringList(_offlineQueueKey, remaining);
    } catch (_) {
      // Ignore
    } finally {
      _isFlushingQueue = false;
    }
  }

  void dispose() {
    _heartbeatTimer?.cancel();
    _httpClient.close();
  }
}
