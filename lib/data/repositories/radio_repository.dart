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

  RadioRepository({StationDataSource? dataSource})
      : _dataSource = dataSource ?? RemoteStationDataSource();

  Future<List<RadioStation>> getAllStations() async {
    final all = await _dataSource.getStations();
    return all.where((s) => s.isVisible).toList();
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

  Future<List<StationCategory>> getCategories() async {
    // 1. Fetch remote from MySQL backend first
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
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('cached_categories_v1', jsonEncode(list.map((c) => c.toJson()).toList()));
            return list;
          }
        }
      }
    } catch (_) {}

    // 2. Fallback to cached categories
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedJson = prefs.getString('cached_categories_v1');
      if (cachedJson != null && cachedJson.isNotEmpty) {
        final decoded = jsonDecode(cachedJson) as List<dynamic>;
        if (decoded.isNotEmpty) {
          return decoded.map((e) => StationCategory.fromJson(e as Map<String, dynamic>)).toList();
        }
      }
    } catch (_) {}

    // 3. Fallback to default categories
    return StationCategory.defaultCategories;
  }
}
