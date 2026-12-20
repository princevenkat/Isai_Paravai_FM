import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/data/sources/remote_station_data_source.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _stationJson(String id, String name) => {
      'id': id,
      'name': name,
      'tamilName': '',
      'description': 'Desc $name',
      'language': 'Tamil',
      'category': 'tamil_fm',
      'location': 'Chennai',
      'logoUrl': 'https://example.com/$id.png',
      'streamUrl': 'https://example.com/$id.mp3',
      'websiteUrl': '',
      'status': 'live',
      'bitrate': 128,
      'isFeatured': false,
      'isVisible': true,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RemoteStationDataSource cache-first & refresh behavior', () {
    test('offline startup falls back to cached stations cleanly', () async {
      final cachedPayload = jsonEncode({
        'stations': [_stationJson('cached_1', 'Cached FM')]
      });
      SharedPreferences.setMockInitialValues({
        'cached_remote_stations_v1': cachedPayload,
      });

      final client = MockClient((_) async {
        throw const SocketException('No network');
      });
      final ds = RemoteStationDataSource(client: client);

      final stations = await ds.getStations();
      expect(stations.length, 1);
      expect(stations.first.id, 'cached_1');
      expect(stations.first.name, 'Cached FM');
    });

    test('offline startup with empty cache falls back to bundled stations',
        () async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((_) async {
        throw const SocketException('No network');
      });
      final ds = RemoteStationDataSource(client: client);

      final stations = await ds.getStations();
      expect(stations, isNotEmpty);
    });

    test('corrupted cache data does not crash and fetches remote or local',
        () async {
      SharedPreferences.setMockInitialValues({
        'cached_remote_stations_v1': '{not-valid-json[[[',
      });

      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'stations': [_stationJson('remote_1', 'Remote Fresh FM')]
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final ds = RemoteStationDataSource(client: client);

      final stations = await ds.getStations();
      expect(stations.length, 1);
      expect(stations.first.id, 'remote_1');
    });

    test('background refresh returns cache immediately then updates via callback',
        () async {
      SharedPreferences.setMockInitialValues({
        'cached_remote_stations_v1': jsonEncode({
          'stations': [_stationJson('old_1', 'Old Cached FM')]
        }),
      });

      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response(
          jsonEncode({
            'stations': [
              _stationJson('old_1', 'Old Cached FM'),
              _stationJson('new_2', 'New Background FM'),
            ]
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final ds = RemoteStationDataSource(client: client);

      List<RadioStation>? bgStations;
      final immediate = await ds.getStations(
        onBackgroundRefresh: (fresh) => bgStations = fresh,
      );

      // Immediate return is from cache (1 item)
      expect(immediate.length, 1);
      expect(immediate.first.id, 'old_1');

      // Wait for background refresh
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(bgStations, isNotNull);
      expect(bgStations!.length, 2);
      expect(bgStations!.last.id, 'new_2');
    });

    test('forced refresh bypasses cache and fetches latest network data',
        () async {
      SharedPreferences.setMockInitialValues({
        'cached_remote_stations_v1': jsonEncode({
          'stations': [_stationJson('old_1', 'Old Cached FM')]
        }),
      });

      int calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response(
          jsonEncode({
            'stations': [_stationJson('forced_$calls', 'Forced FM $calls')]
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final ds = RemoteStationDataSource(client: client);

      final result = await ds.getStations(forceRefresh: true);
      expect(calls, 1);
      expect(result.length, 1);
      expect(result.first.id, 'forced_1');
    });
  });
}
