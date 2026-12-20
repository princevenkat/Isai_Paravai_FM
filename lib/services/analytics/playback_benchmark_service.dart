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

/// Tracks audio streaming benchmarks:
/// - Play-intent-to-ready-audio latency (ms)
/// - Rebuffer count & buffering duration (ms)
/// - Network-switch / stream reconnect attempts & success rate
/// - Stream errors (bounded ring buffer)
class PlaybackBenchmarkService {
  PlaybackBenchmarkService._();
  static final PlaybackBenchmarkService instance = PlaybackBenchmarkService._();

  final List<PlaybackMetricEvent> _events = [];
  Stopwatch? _startupWatch;
  String? _pendingStationId;
  bool _pendingIsRetry = false;
  bool _currentAttemptRecovered = false;
  DateTime? _rebufferStartedAt;

  int totalPlayAttempts = 0;
  int successfulStarts = 0;
  int recoveredStarts = 0;
  int totalRebuffers = 0;
  int totalBufferingMs = 0;
  int totalReconnectAttempts = 0;
  int totalReconnectSuccesses = 0;
  int totalStreamErrors = 0;
  int? lastStartupLatencyMs;
  final List<int> _startupSamplesMs = [];

  @visibleForTesting
  void resetForTest() {
    _events.clear();
    _startupWatch = null;
    _pendingStationId = null;
    _pendingIsRetry = false;
    _currentAttemptRecovered = false;
    _rebufferStartedAt = null;
    totalPlayAttempts = 0;
    successfulStarts = 0;
    recoveredStarts = 0;
    totalRebuffers = 0;
    totalBufferingMs = 0;
    totalReconnectAttempts = 0;
    totalReconnectSuccesses = 0;
    totalStreamErrors = 0;
    lastStartupLatencyMs = null;
    _startupSamplesMs.clear();
  }

  void markPlayStarted(
    String stationId,
    String stationName, {
    bool isRetry = false,
  }) {
    endBufferingWindow();
    if (!isRetry) {
      totalPlayAttempts++;
      _currentAttemptRecovered = false;
    }
    _pendingStationId = stationId;
    _pendingIsRetry = isRetry;
    _startupWatch = Stopwatch()..start();
  }

  /// Records first ready playback only when audio processing state is ready.
  void markFirstAudioReady(String stationId, String stationName) {
    endBufferingWindow();
    if (_startupWatch != null && _pendingStationId == stationId) {
      _startupWatch!.stop();
      final ms = _startupWatch!.elapsedMilliseconds;
      final wasRetry = _pendingIsRetry;
      _startupWatch = null;
      _pendingStationId = null;
      _pendingIsRetry = false;
      lastStartupLatencyMs = ms;
      if (!wasRetry) {
        successfulStarts++;
        _currentAttemptRecovered = true;
        _startupSamplesMs.add(ms);
        if (_startupSamplesMs.length > 50) _startupSamplesMs.removeAt(0);
      } else if (!_currentAttemptRecovered && totalPlayAttempts > 0) {
        recoveredStarts++;
        _currentAttemptRecovered = true;
      }
      _record(
        PlaybackMetricEvent(
          timestamp: DateTime.now(),
          stationId: stationId,
          stationName: stationName,
          type: wasRetry ? 'reconnect_ready' : 'startup',
          latencyMs: ms,
        ),
      );
      debugPrint(
        '[Benchmark] ${wasRetry ? "Retry" : "First"} ready audio in ${ms}ms ($stationName)',
      );
    }
  }

  /// Cancels any pending startup measurement (e.g. user paused/stopped before start).
  void cancelPendingStartup() {
    _startupWatch?.stop();
    _startupWatch = null;
    _pendingStationId = null;
    _pendingIsRetry = false;
    endBufferingWindow();
  }

  void markRebuffer(String stationId, String stationName) {
    totalRebuffers++;
    _rebufferStartedAt ??= DateTime.now();
    _record(
      PlaybackMetricEvent(
        timestamp: DateTime.now(),
        stationId: stationId,
        stationName: stationName,
        type: 'rebuffer',
      ),
    );
  }

  void endBufferingWindow() {
    if (_rebufferStartedAt != null) {
      final delta = DateTime.now().difference(_rebufferStartedAt!).inMilliseconds;
      if (delta > 0) totalBufferingMs += delta;
      _rebufferStartedAt = null;
    }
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
    cancelPendingStartup();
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

  int get p95StartupLatencyMs {
    if (_startupSamplesMs.isEmpty) return 0;
    final sorted = List<int>.from(_startupSamplesMs)..sort();
    final idx =
        ((sorted.length * 0.95).ceil() - 1).clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  double get initialPlaySuccessRate => totalPlayAttempts == 0
      ? 100.0
      : (successfulStarts / totalPlayAttempts) * 100.0;

  double get playbackSuccessRate => totalPlayAttempts == 0
      ? 100.0
      : (((successfulStarts + recoveredStarts) / totalPlayAttempts) * 100.0)
          .clamp(0.0, 100.0);

  double get reconnectSuccessRate => totalReconnectAttempts == 0
      ? 100.0
      : (totalReconnectSuccesses / totalReconnectAttempts) * 100.0;

  Map<String, dynamic> getSummaryMap() => {
        'totalPlayAttempts': totalPlayAttempts,
        'successfulStarts': successfulStarts,
        'recoveredStarts': recoveredStarts,
        'initialPlaySuccessRate':
            double.parse(initialPlaySuccessRate.toStringAsFixed(1)),
        'playbackSuccessRate':
            double.parse(playbackSuccessRate.toStringAsFixed(1)),
        'averageStartupLatencyMs': averageStartupLatencyMs,
        'p95StartupLatencyMs': p95StartupLatencyMs,
        'totalRebuffers': totalRebuffers,
        'totalBufferingMs': totalBufferingMs,
        'totalReconnectAttempts': totalReconnectAttempts,
        'totalReconnectSuccesses': totalReconnectSuccesses,
        'reconnectSuccessRate':
            double.parse(reconnectSuccessRate.toStringAsFixed(1)),
        'totalStreamErrors': totalStreamErrors,
      };

  List<PlaybackMetricEvent> get recentEvents => List.unmodifiable(_events);

  void _record(PlaybackMetricEvent event) {
    _events.insert(0, event);
    if (_events.length > 30) {
      _events.removeLast();
    }
  }
}
