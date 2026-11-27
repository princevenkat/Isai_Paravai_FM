import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

class RadioAudioHandler extends BaseAudioHandler with SeekHandler {
  final AndroidEqualizer _equalizer = AndroidEqualizer();
  final AndroidLoudnessEnhancer _loudnessEnhancer = AndroidLoudnessEnhancer();
  late final AudioPipeline _pipeline;
  late final AudioPlayer _player;
  AudioSession? _session;

  // Cached EQ settings to re-apply upon station changes
  bool _eqEnabled = true;
  List<double> _eqGains = const [0.0, 0.0, 0.0, 0.0, 0.0];
  double _eqBassBoost = 0.2;

  // Interruption state tracking
  bool _playInterrupted = false;

  // Callbacks for next/previous station switching
  Future<void> Function()? onNextStation;
  Future<void> Function()? onPreviousStation;

  RadioAudioHandler() {
    _pipeline = AudioPipeline(
      androidAudioEffects: [_equalizer, _loudnessEnhancer],
    );
    // Explicitly disable offload scheduling so Android audio effects are not bypassed by DSP offload.
    // Also disable handleInterruptions so just_audio does not auto-play on focus restoration when paused.
    _player = AudioPlayer(
      audioPipeline: _pipeline,
      androidOffloadSchedulingEnabled: false,
      handleInterruptions: false,
    );
    _init();
  }

  AudioPlayer get player => _player;
  AndroidEqualizer get equalizer => _equalizer;
  AndroidLoudnessEnhancer get loudnessEnhancer => _loudnessEnhancer;

  Future<void> _init() async {
    // 1. Configure AudioSession for music playback & interruptions
    try {
      _session = await AudioSession.instance;
      await _session?.configure(const AudioSessionConfiguration.music());

      _session?.interruptionEventStream.listen((event) {
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              _player.setVolume(0.5);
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
              _player.setVolume(1.0);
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
      });

      // Handle headphones unplugged (becoming noisy)
      _session?.becomingNoisyEventStream.listen((_) {
        _playInterrupted = false;
        _player.pause();
      });
    } catch (e) {
      // AudioSession setup error fallback
    }

    // 2. Re-apply equalizer whenever ExoPlayer allocates a new Android AudioSession ID
    if (!kIsWeb && Platform.isAndroid) {
      _player.androidAudioSessionIdStream.listen((sessionId) {
        if (sessionId != null) {
          Future.delayed(const Duration(milliseconds: 200), () {
            applyEqualizer(
              enabled: _eqEnabled,
              gains: _eqGains,
              bassBoost: _eqBassBoost,
            );
          });
        }
      });
    }

    // 3. Broadcast playback events to AudioService for notification and lock screen controls
    _player.playbackEventStream.listen((PlaybackEvent event) {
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
  }

  /// Applies equalizer and loudness enhancement directly to Android audio hardware
  Future<void> applyEqualizer({
    required bool enabled,
    required List<double> gains,
    required double bassBoost,
  }) async {
    _eqEnabled = enabled;
    _eqGains = List<double>.from(gains);
    _eqBassBoost = bassBoost;

    if (!kIsWeb && Platform.isAndroid) {
      // 1. Apply frequency bands via AndroidEqualizer
      try {
        await _equalizer.setEnabled(enabled);
        if (enabled) {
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
    if (onNextStation != null) {
      await onNextStation!();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (onPreviousStation != null) {
      await onPreviousStation!();
    }
  }

  @override
  Future<void> playMediaItem(MediaItem mediaItem) async {
    this.mediaItem.add(mediaItem);
    try {
      // Set audio source with proper stream configuration
      await _player.setAudioSource(
        AudioSource.uri(
          Uri.parse(mediaItem.id),
          tag: mediaItem,
        ),
      );
      await _player.play();

      // Ensure active equalizer profile is re-applied to the newly active AudioTrack
      Future.delayed(const Duration(milliseconds: 300), () {
        applyEqualizer(
          enabled: _eqEnabled,
          gains: _eqGains,
          bassBoost: _eqBassBoost,
        );
      });
    } catch (e) {
      playbackState.add(playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        errorMessage: 'Unable to stream audio: $e',
      ));
      rethrow;
    }
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'setVolume' && extras != null && extras.containsKey('volume')) {
      final vol = (extras['volume'] as num).toDouble();
      await _player.setVolume(vol.clamp(0.0, 1.0));
    }
  }

  Future<void> release() async {
    await _player.dispose();
  }
}
