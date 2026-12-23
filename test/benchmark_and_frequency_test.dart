import 'package:flutter_test/flutter_test.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/features/player/widgets/fm_tuner_radio_view.dart';
import 'package:fmradio/services/analytics/playback_benchmark_service.dart';
import 'package:fmradio/services/audio/radio_audio_handler.dart';

void main() {
  group('PlaybackBenchmarkService accuracy', () {
    setUp(() {
      PlaybackBenchmarkService.instance.resetForTest();
    });

    test('records startup latency and p95 only when ready audio starts', () async {
      final b = PlaybackBenchmarkService.instance;
      b.markPlayStarted('s1', 'Station 1');
      await Future<void>.delayed(const Duration(milliseconds: 15));
      b.markFirstAudioReady('s1', 'Station 1');

      expect(b.totalPlayAttempts, 1);
      expect(b.successfulStarts, 1);
      expect(b.lastStartupLatencyMs, greaterThanOrEqualTo(10));
      expect(b.p95StartupLatencyMs, equals(b.lastStartupLatencyMs));
      expect(b.playbackSuccessRate, 100.0);
    });

    test('cancelling startup before ready does not count as successful start',
        () {
      final b = PlaybackBenchmarkService.instance;
      b.markPlayStarted('s1', 'Station 1');
      b.cancelPendingStartup();
      b.markFirstAudioReady('s1', 'Station 1');

      expect(b.totalPlayAttempts, 1);
      expect(b.successfulStarts, 0);
      expect(b.playbackSuccessRate, 0.0);
    });

    test('tracks buffering duration when buffering window ends', () async {
      final b = PlaybackBenchmarkService.instance;
      b.markRebuffer('s1', 'Station 1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      b.endBufferingWindow();

      expect(b.totalRebuffers, 1);
      expect(b.totalBufferingMs, greaterThanOrEqualTo(15));
    });

    test('retries do not inflate user playAttempts or playbackSuccessRate',
        () async {
      final b = PlaybackBenchmarkService.instance;
      b.markPlayStarted('s1', 'Station 1', isRetry: false);
      b.markReconnectAttempt('s1', 'Station 1', reason: 'timeout');
      b.markPlayStarted('s1', 'Station 1', isRetry: true);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      b.markFirstAudioReady('s1', 'Station 1');
      b.markReconnectSuccess('s1', 'Station 1');

      expect(b.totalPlayAttempts, 1);
      expect(b.successfulStarts, 0); // initial attempt didn't start
      expect(b.recoveredStarts, 1); // recovered via retry
      expect(b.initialPlaySuccessRate, 0.0);
      expect(b.playbackSuccessRate, 100.0); // effective playback rate <= 100%
      expect(b.totalReconnectAttempts, 1);
      expect(b.totalReconnectSuccesses, 1);
      expect(b.reconnectSuccessRate, 100.0);
    });
  });

  group('FM frequency distinction', () {
    RadioStation stWithFreq(String freq) => RadioStation(
          id: 'st_1',
          name: 'Radio',
          description: '',
          category: 'tamil_fm',
          location: 'Chennai',
          logoUrl: '',
          streamUrl: 'https://example.com/a.mp3',
          websiteUrl: '',
          status: StationStatus.verifiedLive,
          frequency: freq,
        );

    test('marks valid MHz frequency as real FM', () {
      final info = resolveStationFrequencyInfo(stWithFreq('98.3 MHz'));
      expect(info.isRealFm, isTrue);
      expect(info.frequencyMhz, 98.3);
    });

    test('marks empty frequency as virtual dial slot (isRealFm = false)', () {
      final info = resolveStationFrequencyInfo(stWithFreq(''));
      expect(info.isRealFm, isFalse);
      expect(info.frequencyMhz, inInclusiveRange(88.0, 108.0));
    });
  });

  group('M3U EXTINF title comma parsing', () {
    test('ignores commas inside quoted attributes such as multiple singers', () {
      const line =
          '#EXTINF:-1 tvg-name="P.Susheela, K.J.Yesudass - Kannan Oru Kai" '
          'artist="P.Susheela, K.J.Yesudass",P.Susheela, K.J.Yesudass - Kannan Oru Kai';
      final idx = RadioAudioHandler.findExtinfTitleCommaIndex(line);
      expect(idx, isNot(-1));
      expect(
        line.substring(idx + 1).trim(),
        'P.Susheela, K.J.Yesudass - Kannan Oru Kai',
      );
    });
  });
}
