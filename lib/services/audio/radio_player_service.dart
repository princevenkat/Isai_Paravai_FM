import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import '../../data/models/radio_station.dart';
import '../analytics/analytics_service.dart';
import '../storage/favorites_service.dart';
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
  List<RadioStation> _stations = [];

  RadioPlayerState _state = const RadioPlayerState();
  Timer? _sleepTimerCountdown;
  Timer? _sleepTimerStopper;

  // Playlist & track properties
  MediaItem? _currentMediaItem;
  List<MediaItem> _playlistTracks = [];
  int _currentTrackIndex = 0;

  RadioPlayerService({
    required BaseAudioHandler audioHandler,
    FavoritesService? favoritesService,
  })  : _audioHandler = audioHandler,
        _favoritesService = favoritesService {
    _init();
  }

  RadioPlayerState get state => _state;
  BaseAudioHandler get audioHandler => _audioHandler;
  MediaItem? get currentMediaItem => _currentMediaItem;
  List<MediaItem> get playlistTracks => _playlistTracks;
  int get currentTrackIndex => _currentTrackIndex;
  bool get hasPlaylist => _playlistTracks.length > 1;

  void setStationList(List<RadioStation> stations) {
    _stations = stations;
  }

  void _init() {
    // Connect next/prev callbacks from notification & lockscreen if RadioAudioHandler
    final handler = _audioHandler;
    if (handler is RadioAudioHandler) {
      handler.onNextStation = () async => await nextStation();
      handler.onPreviousStation = () async => await previousStation();
    }

    // Listen to current MediaItem updates (dynamic song title/artist from playlist)
    _audioHandler.mediaItem.listen((item) {
      _currentMediaItem = item;
      notifyListeners();
    });

    // Listen to queue for full playlist tracklist
    _audioHandler.queue.listen((trackList) {
      _playlistTracks = trackList;
      notifyListeners();
    });

    // Listen to audio_service PlaybackState
    _audioHandler.playbackState.listen((playbackState) {
      _currentTrackIndex = playbackState.queueIndex ?? 0;
      if (_state.currentStation == null) return;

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
        } else if (playbackState.processingState == AudioProcessingState.error) {
          newStatus = PlayerStatus.error;
        } else if (playbackState.processingState == AudioProcessingState.idle) {
          newStatus = PlayerStatus.idle;
        } else {
          newStatus = PlayerStatus.paused;
        }
      }

      // Track listen duration when playback state changes
      if (newStatus == PlayerStatus.playing) {
        if (_state.currentStation != null) {
          AnalyticsService.instance.startListening(_state.currentStation!);
        }
      } else if (newStatus != PlayerStatus.buffering &&
          newStatus != PlayerStatus.loading) {
        AnalyticsService.instance.stopListening();
      }

      _state = _state.copyWith(
        status: newStatus,
        errorMessage: playbackState.errorMessage,
      );
      notifyListeners();
    });
  }

  Future<void> playStation(RadioStation station) async {
    // Track station view event
    AnalyticsService.instance.trackStationView(station);

    _state = _state.copyWith(
      currentStation: station,
      status: PlayerStatus.loading,
      errorMessage: null,
    );
    notifyListeners();

    // Verify if station is playable or demo-only
    if (!station.status.isPlayable || station.streamUrl.isEmpty) {
      _state = _state.copyWith(
        status: PlayerStatus.error,
        errorMessage: station.status == StationStatus.demoOnly
            ? 'தரைவழி அலைவரிசை / டெமோ மட்டுமே. நேரலை இணைய ஸ்ட்ரீம் கிடைக்கவில்லை.'
            : 'இந்த வானொலி அலைவரிசை தற்போது கிடைக்கவில்லை.',
      );
      notifyListeners();
      return;
    }

    // Record into recently played
    if (_favoritesService != null) {
      await _favoritesService.addRecentlyPlayed(station.id);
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

      await _audioHandler.playMediaItem(mediaItem);
    } catch (e) {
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
      await _audioHandler.play();
    }
  }

  Future<void> pause() async {
    AnalyticsService.instance.stopListening();
    _state = _state.copyWith(status: PlayerStatus.paused);
    notifyListeners();
    await _audioHandler.pause();
  }

  Future<void> stop() async {
    AnalyticsService.instance.stopListening();
    _state = _state.copyWith(status: PlayerStatus.idle);
    notifyListeners();
    await _audioHandler.stop();
  }

  /// Completely stops audio playback, cancels timers, and clears the active
  /// station/playlist queue so the mini player dismisses cleanly.
  Future<void> closePlayer() async {
    AnalyticsService.instance.stopListening();
    _sleepTimerCountdown?.cancel();
    _sleepTimerStopper?.cancel();
    _sleepTimerCountdown = null;
    _sleepTimerStopper = null;

    _currentMediaItem = null;
    _playlistTracks = [];
    _currentTrackIndex = 0;

    _state = _state.copyWith(
      status: PlayerStatus.idle,
      clearStation: true,
      clearSleepTimer: true,
    );
    notifyListeners();
    await _audioHandler.stop();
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
    AnalyticsService.instance.stopListening();
    cancelSleepTimer();
    super.dispose();
  }
}
