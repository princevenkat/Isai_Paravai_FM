import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/services/audio/radio_player_service.dart';
import 'package:fmradio/services/network/connectivity_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioHandler extends BaseAudioHandler {
  final List<String> playedIds = [];
  bool throwOnPlay = false;

  @override
  Future<void> playMediaItem(MediaItem mediaItem) async {
    playedIds.add(mediaItem.id);
    if (throwOnPlay) {
      throw Exception('Stream unreachable');
    }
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

  void emitError([String msg = 'Socket timeout']) {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.error,
        playing: false,
        errorMessage: msg,
      ),
    );
  }

  @override
  Future<void> pause() async {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.ready,
        playing: false,
      ),
    );
  }

  @override
  Future<void> stop() async {
    playbackState.add(
      playbackState.value.copyWith(
        processingState: AudioProcessingState.idle,
        playing: false,
      ),
    );
  }
}

class _FakeConnectivityService implements ConnectivityService {
  final _connCtrl = StreamController<bool>.broadcast();
  final _transCtrl = StreamController<List<ConnectivityResult>>.broadcast();
  bool _hasConn = true;

  @override
  bool get hasConnection => _hasConn;

  @override
  Stream<bool> get onConnectivityChanged => _connCtrl.stream;

  @override
  Stream<List<ConnectivityResult>> get onTransportChanged => _transCtrl.stream;

  void emitConnection(bool connected) {
    _hasConn = connected;
    _connCtrl.add(connected);
  }

  void emitTransport(List<ConnectivityResult> results) {
    _transCtrl.add(results);
  }

  @override
  void dispose() {
    _connCtrl.close();
    _transCtrl.close();
  }
}

class _SlowConnectivity implements Connectivity {
  final Completer<List<ConnectivityResult>> checkCompleter = Completer();
  final StreamController<List<ConnectivityResult>> changeCtrl =
      StreamController<List<ConnectivityResult>>.broadcast();
  bool listened = false;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() =>
      checkCompleter.future;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged {
    listened = true;
    return changeCtrl.stream;
  }
}

