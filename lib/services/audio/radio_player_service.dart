import 'dart:async';
import 'dart:convert';
import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import '../../data/models/radio_station.dart';
import '../analytics/analytics_service.dart';
import '../analytics/playback_benchmark_service.dart';
import '../network/connectivity_service.dart';
import '../storage/favorites_service.dart';
import '../storage/settings_service.dart';
import 'radio_audio_handler.dart';

enum PlayerStatus {
  idle,
  loading,
  buffering,
  playing,
  paused,
  error,
  reconnecting,
}

class RadioPlayerState {
  final PlayerStatus status;
  final RadioStation? currentStation;
  final double volume;
  final String? errorMessage;
  final Duration? sleepTimerRemaining;
  final bool isMuted;

  const RadioPlayerState({
    this.status = PlayerStatus.idle,
    this.currentStation,
    this.volume = 1.0,
    this.errorMessage,
    this.sleepTimerRemaining,
    this.isMuted = false,
  });

  bool get isPlaying => status == PlayerStatus.playing;
  bool get isLoading =>
      status == PlayerStatus.loading || status == PlayerStatus.buffering;
  bool get hasStation => currentStation != null;

  RadioPlayerState copyWith({
    PlayerStatus? status,
    RadioStation? currentStation,
    double? volume,
    String? errorMessage,
    Duration? sleepTimerRemaining,
    bool clearSleepTimer = false,
    bool? isMuted,
    bool clearStation = false,
  }) {
    return RadioPlayerState(
      status: status ?? this.status,
      currentStation: clearStation
          ? null
          : (currentStation ?? this.currentStation),
      volume: volume ?? this.volume,
      errorMessage: errorMessage,
      sleepTimerRemaining: clearSleepTimer
          ? null
          : (sleepTimerRemaining ?? this.sleepTimerRemaining),
      isMuted: isMuted ?? this.isMuted,
    );
  }
}

class RadioPlayerService extends ChangeNotifier {
  final BaseAudioHandler _audioHandler;
  final FavoritesService? _favoritesService;
  final SettingsService? _settingsService;
  final ConnectivityService? _connectivityService;
  final Duration Function()? _positionProvider;
  final Duration _healthCheckInterval;
  final Duration _bufferingWatchdogDuration;
  List<RadioStation> _stations = [];

  RadioPlayerState _state = const RadioPlayerState();
  Timer? _sleepTimerCountdown;
  Timer? _sleepTimerStopper;
  Timer? _retryTimer;
  Timer? _bufferingWatchdogTimer;
  Timer? _streamHealthTimer;

  // Playlist & track properties
  MediaItem? _currentMediaItem;
  List<MediaItem> _playlistTracks = [];
  int _currentTrackIndex = 0;

  // Session persistence & resume tracking
  bool _needsResumeLoad = false;
  int _pendingResumeIndex = 0;
  int _pendingResumePositionMs = 0;
  int _pendingResumeDurationMs = 0;
  DateTime? _lastSessionSaveAt;

  // Streaming reliability, dead-stream detection & reconnect state
  bool _wantsPlayback = false;
  int _playRequestSeq = 0;
  String? _inFlightStationId;
  int _retryAttempt = 0;
  static const int _maxRetryAttempts = 4;
  final List<DateTime> _recentRebufferTimes = [];
  Duration _lastObservedPosition = Duration.zero;
  int _stalledHealthChecks = 0;

  // Stream subscriptions (all cancelled in dispose)
  StreamSubscription<MediaItem?>? _mediaItemSub;
  StreamSubscription<List<MediaItem>>? _queueSub;
  StreamSubscription<PlaybackState>? _playbackSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _connectivitySub;
  StreamSubscription<List<ConnectivityResult>>? _transportSub;

  RadioPlayerService({
    required BaseAudioHandler audioHandler,
    FavoritesService? favoritesService,
    SettingsService? settingsService,
    ConnectivityService? connectivityService,
    Duration Function()? positionProvider,
    Duration healthCheckInterval = const Duration(seconds: 12),
    Duration bufferingWatchdogDuration = const Duration(seconds: 18),
  })  : _audioHandler = audioHandler,
        _favoritesService = favoritesService,
        _settingsService = settingsService,
        _connectivityService = connectivityService,
        _positionProvider = positionProvider,
        _healthCheckInterval = healthCheckInterval,
        _bufferingWatchdogDuration = bufferingWatchdogDuration {
    _init();
  }

