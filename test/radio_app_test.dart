import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/data/models/category_model.dart';
import 'package:fmradio/data/repositories/radio_repository.dart';
import 'package:fmradio/data/sources/station_data_source.dart';
import 'package:fmradio/services/audio/equalizer_service.dart';
import 'package:fmradio/services/audio/radio_player_service.dart';
import 'package:fmradio/services/storage/favorites_service.dart';

// Test implementation of DataSource
class MockStationDataSource implements StationDataSource {
  final List<RadioStation> stations;
  MockStationDataSource(this.stations);

  @override
  Future<List<RadioStation>> getStations() async => stations;
}

// Test implementation of BaseAudioHandler for pure unit test isolation
class MockAudioHandler extends BaseAudioHandler {
  bool isPlaying = false;

  @override
  Future<void> play() async {
    isPlaying = true;
    playbackState.add(playbackState.value.copyWith(
      playing: true,
      processingState: AudioProcessingState.ready,
    ));
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.ready,
    ));
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
    playbackState.add(playbackState.value.copyWith(
      playing: false,
      processingState: AudioProcessingState.idle,
    ));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. RadioStation Model Tests', () {
    test('Station serialization to and from JSON', () {
      const station = RadioStation(
        id: 'test_station_1',
        name: 'Test FM',
        tamilName: 'டெஸ்ட் FM',
        description: 'Test Radio Description',
        category: 'tamil_hits',
        location: 'Chennai',
        logoUrl: 'https://example.com/logo.png',
        streamUrl: 'https://example.com/stream.mp3',
        websiteUrl: 'https://example.com',
        status: StationStatus.verifiedLive,
        frequency: '99.9 FM',
        bitrate: 128,
        isFeatured: true,
      );

      final json = station.toJson();
      expect(json['id'], 'test_station_1');
      expect(json['name'], 'Test FM');
      expect(json['status'], 'verifiedLive');

      final fromJson = RadioStation.fromJson(json);
      expect(fromJson.id, station.id);
      expect(fromJson.name, station.name);
      expect(fromJson.tamilName, station.tamilName);
      expect(fromJson.status, StationStatus.verifiedLive);
      expect(fromJson.status.isPlayable, true);
    });

    test('Demo station should not be playable without live stream', () {
      const demoStation = RadioStation(
        id: 'demo_1',
        name: 'Demo FM',
        description: 'Terrestrial broadcast',
        category: 'chennai_fm',
        location: 'Chennai',
        logoUrl: 'https://example.com/logo.png',
        streamUrl: '',
        websiteUrl: 'https://example.com',
        status: StationStatus.demoOnly,
      );

      expect(demoStation.status.isPlayable, false);
      expect(demoStation.status.displayName, 'DEMO ONLY');
    });
  });

  group('2. Favorites Service Tests', () {
    late FavoritesService favoritesService;

    setUp(() {
      SharedPreferences.setMockInitialValues({
        'user_favorite_station_ids': ['station_1', 'station_2'],
        'user_recently_played_station_ids': ['station_2'],
      });
    });

    test('Add, check, and toggle favorites', () async {
      final prefs = await SharedPreferences.getInstance();
      favoritesService = FavoritesService(prefs);

      expect(favoritesService.getFavoriteIds(), ['station_1', 'station_2']);
      expect(await favoritesService.isFavorite('station_1'), true);
      expect(await favoritesService.isFavorite('station_3'), false);

      // Add station_3
      await favoritesService.addFavorite('station_3');
      expect(await favoritesService.isFavorite('station_3'), true);

      // Toggle station_1 (should remove)
      await favoritesService.toggleFavorite('station_1');
      expect(await favoritesService.isFavorite('station_1'), false);

      // Toggle station_1 again (should re-add)
      await favoritesService.toggleFavorite('station_1');
      expect(await favoritesService.isFavorite('station_1'), true);
    });

    test('Recently played management', () async {
      final prefs = await SharedPreferences.getInstance();
      favoritesService = FavoritesService(prefs);

      await favoritesService.addRecentlyPlayed('station_99');
      final recent = favoritesService.getRecentlyPlayedIds();
      expect(recent.first, 'station_99');
    });
  });

  group('3. Search and Category Filtering Tests', () {
    final mockStations = [
      const RadioStation(
        id: '1',
        name: 'Suryan FM',
        tamilName: 'சூரியன் FM',
        description: 'Sun Network FM',
        category: 'chennai_fm',
        location: 'Chennai',
        logoUrl: '',
        streamUrl: '',
        websiteUrl: '',
        status: StationStatus.demoOnly,
      ),
      const RadioStation(
        id: '2',
        name: 'AIR Tamil',
        tamilName: 'அகில இந்திய வானொலி தமிழ்',
        description: 'National Tamil News',
        category: 'news',
        location: 'New Delhi / Chennai',
        logoUrl: '',
        streamUrl: 'https://stream.air.com',
        websiteUrl: '',
        status: StationStatus.verifiedLive,
        isFeatured: true,
      ),
      const RadioStation(
        id: '3',
        name: '90s Tamil Melodies',
        tamilName: '90s தமிழ் மெலடிகள்',
        description: 'Classic 90s melodies',
        category: '90s_tamil',
        location: 'Madurai',
        logoUrl: '',
        streamUrl: 'https://stream.zeno.fm/melodies',
        websiteUrl: '',
        status: StationStatus.verifiedLive,
      ),
    ];

    late RadioRepository repo;

    setUp(() {
      repo = RadioRepository(dataSource: MockStationDataSource(mockStations));
    });

    test('Filter by category', () async {
      final news = await repo.getStationsByCategory('news');
      expect(news.length, 1);
      expect(news.first.name, 'AIR Tamil');

      final all = await repo.getStationsByCategory('all');
      expect(all.length, 3);
    });

    test('Search stations by English and Tamil text', () async {
      final resEnglish = await repo.searchStations('Melodies');
      expect(resEnglish.length, 1);
      expect(resEnglish.first.id, '3');

      final resTamil = await repo.searchStations('சூரியன்');
      expect(resTamil.length, 1);
      expect(resTamil.first.name, 'Suryan FM');

      final resLocation = await repo.searchStations('Madurai');
      expect(resLocation.length, 1);
      expect(resLocation.first.id, '3');
    });

    test('Featured stations query', () async {
      final featured = await repo.getFeaturedStations();
      expect(featured.length, 1);
      expect(featured.first.id, '2');
    });
  });

  group('4. Categories Model Verification', () {
    test('Default categories cover all required genres', () {
      final catIds = StationCategory.defaultCategories.map((c) => c.id).toSet();
      expect(catIds.contains('all'), true);
      expect(catIds.contains('tamil_fm'), true);
      expect(catIds.contains('my_playlists'), true);
      expect(catIds.contains('tamil_hits'), true);
      expect(catIds.contains('old_is_gold'), true);
      expect(catIds.contains('devotional'), true);
      expect(catIds.contains('news'), true);
    });
  });

  group('5. Radio Player State & Sleep Timer Tests', () {
    test('RadioPlayerState initial and copyWith behavior', () {
      const state = RadioPlayerState();
      expect(state.status, PlayerStatus.idle);
      expect(state.isPlaying, false);
      expect(state.isLoading, false);
      expect(state.volume, 1.0);

      final playingState = state.copyWith(
        status: PlayerStatus.playing,
        volume: 0.8,
      );
      expect(playingState.isPlaying, true);
      expect(playingState.volume, 0.8);
    });

    test('Sleep timer setting and cancellation', () async {
      final mockHandler = MockAudioHandler();
      final playerService = RadioPlayerService(audioHandler: mockHandler);

      expect(playerService.state.sleepTimerRemaining, isNull);

      playerService.startSleepTimer(const Duration(minutes: 15));
      expect(playerService.state.sleepTimerRemaining?.inMinutes, 15);

      playerService.cancelSleepTimer();
      expect(playerService.state.sleepTimerRemaining, isNull);

      playerService.dispose();
    });
  });

  group('6. Equalizer Service Tests', () {
    test('Default equalizer state and preset changes', () {
      final eq = EqualizerNotifier();
      expect(eq.state.isEnabled, true);
      expect(eq.state.preset, 'Flat');
      expect(eq.state.bandGains, [0.0, 0.0, 0.0, 0.0, 0.0]);

      eq.setPreset('Bass Boost');
      expect(eq.state.preset, 'Bass Boost');
      expect(eq.state.bandGains.first, 9.0);

      eq.setBandGain(0, 3.0);
      expect(eq.state.preset, 'Custom');
      expect(eq.state.bandGains.first, 3.0);

      eq.setBassBoost(0.75);
      expect(eq.state.bassBoost, 0.75);

      eq.setVirtualizer(0.5);
      expect(eq.state.virtualizer, 0.5);

      eq.toggleEnabled(false);
      expect(eq.state.isEnabled, false);

      eq.reset();
      expect(eq.state.preset, 'Flat');
      expect(eq.state.bandGains, [0.0, 0.0, 0.0, 0.0, 0.0]);
    });
  });
}