RadioStation _makeStation(
  String id, {
  StationStatus status = StationStatus.verifiedLive,
  String streamUrl = 'https://example.com/stream.mp3',
}) {
  return RadioStation(
    id: id,
    name: 'Station $id',
    description: 'Test station',
    category: 'tamil_fm',
    location: 'Chennai',
    logoUrl: 'https://example.com/logo.png',
    streamUrl: streamUrl,
    websiteUrl: '',
    status: status,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('RadioPlayerService retry & reconnect handling', () {
    test('repeated errors exhaust retries and settle on PlayerStatus.error',
        () async {
      final handler = _FakeAudioHandler()..throwOnPlay = true;
      final conn = _FakeConnectivityService();
      final service = RadioPlayerService(
        audioHandler: handler,
        connectivityService: conn,
      );

      final s1 = _makeStation('s1');
      await service.playStation(s1);
      expect(service.state.status, PlayerStatus.reconnecting);

      // Drive 3 more error failures (total 4 retry attempts)
      for (int i = 0; i < 3; i++) {
        handler.emitError('Error #$i');
        await Future<void>.delayed(Duration.zero);
      }
      // 5th error after max retries (4) must surface PlayerStatus.error
      handler.emitError('Final error');
      await Future<void>.delayed(Duration.zero);

      expect(service.state.status, PlayerStatus.error);
      service.dispose();
      conn.dispose();
    });

    test('rapid network changes trigger clean immediate recovery without errors',
        () async {
      final handler = _FakeAudioHandler();
      final conn = _FakeConnectivityService();
      final service = RadioPlayerService(
        audioHandler: handler,
        connectivityService: conn,
      );

      await service.playStation(_makeStation('s1'));
      await Future<void>.delayed(Duration.zero);
      expect(handler.playedIds.length, 1);

      // Rapid Wi-Fi -> offline -> mobile data flaps
      conn.emitConnection(false);
      conn.emitConnection(true);
      conn.emitTransport([ConnectivityResult.mobile]);
      conn.emitTransport([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Only the scheduled micro-timer fires once cleanly for s1
      expect(handler.playedIds.length, greaterThanOrEqualTo(2));
      expect(service.state.currentStation?.id, 's1');

      handler.emitPlaying();
      await Future<void>.delayed(Duration.zero);
      expect(service.state.status, PlayerStatus.playing);

      service.dispose();
      conn.dispose();
    });

    test('switching stations during retry cancels old station retry', () async {
      final handler = _FakeAudioHandler()..throwOnPlay = true;
      final conn = _FakeConnectivityService();
      final service = RadioPlayerService(
        audioHandler: handler,
        connectivityService: conn,
      );

      final s1 = _makeStation('s1');
      final s2 = _makeStation('s2', streamUrl: 'https://example.com/s2.mp3');

      await service.playStation(s1);
      expect(service.state.status, PlayerStatus.reconnecting);

      // User switches to s2 while s1's retry timer is pending
      handler.throwOnPlay = false;
      await service.playStation(s2);
      handler.emitPlaying();

      await Future<void>.delayed(const Duration(milliseconds: 1200));

      expect(service.state.currentStation?.id, 's2');
      expect(service.state.status, PlayerStatus.playing);
      expect(handler.playedIds.last, 'https://example.com/s2.mp3');

      service.dispose();
      conn.dispose();
    });

    test('manual pause and stop during reconnection cancel pending retry',
        () async {
      final handler = _FakeAudioHandler()..throwOnPlay = true;
      final conn = _FakeConnectivityService();
      final service = RadioPlayerService(
        audioHandler: handler,
        connectivityService: conn,
      );

      await service.playStation(_makeStation('s1'));
      expect(service.state.status, PlayerStatus.reconnecting);
      final countBeforePause = handler.playedIds.length;

      await service.pause();
      expect(service.state.status, PlayerStatus.paused);

      // Wait past the 1s backoff window and fire network change
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      conn.emitTransport([ConnectivityResult.mobile]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handler.playedIds.length, countBeforePause);
      expect(service.state.status, PlayerStatus.paused);

      // Now test stop() during reconnection
      handler.throwOnPlay = true;
      await service.playStation(_makeStation('s2'));
      expect(service.state.status, PlayerStatus.reconnecting);
      final countBeforeStop = handler.playedIds.length;

      await service.stop();
      expect(service.state.status, PlayerStatus.idle);

      await Future<void>.delayed(const Duration(milliseconds: 1150));
      expect(handler.playedIds.length, countBeforeStop);
      expect(service.state.status, PlayerStatus.idle);

      service.dispose();
      conn.dispose();
    });

    test('demo/unplayable station does not arm reconnect after network change',
        () async {
      final handler = _FakeAudioHandler();
      final conn = _FakeConnectivityService();
      final service = RadioPlayerService(
        audioHandler: handler,
        connectivityService: conn,
      );

      final demoStation = _makeStation(
        'demo1',
        status: StationStatus.demoOnly,
        streamUrl: '',
      );
      await service.playStation(demoStation);

      expect(service.state.status, PlayerStatus.error);
      expect(handler.playedIds, isEmpty);

      // Network switches should NOT trigger reconnect on unplayable station
      conn.emitConnection(false);
      conn.emitConnection(true);
      conn.emitTransport([ConnectivityResult.mobile]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handler.playedIds, isEmpty);
      expect(service.state.status, PlayerStatus.error);

      service.dispose();
      conn.dispose();
    });
  });

  group('ConnectivityService lifecycle', () {
    test('dispose before initial checkConnectivity completes prevents listener leak',
        () async {
      final slow = _SlowConnectivity();
      final connService = ConnectivityService(connectivity: slow);

      // Dispose immediately before checkConnectivity resolves
      connService.dispose();
      slow.checkCompleter.complete([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);

      expect(slow.listened, isFalse);
      await slow.changeCtrl.close();
    });
  });
}