  RadioPlayerState get state => _state;
  BaseAudioHandler get audioHandler => _audioHandler;
  MediaItem? get currentMediaItem => _currentMediaItem;
  List<MediaItem> get playlistTracks => _playlistTracks;
  int get currentTrackIndex => _currentTrackIndex;
  bool get hasPlaylist => _playlistTracks.length > 1;
  bool get hasPendingResume => _needsResumeLoad;
  Duration get pendingResumePosition =>
      Duration(milliseconds: _pendingResumePositionMs);
  Duration get pendingResumeDuration =>
      Duration(milliseconds: _pendingResumeDurationMs);

  void setStationList(List<RadioStation> stations) {
    _stations = stations;
    final current = _state.currentStation;
    if (current != null && stations.isNotEmpty) {
      final idx = stations.indexWhere((s) => s.id == current.id);
      if (idx != -1) {
        _state = _state.copyWith(currentStation: stations[idx]);
        notifyListeners();
      }
    }
  }

  void _init() {
    // Connect next/prev callbacks from notification & lockscreen if RadioAudioHandler
    final handler = _audioHandler;
    if (handler is RadioAudioHandler) {
      handler.onNextStation = () async => await nextStation();
      handler.onPreviousStation = () async => await previousStation();
    }

    // Listen to current MediaItem updates (dynamic song title/artist from playlist)
    _mediaItemSub = _audioHandler.mediaItem.listen((item) {
      _currentMediaItem = item;
      notifyListeners();
      if (!_needsResumeLoad && _state.currentStation != null) {
        savePlaybackSession();
      }
    });

    if (handler is RadioAudioHandler) {
      _positionSub = handler.player.positionStream.listen((pos) {
        if (_needsResumeLoad || _state.currentStation == null) return;
        if (!_state.isPlaying) return;
        final now = DateTime.now();
        if (_lastSessionSaveAt == null ||
            now.difference(_lastSessionSaveAt!).inSeconds >= 15) {
          _lastSessionSaveAt = now;
          savePlaybackSession(explicitPosition: pos);
        }
      });
    }

    // Listen to queue for full playlist tracklist
    _queueSub = _audioHandler.queue.listen((trackList) {
      _playlistTracks = trackList;
      notifyListeners();
    });

    // Listen to audio_service PlaybackState
    _playbackSub = _audioHandler.playbackState.listen((playbackState) {
      _currentTrackIndex = playbackState.queueIndex ?? 0;
      final station = _state.currentStation;
      if (station == null) return;

      final prevStatus = _state.status;
      PlayerStatus newStatus = _state.status;
      if (playbackState.playing) {
        if (playbackState.processingState == AudioProcessingState.buffering ||
            playbackState.processingState == AudioProcessingState.loading) {
          newStatus = PlayerStatus.buffering;
        } else {
          newStatus = PlayerStatus.playing;
        }
      } else {
        if (playbackState.processingState == AudioProcessingState.loading) {
          newStatus = PlayerStatus.loading;
        } else if (playbackState.processingState == AudioProcessingState.buffering &&
            _wantsPlayback) {
          newStatus = PlayerStatus.buffering;
        } else if (playbackState.processingState == AudioProcessingState.error) {
          newStatus = PlayerStatus.error;
        } else if (playbackState.processingState == AudioProcessingState.idle) {
          if (!_wantsPlayback && _state.status == PlayerStatus.error) {
            return;
          }
          newStatus = PlayerStatus.idle;
        } else {
          newStatus = PlayerStatus.paused;
        }
      }

      // Handle stream errors with automatic exponential-backoff reconnect
      if (newStatus == PlayerStatus.error && _wantsPlayback) {
        if (_retryAttempt < _maxRetryAttempts) {
          _scheduleAutoReconnect(
            reason: playbackState.errorMessage ?? 'Stream error',
          );
          return;
        }
        PlaybackBenchmarkService.instance.markStreamError(
          station.id,
          station.name,
          playbackState.errorMessage ?? 'Playback error',
        );
      }

      // Track listen duration, benchmarks & watchdog when playback state changes
      if (newStatus == PlayerStatus.playing) {
        _bufferingWatchdogTimer?.cancel();
        _retryTimer?.cancel();
        if (prevStatus == PlayerStatus.reconnecting) {
          PlaybackBenchmarkService.instance.markReconnectSuccess(
            station.id,
            station.name,
          );
        }
        _retryAttempt = 0;
        if (playbackState.processingState == AudioProcessingState.ready) {
          PlaybackBenchmarkService.instance.markFirstAudioReady(
            station.id,
            station.name,
          );
        }
        _armStreamHealthMonitor();
        AnalyticsService.instance.startListening(station);
      } else {
        _streamHealthTimer?.cancel();
        if (newStatus == PlayerStatus.buffering ||
            newStatus == PlayerStatus.loading ||
            newStatus == PlayerStatus.reconnecting) {
          if (prevStatus == PlayerStatus.playing &&
              newStatus == PlayerStatus.buffering) {
            PlaybackBenchmarkService.instance.markRebuffer(
              station.id,
              station.name,
            );
            final now = DateTime.now();
            _recentRebufferTimes.add(now);
            _recentRebufferTimes.removeWhere(
              (t) => now.difference(t).inSeconds > 60,
            );
            if (_recentRebufferTimes.length >= 4 && _wantsPlayback) {
              _recentRebufferTimes.clear();
              _scheduleAutoReconnect(
                reason: 'Unstable stream (frequent rebuffering)',
              );
              return;
            }
          }
          _armBufferingWatchdog();
        } else {
          _bufferingWatchdogTimer?.cancel();
          PlaybackBenchmarkService.instance.endBufferingWindow();
        }
        if (newStatus != PlayerStatus.buffering &&
            newStatus != PlayerStatus.loading &&
            newStatus != PlayerStatus.reconnecting) {
          AnalyticsService.instance.stopListening();
        }
      }

      _state = _state.copyWith(
        status: newStatus,
        errorMessage: playbackState.errorMessage,
      );
      notifyListeners();
    });

    // Recover automatically when internet returns or switches Wi-Fi <-> Mobile Data
    final conn = _connectivityService;
    if (conn != null) {
      _connectivitySub = conn.onConnectivityChanged.listen((connected) {
        if (connected &&
            _wantsPlayback &&
            _state.currentStation != null &&
            (_state.status == PlayerStatus.error ||
                _state.status == PlayerStatus.reconnecting ||
                _state.status == PlayerStatus.loading ||
                _state.status == PlayerStatus.buffering)) {
          _retryAttempt = 0;
          _scheduleAutoReconnect(
            immediate: true,
            reason: 'Network connection restored',
          );
        }
      });

      _transportSub = conn.onTransportChanged.listen((_) {
        if (_wantsPlayback &&
            _state.currentStation != null &&
            (_state.status == PlayerStatus.error ||
                _state.status == PlayerStatus.reconnecting ||
                _state.status == PlayerStatus.buffering ||
                _state.status == PlayerStatus.idle)) {
          _retryAttempt = 0;
          _scheduleAutoReconnect(
            immediate: true,
            reason: 'Network switched (Wi-Fi / Mobile Data)',
          );
        }
      });
    }
  }

