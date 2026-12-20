import 'package:flutter/foundation.dart';

class PlaybackMetricEvent {
  final DateTime timestamp;
  final String stationId;
  final String stationName;
  final String type; // 'startup', 'rebuffer', 'reconnect', 'error'
  final int? latencyMs;
  final String? detail;

  const PlaybackMetricEvent({
    required this.timestamp,
    required this.stationId,
    required this.stationName,
    required this.type,
    this.latencyMs,
    this.detail,
  });
}

/// Tracks real-device audio streaming benchmarks:
/// - Time-to-first-audio (ms)
/// - Rebuffer stalls
/// - Network-switch / stream reconnects
/// - Stream errors (bounded ring buffer)
class PlaybackBenchmarkService {
  PlaybackBenchmarkService._();
  static final PlaybackBenchmarkService instance = PlaybackBenchmarkService._();

  final List<PlaybackMetricEvent> _events = [];
  Stopwatch? _startupWatch;
  String? _pendingStationId;

  int totalPlayAttempts = 0;
  int successfulStarts = 0;
  int totalRebuffers = 0;
  int totalReconnectAttempts = 0;
  int totalReconnectSuccesses = 0;
  int totalStreamErrors = 0;
  int? lastStartupLatencyMs;
  final List<int> _startupSamplesMs = [];

  void markPlayStarted(String stationId, String stationName) {
    totalPlayAttempts++;
    _pendingStationId = stationId;
    _startupWatch = Stopwatch()..start();
  }

  void markFirstAudioPlaying(String stationId, String stationName) {
    if (_startupWatch != null && _pendingStationId == stationId) {
      _startupWatch!.stop();
      final ms = _startupWatch!.elapsedMilliseconds;
      _startupWatch = null;
      _pendingStationId = null;
      lastStartupLatencyMs = ms;
      successfulStarts++;
      _startupSamplesMs.add(ms);
      if (_startupSamplesMs.length > 50) _startupSamplesMs.removeAt(0);
      _record(
        PlaybackMetricEvent(
          timestamp: DateTime.now(),
          stationId: stationId,
          stationName: stationName,
          type: 'startup',
          latencyMs: ms,
        ),
      );
      debugPrint('[Benchmark] First audio in ${ms}ms ($stationName)');
    }
  }

  void markRebuffer(String stationId, String stationName) {
    totalRebuffers++;
    _record(
      PlaybackMetricEvent(
        timestamp: DateTime.now(),
        stationId: stationId,
        stationName: stationName,
        type: 'rebuffer',
      ),
    );
  }

  void markReconnectAttempt(
    String stationId,
    String stationName, {
    String? reason,
  }) {
    totalReconnectAttempts++;
    _record(
      PlaybackMetricEvent(
        timestamp: DateTime.now(),
        stationId: stationId,
        stationName: stationName,
        type: 'reconnect',
        detail: reason,
      ),
    );
  }

  void markReconnectSuccess(String stationId, String stationName) {
    totalReconnectSuccesses++;
    debugPrint('[Benchmark] Reconnected cleanly ($stationName)');
  }

  void markStreamError(String stationId, String stationName, String error) {
    totalStreamErrors++;
    _startupWatch = null;
    _record(
      PlaybackMetricEvent(
        timestamp: DateTime.now(),
        stationId: stationId,
        stationName: stationName,
        type: 'error',
        detail: error,
      ),
    );
    debugPrint('[Benchmark] Stream error ($stationName): $error');
  }

  int get averageStartupLatencyMs {
    if (_startupSamplesMs.isEmpty) return 0;
    final sum = _startupSamplesMs.reduce((a, b) => a + b);
    return (sum / _startupSamplesMs.length).round();
  }

  List<PlaybackMetricEvent> get recentEvents => List.unmodifiable(_events);

  void _record(PlaybackMetricEvent event) {
    _events.insert(0, event);
    if (_events.length > 30) {
      _events.removeLast();
    }
  }
}
