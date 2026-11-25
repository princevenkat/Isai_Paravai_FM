import 'package:shared_preferences/shared_preferences.dart';

class FavoritesService {
  static const String _favoritesKey = 'user_favorite_station_ids';
  static const String _recentlyPlayedKey = 'user_recently_played_station_ids';

  final SharedPreferences _prefs;

  FavoritesService(this._prefs);

  static Future<FavoritesService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return FavoritesService(prefs);
  }

  List<String> getFavoriteIds() {
    return _prefs.getStringList(_favoritesKey) ?? [];
  }

  Future<bool> isFavorite(String stationId) async {
    final favorites = getFavoriteIds();
    return favorites.contains(stationId);
  }

  Future<void> toggleFavorite(String stationId) async {
    final favorites = getFavoriteIds().toList();
    if (favorites.contains(stationId)) {
      favorites.remove(stationId);
    } else {
      favorites.add(stationId);
    }
    await _prefs.setStringList(_favoritesKey, favorites);
  }

  Future<void> addFavorite(String stationId) async {
    final favorites = getFavoriteIds().toList();
    if (!favorites.contains(stationId)) {
      favorites.add(stationId);
      await _prefs.setStringList(_favoritesKey, favorites);
    }
  }

  Future<void> removeFavorite(String stationId) async {
    final favorites = getFavoriteIds().toList();
    if (favorites.contains(stationId)) {
      favorites.remove(stationId);
      await _prefs.setStringList(_favoritesKey, favorites);
    }
  }

  List<String> getRecentlyPlayedIds() {
    return _prefs.getStringList(_recentlyPlayedKey) ?? [];
  }

  Future<void> addRecentlyPlayed(String stationId) async {
    final recent = getRecentlyPlayedIds().toList();
    recent.remove(stationId);
    recent.insert(0, stationId);
    // Keep maximum 20 recent stations
    if (recent.length > 20) {
      recent.removeRange(20, recent.length);
    }
    await _prefs.setStringList(_recentlyPlayedKey, recent);
  }
}