  Duration? _readLivePosition() {
    if (_positionProvider != null) {
      return _positionProvider();
    }
    final handler = _audioHandler;
    if (handler is RadioAudioHandler) {
      return handler.player.position;
    }
    return null;
  }

  void _armStreamHealthMonitor() {
    _streamHealthTimer?.cancel();
    _stalledHealthChecks = 0;
    final initialPos = _readLivePosition();
    if (initialPos == null) return;
    _lastObservedPosition = initialPos;

    _streamHealthTimer = Timer.periodic(_healthCheckInterval, (_) {
      if (!_wantsPlayback ||
          _state.status != PlayerStatus.playing ||
          _state.currentStation == null ||
          hasPlaylist) {
        return;
      }
      final currentPos = _readLivePosition();
      if (currentPos == null) return;
      if (currentPos <= _lastObservedPosition) {
        _stalledHealthChecks++;
        if (_stalledHealthChecks >= 2) {
          _stalledHealthChecks = 0;
          _scheduleAutoReconnect(reason: 'Dead stream detected (audio stalled)');
        }
      } else {
        _lastObservedPosition = currentPos;
        _stalledHealthChecks = 0;
      }
    });
  }

  void _armBufferingWatchdog() {
    if (!_wantsPlayback || _state.currentStation == null) return;
    _bufferingWatchdogTimer?.cancel();
    _bufferingWatchdogTimer = Timer(_bufferingWatchdogDuration, () {
      if (!_wantsPlayback || _state.currentStation == null) return;
      if (_state.status == PlayerStatus.buffering ||
          _state.status == PlayerStatus.loading ||
          _state.status == PlayerStatus.reconnecting) {
        _scheduleAutoReconnect(reason: 'Stream stalled while buffering');
      }
    });
  }

