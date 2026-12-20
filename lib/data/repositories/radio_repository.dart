import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/config/api_config.dart';
import '../models/category_model.dart';
import '../models/radio_station.dart';
import '../sources/remote_station_data_source.dart';
import '../sources/station_data_source.dart';

class RadioRepository {
  final StationDataSource _dataSource;
  Future<List<RadioStation>>? _inFlightStations;
  Future<List<StationCategory>>? _inFlightCategories;
  List<StationCategory>? _cachedCategories;
  DateTime? _lastCategoriesFetchAt;

  RadioRepository({StationDataSource? dataSource})
      : _dataSource = dataSource ?? RemoteStationDataSource();

  Future<List<RadioStation>> getAllStations({
    bool forceRefresh = false,
    void Function(List<RadioStation> freshStations)? onBackgroundRefresh,
  }) async {
    if (!forceRefresh && _inFlightStations != null) {
      return _inFlightStations!;
    }

    Future<List<RadioStation>> task;
    final ds = _dataSource;
    if (ds is RemoteStationDataSource) {
      task = ds
          .getStations(
            forceRefresh: forceRefresh,
            onBackgroundRefresh: onBackgroundRefresh == null
                ? null
                : (fresh) => onBackgroundRefresh(
                      fresh.where((s) => s.isVisible).toList(),
                    ),
          )
          .then((all) => all.where((s) => s.isVisible).toList());
    } else {
      task = ds.getStations().then((all) => all.where((s) => s.isVisible).toList());
    }

    _inFlightStations = task.whenComplete(() => _inFlightStations = null);
    return _inFlightStations!;
  }

  Future<List<RadioStation>> getFeaturedStations() async {
    final all = await getAllStations();
    return all.where((s) => s.isFeatured).toList();
  }

  Future<List<RadioStation>> getStationsByCategory(String categoryId) async {
    final all = await getAllStations();
    if (categoryId == 'all') return all;
    return all.where((s) => s.category == categoryId).toList();
  }

  Future<List<RadioStation>> searchStations(String query) async {
    final all = await getAllStations();
    if (query.trim().isEmpty) return all;
    final lower = query.toLowerCase().trim();
    return all.where((s) {
      return s.name.toLowerCase().contains(lower) ||
          s.tamilName.toLowerCase().contains(lower) ||
          s.description.toLowerCase().contains(lower) ||
          s.location.toLowerCase().contains(lower) ||
          s.category.toLowerCase().contains(lower);
    }).toList();
  }

  Future<List<RadioStation>> getStationsByCity(String city) async {
    final all = await getAllStations();
    final lower = city.toLowerCase().trim();
    return all.where((s) => s.location.toLowerCase().contains(lower)).toList();
  }

  Future<RadioStation?> getStationById(String id) async {
    final all = await getAllStations();
    try {
      return all.firstWhere((s) => s.id == id);
    } catch (_) {
      return null;
    }
  }

  Future<List<StationCategory>> getCategories({bool forceRefresh = false}) async {
    // 1. Return in-memory cache immediately if fresh (< 2 min)
    if (!forceRefresh &&
        _cachedCategories != null &&
        _cachedCategories!.isNotEmpty &&
        _lastCategoriesFetchAt != null &&
        DateTime.now().difference(_lastCategoriesFetchAt!).inSeconds < 120) {
      return _cachedCategories!;
    }

    // 2. Cache-first from SharedPreferences for instant startup + background refresh
    if (!forceRefresh) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final cachedJson = prefs.getString('cached_categories_v1');
        if (cachedJson != null && cachedJson.isNotEmpty) {
          final decoded = jsonDecode(cachedJson) as List<dynamic>;
          if (decoded.isNotEmpty) {
            final list = decoded
                .map((e) => StationCategory.fromJson(e as Map<String, dynamic>))
                .toList();
            _cachedCategories = list;
            if (_lastCategoriesFetchAt == null ||
                DateTime.now().difference(_lastCategoriesFetchAt!).inSeconds >= 60) {
              _fetchCategoriesDeduplicated(); // fire-and-forget background refresh
            }
            return list;
          }
        }
      } catch (_) {}
    }

    // 3. Cold start or forced refresh
    final remote = await _fetchCategoriesDeduplicated();
    if (remote.isNotEmpty) return remote;

    return _cachedCategories ?? StationCategory.defaultCategories;
  }

  Future<List<StationCategory>> _fetchCategoriesDeduplicated() {
    if (_inFlightCategories != null) return _inFlightCategories!;
    final future = _fetchCategoriesRemote().whenComplete(() {
      _inFlightCategories = null;
    });
    _inFlightCategories = future;
    return future;
  }

  Future<List<StationCategory>> _fetchCategoriesRemote() async {
    try {
      final uri = Uri.parse(ApiConfig.categoriesUrl);
      final response = await http.get(uri).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        final contentType = response.headers['content-type'] ?? '';
        if (contentType.contains('application/json')) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          final list = (data['categories'] as List<dynamic>? ?? [])
              .map((e) => StationCategory.fromJson(e as Map<String, dynamic>))
              .toList();
          if (list.isNotEmpty) {
            _cachedCategories = list;
            _lastCategoriesFetchAt = DateTime.now();
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(
              'cached_categories_v1',
              jsonEncode(list.map((c) => c.toJson()).toList()),
            );
            return list;
          }
        }
      }
    } catch (_) {}
    return const [];
  }
}
