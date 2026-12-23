import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import '../../core/config/api_config.dart';

class RadioAudioHandler extends BaseAudioHandler with SeekHandler {
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPipeline _pipeline;
  late final AudioPlayer _player;
  AudioSession? _session;

  // Stream subscriptions (disposed in release)
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _noisySub;
  StreamSubscription<int?>? _audioSessionIdSub;
  StreamSubscription<PlaybackEvent>? _playbackEventSub;
  StreamSubscription<int?>? _currentIndexSub;
  String _lastAppliedEqSignature = '';

  // Cached EQ settings to re-apply upon station changes
  bool _eqEnabled = true;
  List<double> _eqGains = const [0.0, 0.0, 0.0, 0.0, 0.0];
  double _eqBassBoost = 0.2;

  // Interruption & user volume tracking
  bool _playInterrupted = false;
  double _userVolume = 1.0;

  @visibleForTesting
  double get userVolume => _userVolume;

  // Callbacks for next/previous station switching
  Future<void> Function()? onNextStation;
  Future<void> Function()? onPreviousStation;

  RadioAudioHandler() {
    if (!kIsWeb && Platform.isAndroid) {
      _pipeline = AudioPipeline(
        androidAudioEffects: [_equalizer, _loudnessEnhancer],
      );
      // Explicitly disable offload scheduling so Android audio effects are not bypassed by DSP offload.
      // Also disable handleInterruptions so just_audio does not auto-play on focus restoration when paused.
      _player = AudioPlayer(
        audioPipeline: _pipeline,
        androidOffloadSchedulingEnabled: false,
        handleInterruptions: false,
        audioLoadConfiguration: const AudioLoadConfiguration(
          androidLoadControl: AndroidLoadControl(
            minBufferDuration: Duration(seconds: 12),
            maxBufferDuration: Duration(seconds: 40),
            bufferForPlaybackDuration: Duration(milliseconds: 900),
            bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 2000),
          ),
        ),
      );
    } else {
      _pipeline = AudioPipeline();
      _player = AudioPlayer(handleInterruptions: false);
    }
    _init();
  }

  AudioPlayer get player => _player;
  AndroidEqualizer get equalizer => _equalizer;
  AndroidLoudnessEnhancer get loudnessEnhancer => _loudnessEnhancer;

  Future<void> _init() async {
    // 1. Configure AudioSession for music playback, Bluetooth & interruptions
    try {
      _session = await AudioSession.instance;
      await _session?.configure(
        const AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionMode: AVAudioSessionMode.defaultMode,
          androidAudioAttributes: AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          androidWillPauseWhenDucked: false,
        ),
      );

      _interruptionSub = _session?.interruptionEventStream.listen(
        handleAudioInterruption,
      );

      // Handle headphones unplugged (becoming noisy)
      _noisySub = _session?.becomingNoisyEventStream.listen((_) {
        _playInterrupted = false;
        _player.pause();
      });
    } catch (e) {
      // AudioSession setup error fallback
    }

    // 2. Re-apply equalizer whenever ExoPlayer allocates a new Android AudioSession ID
    if (!kIsWeb && Platform.isAndroid) {
      _audioSessionIdSub = _player.androidAudioSessionIdStream.listen((sessionId) {
        if (sessionId != null) {
          Future.delayed(const Duration(milliseconds: 200), () {
            applyEqualizer(
              enabled: _eqEnabled,
              gains: _eqGains,
              bassBoost: _eqBassBoost,
              force: true,
            );
          });
        }
      });
    }

    // 3. Broadcast playback events to AudioService for notification and lock screen controls
    _playbackEventSub = _player.playbackEventStream.listen((PlaybackEvent event) {
      final playing = _player.playing;
      playbackState.add(playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 3],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[_player.processingState] ?? AudioProcessingState.idle,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ));
    }, onError: (Object e, StackTrace stackTrace) {
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        errorMessage: e.toString(),
      ));
    });

    // 4. Update mediaItem on track changes in playlists
    _currentIndexSub = _player.currentIndexStream.listen((index) {
      if (index != null && _player.sequence != null && index < _player.sequence!.length) {
        final currentSource = _player.sequence![index];
        if (currentSource.tag is MediaItem) {
          mediaItem.add(currentSource.tag as MediaItem);
        }
      }
    });
  }

  /// Applies equalizer and loudness enhancement directly to Android audio hardware
  Future<void> applyEqualizer({
    required bool enabled,
    required List<double> gains,
    required double bassBoost,
    bool force = false,
  }) async {
    final sig = '$enabled|${gains.map((g) => g.toStringAsFixed(2)).join(",")}|${bassBoost.toStringAsFixed(2)}';
    if (!force && sig == _lastAppliedEqSignature) {
      return;
    }
    _lastAppliedEqSignature = sig;

    _eqEnabled = enabled;
    _eqGains = List<double>.from(gains);
    _eqBassBoost = bassBoost;

    if (!kIsWeb && Platform.isAndroid) {
      final hasNonZeroBands = gains.any((g) => g.abs() > 0.05);
      // 1. Apply frequency bands via AndroidEqualizer (skip band IPC when disabled or completely flat)
      try {
        await _equalizer.setEnabled(enabled && hasNonZeroBands);
        if (enabled && hasNonZeroBands) {
          final params = await _equalizer.parameters.timeout(
            const Duration(milliseconds: 1200),
          );
          final bands = params.bands;
          for (int i = 0; i < bands.length; i++) {
            if (i < gains.length) {
              // Convert user dB (-10 to +10 dB) to just_audio unit (-1.0 to +1.0)
              final scaledGain = gains[i] / 10.0;
              final clampedGain = scaledGain.clamp(
                params.minDecibels,
                params.maxDecibels,
              );
              await bands[i].setGain(clampedGain);
            }
          }
        }
      } catch (e) {
        debugPrint('Equalizer bands apply notice: $e');
      }

      // 2. Apply bass boost via AndroidLoudnessEnhancer
      try {
        await _loudnessEnhancer.setEnabled(enabled && bassBoost > 0.0);
        if (enabled && bassBoost > 0.0) {
          // just_audio maps targetGain * 1000 into mB. 0.8 -> 800 mB = 8 dB boost
          final boostGain = (bassBoost * 0.8).clamp(0.0, 1.2);
          await _loudnessEnhancer.setTargetGain(boostGain);
        }
      } catch (e) {
        debugPrint('LoudnessEnhancer apply notice: $e');
      }
    }
  }

  @override
  Future<void> play() {
    _playInterrupted = false;
    return _player.play();
  }

  @override
  Future<void> pause() async {
    _playInterrupted = false;
    await _player.pause();
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.ready,
      playing: false,
      controls: [
        MediaControl.skipToPrevious,
        MediaControl.play,
        MediaControl.stop,
        MediaControl.skipToNext,
      ],
    ));
  }

  @override
  Future<void> stop() async {
    _playInterrupted = false;
    await _player.stop();
    playbackState.add(playbackState.value.copyWith(
      processingState: AudioProcessingState.idle,
      playing: false,
      controls: [
        MediaControl.play,
      ],
    ));
    return super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    // Completely stop audio and destroy foreground service when app is swiped away from Android recent tasks
    await stop();
  }

  @override
  Future<void> onNotificationDeleted() async {
    // Completely stop audio and release audio resources when notification is swiped away
    await stop();
  }

  @override
  Future<void> skipToNext() async {
    if (_player.hasNext) {
      await _player.seekToNext();
      return;
    }
    if (onNextStation != null) {
      await onNextStation!();
    }
  }

  @override
  Future<void> fastForward() => skipToNext();

  @override
  Future<void> rewind() => skipToPrevious();

  @override
  Future<void> skipToPrevious() async {
    if (_player.hasPrevious) {
      await _player.seekToPrevious();
      return;
    }
    if (onPreviousStation != null) {
      await onPreviousStation!();
    }
  }

  String _normalizePlayableUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    final cleanBase = ApiConfig.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    if (trimmed.startsWith('/api/') || trimmed.startsWith('/uploads/')) {
      return '$cleanBase$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasAuthority) {
      final path = parsed.path;
      final isInternalApi = path.startsWith('/api/m3u/') ||
          path.startsWith('/api/collections/') ||
          path.startsWith('/api/drive/') ||
          path.startsWith('/api/media/') ||
          path.startsWith('/uploads/');
      if (isInternalApi || parsed.host == 'isaiparavaifm.vercel.app') {
        final queryPart = parsed.hasQuery ? '?${parsed.query}' : '';
        return '$cleanBase$path$queryPart';
      }
    }
    return trimmed;
  }

  bool _isM3uPlaylist(String url) {
    final lower = url.toLowerCase();
    // Do not treat HLS live streams (.m3u8) as static track playlists
    if (lower.contains('.m3u8')) return false;
    return lower.contains('.m3u') || lower.contains('/api/m3u/') || lower.contains('/playlist.m3u');
  }

  /// Finds the separator comma before the display title on an `#EXTINF:` line,
  /// ignoring any commas inside quoted attribute values (e.g. `artist="A, B"`).
  @visibleForTesting
  static int findExtinfTitleCommaIndex(String line) {
    bool inQuotes = false;
    for (int i = 0; i < line.length; i++) {
      final ch = line.codeUnitAt(i);
      if (ch == 0x22 /* " */) {
        inQuotes = !inQuotes;
      } else if (ch == 0x2C /* , */ && !inQuotes) {
        return i;
      }
    }
    return -1;
  }

  Future<List<AudioSource>> _resolveM3uTracks(String m3uUrl, MediaItem parentMedia) async {
    final resolvedM3uUrl = _normalizePlayableUrl(m3uUrl);
    try {
      final response = await http.get(
        Uri.parse(resolvedM3uUrl),
        headers: {
          'Accept': 'audio/x-mpegurl, text/plain, */*',
          'User-Agent': 'IsaiParavaiRadio/1.0.0 (Android; ExoPlayer)'
        },
      ).timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) return [];
      final lines = response.body.split(RegExp(r'\r?\n'));
      final List<AudioSource> sources = [];
      String currentTitle = '';
      String currentArtist = '';
      String currentAlbum = '';
      String currentMusicDirector = '';
      String currentCover = '';
      String currentLyricsUrl = '';

      for (var line in lines) {
        line = line.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#EXTINF:')) {
          // 1. Artwork logo & optional synced lyrics URL
          final logoMatch = RegExp(r'tvg-logo="([^"]+)"', caseSensitive: false).firstMatch(line);
          if (logoMatch != null) currentCover = logoMatch.group(1) ?? '';

          final lyricsMatch = RegExp(r'lyrics-url="([^"]+)"', caseSensitive: false).firstMatch(line);
          if (lyricsMatch != null) {
            currentLyricsUrl = _normalizePlayableUrl(lyricsMatch.group(1) ?? '');
          }

          // 2. Album / Movie from attributes (prefer explicit album="..." over group-title="...")
          final explicitAlbumMatch = RegExp(r'(?:^|\s)album="([^"]+)"', caseSensitive: false).firstMatch(line);
          final groupAlbumMatch = RegExp(r'group-title="([^"]+)"', caseSensitive: false).firstMatch(line);
          final rawAlbumAttr = (explicitAlbumMatch?.group(1) ?? groupAlbumMatch?.group(1) ?? '').trim();
          if (rawAlbumAttr.isNotEmpty && !rawAlbumAttr.toLowerCase().contains('my_playlists')) {
            currentAlbum = rawAlbumAttr;
          }

          // 3. Singers / Artist & Music Director from attributes (prefer explicit artist="..." over tvg-name)
          final explicitArtistMatch = RegExp(r'(?:^|\s)artist="([^"]+)"', caseSensitive: false).firstMatch(line);
          final tvgArtistMatch = RegExp(r'tvg-name="([^"]+)"', caseSensitive: false).firstMatch(line);
          final rawArtistAttr = (explicitArtistMatch?.group(1) ?? tvgArtistMatch?.group(1) ?? '').trim();
          if (rawArtistAttr.isNotEmpty && !rawArtistAttr.toLowerCase().contains('my_playlists')) {
            currentArtist = rawArtistAttr;
          }

          final musicDirMatch = RegExp(r'music-director="([^"]+)"', caseSensitive: false).firstMatch(line);
          if (musicDirMatch != null) {
            currentMusicDirector = musicDirMatch.group(1)?.trim() ?? '';
          }

          // 4. Title and Movie from track name (ignore commas inside quoted attributes)
          final commaIdx = findExtinfTitleCommaIndex(line);
          if (commaIdx != -1) {
            final raw = line.substring(commaIdx + 1).trim();

            // Check if title has (From "Movie") or (Movie)
            final fromMatch = RegExp(
              r'\((?:from\s+)?([^\)]+)\)|\[(?:from\s+)?([^\]]+)\]',
              caseSensitive: false,
            ).firstMatch(raw);
            if (fromMatch != null) {
              final extracted =
                  (fromMatch.group(1) ?? fromMatch.group(2) ?? '').trim();
              final movie = extracted
                  .replaceAll('"', '')
                  .replaceAll("'", '')
                  .replaceFirst(RegExp(r'^from\s+', caseSensitive: false), '')
                  .trim();
              if (movie.isNotEmpty && !movie.toLowerCase().contains('my_playlists') && currentAlbum.isEmpty) {
                currentAlbum = movie;
              }
            }

            if (raw.contains(' - ')) {
              final parts = raw.split(' - ');
              if (currentArtist.isEmpty) {
                final potentialArtist = parts[0].trim();
                if (!potentialArtist.toLowerCase().contains('my_playlists')) {
                  currentArtist = potentialArtist;
                }
              }
              currentTitle = parts.sublist(1).join(' - ').trim();
            } else {
              currentTitle = raw;
            }
          }
        } else if (!line.startsWith('#') && (line.startsWith('http://') || line.startsWith('https://') || line.startsWith('/'))) {
          var trackUrl = _normalizePlayableUrl(line);
          if (trackUrl.startsWith('/')) {
            final baseUri = Uri.parse(resolvedM3uUrl);
            trackUrl = '${baseUri.scheme}://${baseUri.host}${baseUri.hasPort ? ':${baseUri.port}' : ''}$trackUrl';
          }

          final cleanAlbum = currentAlbum.isNotEmpty
              ? currentAlbum
              : ((parentMedia.album != null && !parentMedia.album!.toLowerCase().contains('my_playlists'))
                  ? parentMedia.album
                  : (parentMedia.title.isNotEmpty ? parentMedia.title : null));

          final cleanArtist = (currentArtist.isNotEmpty && !currentArtist.toLowerCase().contains('my_playlists'))
              ? currentArtist
              : ((parentMedia.artist != null && !parentMedia.artist!.toLowerCase().contains('my_playlists'))
                  ? parentMedia.artist
                  : null);

          final mergedExtras = <String, dynamic>{
            if (parentMedia.extras != null) ...parentMedia.extras!,
            if (currentLyricsUrl.isNotEmpty) 'lyricsUrl': currentLyricsUrl,
            if (cleanArtist != null && cleanArtist.isNotEmpty) 'singers': cleanArtist,
            if (cleanAlbum != null && cleanAlbum.isNotEmpty) 'trackAlbum': cleanAlbum,
            if (currentMusicDirector.isNotEmpty) 'musicDirector': currentMusicDirector,
          };

          final trackTag = MediaItem(
            id: trackUrl,
            album: cleanAlbum,
            title: currentTitle.isNotEmpty ? currentTitle : 'Track ${sources.length + 1}',
            artist: cleanArtist,
            artUri: currentCover.isNotEmpty ? Uri.tryParse(currentCover) : parentMedia.artUri,
            extras: mergedExtras,
          );

          sources.add(AudioSource.uri(Uri.parse(trackUrl), tag: trackTag));
          currentTitle = '';
          currentArtist = '';
          currentAlbum = '';
          currentMusicDirector = '';
          currentCover = '';
          currentLyricsUrl = '';
        }
      }
      return sources;
    } catch (e) {
      debugPrint('Error resolving M3U playlist: $e');
      return [];
    }
  }

  void _reapplyEqualizer() {
    Future.delayed(const Duration(milliseconds: 300), () {
      applyEqualizer(
        enabled: _eqEnabled,
        gains: _eqGains,
        bassBoost: _eqBassBoost,
      );
    });
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (_player.sequence != null && index >= 0 && index < _player.sequence!.length) {
      await _player.seek(Duration.zero, index: index);
      await _player.play();
    }
  }

  @override
  Future<void> playMediaItem(
    MediaItem mediaItem, {
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    this.mediaItem.add(mediaItem);
    try {
      final streamUrl = _normalizePlayableUrl(mediaItem.id);
      if (_isM3uPlaylist(streamUrl)) {
        final sources = await _resolveM3uTracks(streamUrl, mediaItem);
        if (sources.isEmpty) {
          throw Exception('Playlist unavailable or empty');
        }
        final playlist = ConcatenatingAudioSource(
          useLazyPreparation: true,
          children: sources,
        );
        final trackItems = sources
            .whereType<UriAudioSource>()
            .map((s) => s.tag as MediaItem)
            .toList();
        queue.add(trackItems);

        final safeIndex = (initialIndex != null &&
                initialIndex >= 0 &&
                initialIndex < trackItems.length)
            ? initialIndex
            : 0;
        final safePosition = (initialPosition != null && initialPosition > Duration.zero)
            ? initialPosition
            : Duration.zero;

        if (trackItems.isNotEmpty) {
          this.mediaItem.add(trackItems[safeIndex]);
        }
        await _player.setAudioSource(
          playlist,
          initialIndex: safeIndex,
          initialPosition: safePosition,
        );
        await _player.play();
        _reapplyEqualizer();
        return;
      }

      // Default single station or HLS live stream
      queue.add([mediaItem]);
      await _player.setAudioSource(
        AudioSource.uri(
          Uri.parse(streamUrl),
          tag: mediaItem,
        ),
      );
      await _player.play();
      _reapplyEqualizer();
    } catch (e) {
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        errorMessage: 'Unable to stream audio: $e',
      ));
      rethrow;
    }
  }

  @visibleForTesting
  void handleAudioInterruption(AudioInterruptionEvent event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          final ducked = (_userVolume * 0.4).clamp(0.0, 1.0);
          _player.setVolume(ducked);
          break;
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          if (_player.playing) {
            _playInterrupted = true;
            _player.pause();
          }
          break;
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _player.setVolume(_userVolume);
          break;
        case AudioInterruptionType.pause:
          if (_playInterrupted && !_player.playing) {
            _playInterrupted = false;
            _player.play();
          } else {
            _playInterrupted = false;
          }
          break;
        case AudioInterruptionType.unknown:
          _playInterrupted = false;
          break;
      }
    }
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'setVolume' && extras != null && extras.containsKey('volume')) {
      final vol = (extras['volume'] as num).toDouble();
      _userVolume = vol.clamp(0.0, 1.0);
      await _player.setVolume(_userVolume);
    }
  }

  Future<void> release() async {
    await _interruptionSub?.cancel();
    await _noisySub?.cancel();
    await _audioSessionIdSub?.cancel();
    await _playbackEventSub?.cancel();
    await _currentIndexSub?.cancel();
    await _player.dispose();
  }
}