  void _scheduleAutoReconnect({bool immediate = false, String? reason}) {
    final station = _state.currentStation;
    if (station == null || !_wantsPlayback) return;
    if (_retryAttempt >= _maxRetryAttempts) return;

    _retryTimer?.cancel();
    _retryAttempt++;
    final delaySeconds = immediate ? 0 : (1 << (_retryAttempt - 1)); // 1, 2, 4, 8s

    PlaybackBenchmarkService.instance.markReconnectAttempt(
      station.id,
      station.name,
      reason: reason,
    );

    _state = _state.copyWith(
      status: PlayerStatus.reconnecting,
      errorMessage: null,
    );
    notifyListeners();

    _retryTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (!_wantsPlayback || _state.currentStation?.id != station.id) return;
      await playStation(
        station,
        forceReload: true,
      );
    });
  }

  Future<void> playStation(
    RadioStation station, {
    int? initialIndex,
    Duration? initialPosition,
    bool forceReload = false,
  }) async {
    // Prevent duplicate rapid taps from starting overlapping stream/M3U loads
    if (!forceReload &&
        _inFlightStationId == station.id &&
        _state.currentStation?.id == station.id &&
        (_state.isLoading || _state.status == PlayerStatus.reconnecting)) {
      return;
    }

    final reqSeq = ++_playRequestSeq;
    _inFlightStationId = station.id;
    if (!forceReload) {
      _retryAttempt = 0;
    }
    _retryTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _streamHealthTimer?.cancel();
    _recentRebufferTimes.clear();

    _needsResumeLoad = false;
    _pendingResumeIndex = 0;
    _pendingResumePositionMs = 0;
    _pendingResumeDurationMs = 0;

    // Fire-and-forget station view analytics so playback startup isn't delayed
    unawaited(AnalyticsService.instance.trackStationView(station));

    // Verify if station is playable or demo-only before enabling playback/reconnects
    if (!station.status.isPlayable || station.streamUrl.isEmpty) {
      _wantsPlayback = false;
      _inFlightStationId = null;
      _state = _state.copyWith(
        currentStation: station,
        status: PlayerStatus.error,
        errorMessage: station.status == StationStatus.demoOnly
            ? 'தரைவழி அலைவரிசை / டெமோ மட்டுமே. நேரலை இணைய ஸ்ட்ரீம் கிடைக்கவில்லை.'
            : 'இந்த வானொலி அலைவரிசை தற்போது கிடைக்கவில்லை.',
      );
      notifyListeners();
      return;
    }

    _wantsPlayback = true;
    PlaybackBenchmarkService.instance.markPlayStarted(
      station.id,
      station.name,
      isRetry: forceReload,
    );

    _state = _state.copyWith(
      currentStation: station,
      status: PlayerStatus.loading,
      errorMessage: null,
    );
    notifyListeners();

    // Record into recently played without blocking audio startup
    if (_favoritesService != null) {
      unawaited(_favoritesService.addRecentlyPlayed(station.id));
    }

    try {
      final cleanCategory = (station.category == 'my_playlists')
          ? ''
          : station.category;
      final stationArtist = [
        if (station.location.isNotEmpty && station.location != station.name)
          station.location,
        if (cleanCategory.isNotEmpty) cleanCategory,
      ].join(' • ');

      final mediaItem = MediaItem(
        id: station.streamUrl,
        album: station.effectiveDisplayName,
        title: station.name,
        artist: stationArtist.isNotEmpty ? stationArtist : null,
        artUri: Uri.tryParse(station.logoUrl),
        extras: {
          'stationId': station.id,
          'category': station.category,
        },
      );

      final handler = _audioHandler;
      if (handler is RadioAudioHandler) {
        await handler.playMediaItem(
          mediaItem,
          initialIndex: initialIndex,
          initialPosition: initialPosition,
        );
      } else {
        await _audioHandler.playMediaItem(mediaItem);
      }
      if (reqSeq != _playRequestSeq) return;
      _inFlightStationId = null;
      savePlaybackSession(explicitPosition: initialPosition);
    } catch (e) {
      if (reqSeq != _playRequestSeq) return;
      _inFlightStationId = null;
      if (_wantsPlayback && _retryAttempt < _maxRetryAttempts) {
        _scheduleAutoReconnect(reason: e.toString());
        return;
      }
      PlaybackBenchmarkService.instance.markStreamError(
        station.id,
        station.name,
        e.toString(),
      );
      _state = _state.copyWith(
        status: PlayerStatus.error,
        errorMessage: 'இணைப்பு பிழை: ஸ்ட்ரீம் சேவையகம் கிடைக்கவில்லை.',
      );
      notifyListeners();
    }
  }

  Future<void> play() async {
    if (_state.currentStation != null &&
        _state.currentStation!.status.isPlayable) {
      _wantsPlayback = true;
      if (_needsResumeLoad) {
        final station = _state.currentStation!;
        final resumeIdx = _pendingResumeIndex;
        final resumePos = Duration(milliseconds: _pendingResumePositionMs);
        await playStation(
          station,
          initialIndex: resumeIdx,
          initialPosition: resumePos,
        );
        return;
      }
      await _audioHandler.play();
    }
  }

  Future<void> pause() async {
    _wantsPlayback = false;
    _retryTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _streamHealthTimer?.cancel();
    _inFlightStationId = null;
    PlaybackBenchmarkService.instance.cancelPendingStartup();
    AnalyticsService.instance.stopListening();
    await savePlaybackSession();
    _state = _state.copyWith(status: PlayerStatus.paused);
    notifyListeners();
    await _audioHandler.pause();
  }

  Future<void> stop() async {
    _wantsPlayback = false;
    _retryTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _streamHealthTimer?.cancel();
    _inFlightStationId = null;
    PlaybackBenchmarkService.instance.cancelPendingStartup();
    AnalyticsService.instance.stopListening();
    await savePlaybackSession();
    _state = _state.copyWith(status: PlayerStatus.idle);
    notifyListeners();
    await _audioHandler.stop();
  }

  /// Completely stops audio playback, cancels timers, and clears the active
  /// station/playlist queue so the mini player dismisses cleanly.
  Future<void> closePlayer() async {
    _wantsPlayback = false;
    _retryTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _streamHealthTimer?.cancel();
    _recentRebufferTimes.clear();
    _inFlightStationId = null;
    _retryAttempt = 0;
    PlaybackBenchmarkService.instance.cancelPendingStartup();
    AnalyticsService.instance.stopListening();
    _sleepTimerCountdown?.cancel();
    _sleepTimerStopper?.cancel();
    _sleepTimerCountdown = null;
    _sleepTimerStopper = null;

    _needsResumeLoad = false;
    _pendingResumeIndex = 0;
    _pendingResumePositionMs = 0;
    _pendingResumeDurationMs = 0;
    _currentMediaItem = null;
    _playlistTracks = [];
    _currentTrackIndex = 0;

    await _settingsService?.clearLastPlaybackSession();

    _state = _state.copyWith(
      status: PlayerStatus.idle,
      clearStation: true,
      clearSleepTimer: true,
    );
    notifyListeners();
    await _audioHandler.stop();
  }

  Future<void> savePlaybackSession({Duration? explicitPosition}) async {
    final settings = _settingsService;
    final station = _state.currentStation;
    if (settings == null || station == null) return;

    int positionMs = explicitPosition?.inMilliseconds ?? _pendingResumePositionMs;
    int durationMs = _pendingResumeDurationMs;
    int trackIndex = _needsResumeLoad ? _pendingResumeIndex : _currentTrackIndex;

    final handler = _audioHandler;
    if (!_needsResumeLoad && handler is RadioAudioHandler) {
      positionMs = explicitPosition?.inMilliseconds ??
          handler.player.position.inMilliseconds;
      durationMs = handler.player.duration?.inMilliseconds ?? 0;
      trackIndex = handler.player.currentIndex ?? _currentTrackIndex;
    }

    final item = _currentMediaItem;
    final payload = <String, dynamic>{
      'station': station.toJson(),
      'trackIndex': trackIndex,
      'trackId': item?.id ?? '',
      'trackTitle': item?.title ?? '',
      'trackArtist': item?.artist ?? '',
      'trackAlbum': item?.album ?? '',
      'trackArtUri': item?.artUri?.toString() ?? '',
      'lyricsUrl': (item?.extras?['lyricsUrl'] ?? '').toString(),
      'singers': (item?.extras?['singers'] ?? '').toString(),
      'musicDirector': (item?.extras?['musicDirector'] ?? '').toString(),
      'positionMs': positionMs < 0 ? 0 : positionMs,
      'durationMs': durationMs < 0 ? 0 : durationMs,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    };

    try {
      await settings.saveLastPlaybackSessionJson(jsonEncode(payload));
    } catch (_) {}
  }

  void restoreLastSession() {
    final settings = _settingsService;
    if (settings == null || _state.currentStation != null) return;
    final raw = settings.getLastPlaybackSessionJson();
    if (raw == null || raw.isEmpty) return;

    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final stationJson = map['station'];
      if (stationJson is! Map<String, dynamic>) return;
      final station = RadioStation.fromJson(stationJson);
      if (!station.status.isPlayable || station.streamUrl.isEmpty) return;

      final trackIndex = (map['trackIndex'] as num?)?.toInt() ?? 0;
      final positionMs = (map['positionMs'] as num?)?.toInt() ?? 0;
      final durationMs = (map['durationMs'] as num?)?.toInt() ?? 0;
      final trackId = (map['trackId'] ?? '').toString();
      final trackTitle = (map['trackTitle'] ?? '').toString();
      final trackArtist = (map['trackArtist'] ?? '').toString();
      final trackAlbum = (map['trackAlbum'] ?? '').toString();
      final trackArtUri = (map['trackArtUri'] ?? '').toString();
      final lyricsUrl = (map['lyricsUrl'] ?? '').toString();
      final singers = (map['singers'] ?? '').toString();
      final musicDirector = (map['musicDirector'] ?? '').toString();

      if (trackId.isNotEmpty) {
        _currentMediaItem = MediaItem(
          id: trackId,
          title: trackTitle.isNotEmpty ? trackTitle : station.name,
          artist: trackArtist.isNotEmpty ? trackArtist : null,
          album: trackAlbum.isNotEmpty ? trackAlbum : null,
          artUri: trackArtUri.isNotEmpty
              ? Uri.tryParse(trackArtUri)
              : Uri.tryParse(station.logoUrl),
          extras: {
            'stationId': station.id,
            'category': station.category,
            if (lyricsUrl.isNotEmpty) 'lyricsUrl': lyricsUrl,
            if (singers.isNotEmpty) 'singers': singers,
            if (trackAlbum.isNotEmpty) 'trackAlbum': trackAlbum,
            if (musicDirector.isNotEmpty) 'musicDirector': musicDirector,
          },
        );
      }

      _currentTrackIndex = trackIndex < 0 ? 0 : trackIndex;
      _pendingResumeIndex = _currentTrackIndex;
      _pendingResumePositionMs = positionMs < 0 ? 0 : positionMs;
      _pendingResumeDurationMs = durationMs < 0 ? 0 : durationMs;
      _needsResumeLoad = true;

      _state = _state.copyWith(
        currentStation: station,
        status: PlayerStatus.paused,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<void> togglePlayPause() async {
    if (_state.isPlaying || _state.isLoading || _state.status == PlayerStatus.reconnecting) {
      await pause();
    } else {
      if (_state.currentStation != null) {
        if (_state.status == PlayerStatus.error) {
          await retry();
        } else {
          await play();
        }
      }
    }
  }

  Future<void> retry() async {
    if (_state.currentStation != null) {
      _state = _state.copyWith(
        status: PlayerStatus.reconnecting,
        errorMessage: null,
      );
      notifyListeners();
      await Future.delayed(const Duration(milliseconds: 500));
      await playStation(_state.currentStation!);
    }
  }

  Future<void> skipToTrack(int index) async {
    await _audioHandler.skipToQueueItem(index);
  }

  Future<void> skipNext() async {
    await _audioHandler.skipToNext();
  }

  Future<void> skipPrevious() async {
    await _audioHandler.skipToPrevious();
  }

  Future<void> nextStation() async {
    final current = _state.currentStation;
    if (_stations.isEmpty || current == null) return;
    final currentIndex = _stations.indexWhere(
      (s) => s.id == current.id,
    );
    if (currentIndex == -1) return;

    // Find next playable station
    for (int i = 1; i < _stations.length; i++) {
      final nextIdx = (currentIndex + i) % _stations.length;
      final candidate = _stations[nextIdx];
      if (candidate.status.isPlayable) {
        await playStation(candidate);
        return;
      }
    }
  }

  Future<void> previousStation() async {
    final current = _state.currentStation;
    if (_stations.isEmpty || current == null) return;
    final currentIndex = _stations.indexWhere(
      (s) => s.id == current.id,
    );
    if (currentIndex == -1) return;

    // Find previous playable station
    for (int i = 1; i < _stations.length; i++) {
      final prevIdx = (currentIndex - i + _stations.length) % _stations.length;
      final candidate = _stations[prevIdx];
      if (candidate.status.isPlayable) {
        await playStation(candidate);
        return;
      }
    }
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    _state = _state.copyWith(
      volume: clamped,
      isMuted: clamped == 0.0,
    );
    notifyListeners();
    await _audioHandler.customAction('setVolume', {'volume': clamped});
  }

  Future<void> toggleMute() async {
    if (_state.isMuted) {
      await setVolume(1.0);
    } else {
      await setVolume(0.0);
    }
  }

  // --- Sleep Timer ---
  void startSleepTimer(Duration duration) {
    cancelSleepTimer();

    Duration remaining = duration;
    _state = _state.copyWith(sleepTimerRemaining: remaining);
    notifyListeners();

    _sleepTimerCountdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      remaining = remaining - const Duration(seconds: 1);
      if (remaining.inSeconds <= 0) {
        timer.cancel();
        _state = _state.copyWith(clearSleepTimer: true);
        notifyListeners();
      } else {
        _state = _state.copyWith(sleepTimerRemaining: remaining);
        notifyListeners();
      }
    });

    _sleepTimerStopper = Timer(duration, () async {
      await pause();
      cancelSleepTimer();
    });
  }

  void cancelSleepTimer() {
    _sleepTimerCountdown?.cancel();
    _sleepTimerCountdown = null;
    _sleepTimerStopper?.cancel();
    _sleepTimerStopper = null;
    _state = _state.copyWith(clearSleepTimer: true);
    notifyListeners();
  }

  @override
  void dispose() {
    _mediaItemSub?.cancel();
    _queueSub?.cancel();
    _playbackSub?.cancel();
    _positionSub?.cancel();
    _connectivitySub?.cancel();
    _transportSub?.cancel();
    _retryTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _streamHealthTimer?.cancel();
    AnalyticsService.instance.stopListening();
    cancelSleepTimer();
    super.dispose();
  }
}
