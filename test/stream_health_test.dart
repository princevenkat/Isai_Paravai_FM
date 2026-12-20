import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/services/audio/radio_audio_handler.dart';
import 'package:fmradio/services/audio/radio_player_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HealthTestAudioHandler extends BaseAudioHandler {
  final List<String> playedUrls = [];

  @override
  Future<void> playMediaItem(MediaItem mediaItem) async {
    playedUrls.add(mediaItem.id);
    this.mediaItem.add(mediaItem);
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.buffering,
        playing: false,
      ),
    );
  }

  void emitPlaying() {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.ready,
        playing: true,
      ),
    );
  }

  void emitBuffering() {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.buffering,
        playing: false,
      ),
    );
  }
}

RadioStation _liveStation(String id) => RadioStation(
      id: id,
      name: 'Live $id',
      description: '',
      category: 'tamil_fm',
      location: 'Chennai',
      logoUrl: 'https://example.com/$id.png',
      streamUrl: 'https://example.com/$id.mp3',
      websiteUrl: '',
      status: StationStatus.verifiedLive,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Stream health monitoring', () {
    test('live stream with advancing position stays playing with no reconnect',
        () async {
      final handler = _HealthTestAudioHandler();
      var posMs = 0;
      final service = RadioPlayerService(
        audioHandler: handler,
        positionProvider: () {
          posMs += 500;
          return Duration(milliseconds: posMs);
        },
        healthCheckInterval: const Duration(milliseconds: 25),
      );

      await service.playStation(_liveStation('s1'));
      handler.emitPlaying();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(handler.playedUrls.length, 1);
      expect(service.state.status, PlayerStatus.playing);
      service.dispose();
    });

    test('connected stream with stalled position triggers dead-stream reconnect',
        () async {
      final handler = _HealthTestAudioHandler();
      const fixedPos = Duration(seconds: 10);
      final service = RadioPlayerService(
        audioHandler: handler,
        positionProvider: () => fixedPos,
        healthCheckInterval: const Duration(milliseconds: 25),
      );

      await service.playStation(_liveStation('s1'));
      handler.emitPlaying();
      // 2 stalled health checks + 1s initial backoff
      await Future<void>.delayed(const Duration(milliseconds: 1150));

      expect(handler.playedUrls.length, greaterThanOrEqualTo(2));
      service.dispose();
    });

    test('position reset during reconnection does not false-trigger stall',
        () async {
      final handler = _HealthTestAudioHandler();
      var posMs = 30000;
      final service = RadioPlayerService(
        audioHandler: handler,
        positionProvider: () => Duration(milliseconds: posMs),
        healthCheckInterval: const Duration(milliseconds: 25),
      );

      await service.playStation(_liveStation('s1'));
      handler.emitPlaying();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Switch to reconnecting and reset stream position back to 0, then advance
      await service.playStation(_liveStation('s1'), forceReload: true);
      posMs = 0;
      handler.emitPlaying();
      posMs = 1000;
      await Future<void>.delayed(const Duration(milliseconds: 35));
      posMs = 2000;
      await Future<void>.delayed(const Duration(milliseconds: 35));

      expect(handler.playedUrls.length, 2);
      expect(service.state.status, PlayerStatus.playing);
      service.dispose();
    });

    test('long buffering triggers watchdog reconnect and recovers cleanly',
        () async {
      final handler = _HealthTestAudioHandler();
      final service = RadioPlayerService(
        audioHandler: handler,
        positionProvider: () => Duration.zero,
        bufferingWatchdogDuration: const Duration(milliseconds: 40),
      );

      await service.playStation(_liveStation('s1'));
      handler.emitBuffering();
      // Watchdog triggers at ~40ms, retry backoff 1s -> reconnects
      await Future<void>.delayed(const Duration(milliseconds: 1150));

      expect(handler.playedUrls.length, greaterThanOrEqualTo(2));
      handler.emitPlaying();
      await Future<void>.delayed(Duration.zero);
      expect(service.state.status, PlayerStatus.playing);
      service.dispose();
    });

    test('station change resets old station health timer cleanly', () async {
      final handler = _HealthTestAudioHandler();
      var posMs = 0;
      final service = RadioPlayerService(
        audioHandler: handler,
        positionProvider: () => Duration(milliseconds: posMs),
        healthCheckInterval: const Duration(milliseconds: 30),
      );

      // Station 1 stalls once
      await service.playStation(_liveStation('s1'));
      handler.emitPlaying();
      await Future<void>.delayed(const Duration(milliseconds: 35));

      // Switch to Station 2 which advances normally
      await service.playStation(_liveStation('s2'));
      handler.emitPlaying();
      posMs += 1000;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      posMs += 1000;
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(service.state.currentStation?.id, 's2');
      expect(service.state.status, PlayerStatus.playing);
      expect(handler.playedUrls.where((u) => u.contains('s1')).length, 1);
      service.dispose();
    });
  });

  group('RadioAudioHandler ducking volume preservation', () {
    test('duck and unduck restore exact user volume instead of 1.0', () async {
      final handler = RadioAudioHandler();
      await handler.customAction('setVolume', {'volume': 0.35});
      expect(handler.userVolume, closeTo(0.35, 0.001));
      expect(handler.player.volume, closeTo(0.35, 0.001));

      handler.handleAudioInterruption(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      expect(handler.player.volume, closeTo(0.14, 0.01));

      handler.handleAudioInterruption(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      expect(handler.player.volume, closeTo(0.35, 0.001));
      await handler.release();
    });
  });
}
