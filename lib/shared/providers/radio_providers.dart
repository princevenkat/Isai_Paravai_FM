import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/models/category_model.dart';
import '../../data/models/equalizer_state.dart';
import '../../data/models/radio_station.dart';
import '../../data/repositories/radio_repository.dart';
import '../../services/audio/equalizer_service.dart';
import '../../services/audio/radio_audio_handler.dart';
import '../../services/audio/radio_player_service.dart';
import '../../services/network/connectivity_service.dart';
import '../../services/storage/brand_config_service.dart';
import '../../services/storage/favorites_service.dart';
import '../../services/storage/settings_service.dart';

// Brand & Reseller dynamic config provider
final brandConfigProvider = ChangeNotifierProvider<BrandConfigService>((ref) {
  return BrandConfigService.instance;
});

// Service providers overridden at runtime in main.dart
final audioHandlerProvider = Provider<RadioAudioHandler>((ref) {
  throw UnimplementedError('AudioHandler must be initialized');
});

final favoritesServiceProvider = Provider<FavoritesService>((ref) {
  throw UnimplementedError('FavoritesService must be initialized');
});

final settingsServiceProvider = Provider<SettingsService>((ref) {
  throw UnimplementedError('SettingsService must be initialized');
});

final connectivityServiceProvider = Provider<ConnectivityService>((ref) {
  final service = ConnectivityService();
  ref.onDispose(service.dispose);
  return service;
});

final isConnectedProvider = StreamProvider<bool>((ref) {
  final service = ref.watch(connectivityServiceProvider);
  return service.onConnectivityChanged;
});

// Repository provider
final radioRepositoryProvider = Provider<RadioRepository>((ref) {
  return RadioRepository();
});

// Stations list providers (cache-first + automatic background refresh)
final allStationsProvider = FutureProvider<List<RadioStation>>((ref) async {
  // Auto-refresh when BrandConfigService syncs or receives a live backend broadcast
  ref.watch(brandConfigProvider);
  final repo = ref.watch(radioRepositoryProvider);
  final stations = await repo.getAllStations(
    onBackgroundRefresh: (fresh) {
      ref.read(radioPlayerServiceProvider).setStationList(fresh);
      ref.invalidateSelf();
    },
  );
  ref.read(radioPlayerServiceProvider).setStationList(stations);
  return stations;
});

final featuredStationsProvider = Provider<AsyncValue<List<RadioStation>>>((ref) {
  return ref.watch(allStationsProvider).whenData(
        (stations) => stations.where((s) => s.isFeatured).toList(),
      );
});

// Category & Filter Providers
final categoriesProvider = FutureProvider<List<StationCategory>>((ref) async {
  ref.watch(brandConfigProvider);
  final repo = ref.watch(radioRepositoryProvider);
  return repo.getCategories();
});

final selectedCategoryProvider = StateProvider<String>((ref) => 'all');
final searchQueryProvider = StateProvider<String>((ref) => '');

final filteredStationsProvider = Provider<AsyncValue<List<RadioStation>>>((ref) {
  final stationsAsync = ref.watch(allStationsProvider);
  final selectedCategory = ref.watch(selectedCategoryProvider);
  final query = ref.watch(searchQueryProvider).trim().toLowerCase();

  return stationsAsync.whenData((stations) {
    final normSel = selectedCategory.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    return stations.where((station) {
      final normCat = station.category.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
      final matchesCategory = normSel == 'all' ||
          normCat == normSel ||
          (normSel == 'tamil_fm' && normCat == 'chennai_fm') ||
          (normSel == 'music_directors' &&
              (normCat == 'ilaiyaraaja' || normCat == 'ar_rahman')) ||
          (normSel == 'srilanka' && normCat == 'independent');
      final matchesQuery = query.isEmpty ||
          station.name.toLowerCase().contains(query) ||
          station.tamilName.toLowerCase().contains(query) ||
          station.description.toLowerCase().contains(query) ||
          station.location.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();
  });
});

// Player Service Provider
final radioPlayerServiceProvider =
    ChangeNotifierProvider<RadioPlayerService>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  final favService = ref.watch(favoritesServiceProvider);
  final settingsService = ref.watch(settingsServiceProvider);
  final connectivityService = ref.watch(connectivityServiceProvider);
  final service = RadioPlayerService(
    audioHandler: handler,
    favoritesService: favService,
    settingsService: settingsService,
    connectivityService: connectivityService,
  );
  service.restoreLastSession();
  return service;
});

// State for Favorites
class FavoritesNotifier extends StateNotifier<List<String>> {
  final FavoritesService _service;

  FavoritesNotifier(this._service) : super(_service.getFavoriteIds());

  Future<void> toggle(String id) async {
    await _service.toggleFavorite(id);
    state = _service.getFavoriteIds();
  }
}

final favoriteIdsProvider =
    StateNotifierProvider<FavoritesNotifier, List<String>>((ref) {
  final service = ref.watch(favoritesServiceProvider);
  return FavoritesNotifier(service);
});

final favoriteStationsProvider = Provider<AsyncValue<List<RadioStation>>>((ref) {
  final stationsAsync = ref.watch(allStationsProvider);
  final favIds = ref.watch(favoriteIdsProvider);

  return stationsAsync.whenData((stations) {
    return stations.where((s) => favIds.contains(s.id)).toList();
  });
});

final recentlyPlayedStationsProvider =
    Provider<AsyncValue<List<RadioStation>>>((ref) {
  final stationsAsync = ref.watch(allStationsProvider);
  final service = ref.watch(favoritesServiceProvider);
  final recentIds = service.getRecentlyPlayedIds();

  return stationsAsync.whenData((stations) {
    final map = {for (var s in stations) s.id: s};
    final List<RadioStation> list = [];
    for (var id in recentIds) {
      final station = map[id];
      if (station != null) {
        list.add(station);
      }
    }
    return list;
  });
});

// Equalizer Provider
final equalizerProvider =
    StateNotifierProvider<EqualizerNotifier, EqualizerState>((ref) {
  final audioHandler = ref.watch(audioHandlerProvider);
  return EqualizerNotifier(audioHandler: audioHandler);
});

// Pre-partitioned & memoized dynamic Home Screen sections for optimal 60/120fps performance
class CategorySectionData {
  final StationCategory category;
  final List<RadioStation> stations;

  const CategorySectionData({
    required this.category,
    required this.stations,
  });
}

class HomeSectionsData {
  final List<RadioStation> quickPicks;
  final List<CategorySectionData> categorySections;

  const HomeSectionsData({
    required this.quickPicks,
    required this.categorySections,
  });
}

final homeSectionsProvider = Provider<AsyncValue<HomeSectionsData>>((ref) {
  final brand = ref.watch(brandConfigProvider);
  final stationsAsync = ref.watch(allStationsProvider);
  final categoriesAsync = ref.watch(categoriesProvider);

  return stationsAsync.whenData((stations) {
    final categories = categoriesAsync.valueOrNull ?? StationCategory.defaultCategories;

    // Quick picks: featured or first 6 stations
    final quickPicks = stations.where((s) => s.isFeatured).take(6).toList();
    if (quickPicks.length < 4) {
      for (final s in stations) {
        if (!quickPicks.contains(s)) {
          quickPicks.add(s);
          if (quickPicks.length >= 6) break;
        }
      }
    }

    String normalizeCatId(String id) {
      return id.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    }

    // Group stations dynamically by normalized category ID
    final Map<String, List<RadioStation>> grouped = {};
    for (final s in stations) {
      final normCat = normalizeCatId(s.category);
      grouped.putIfAbsent(normCat, () => []).add(s);
    }

    final List<CategorySectionData> sections = [];
    final Set<String> processedCategories = {};

    for (final cat in categories) {
      final normCat = normalizeCatId(cat.id);
      // Skip 'all' and legacy 'chennai_fm' alias (chennai_fm stations merge into tamil_fm)
      if (normCat == 'all' || normCat == 'chennai_fm') {
        continue;
      }
      if (processedCategories.contains(normCat)) continue;
      processedCategories.add(normCat);

      // Respect Show/Hide visibility control from Admin Panel
      if (!cat.isVisible || !brand.isSectionVisible(normCat)) {
        continue;
      }

      final matching = <RadioStation>[];
      // 1. Direct match (normalized)
      if (grouped.containsKey(normCat)) {
        matching.addAll(grouped[normCat]!);
      }

      // 2. Compatibility aliases for edited category IDs
      if (normCat == 'tamil_fm' && grouped.containsKey('chennai_fm')) {
        for (final s in grouped['chennai_fm']!) {
          if (!matching.contains(s)) matching.add(s);
        }
      } else if (normCat == 'music_directors') {
        if (grouped.containsKey('ilaiyaraaja')) {
          for (final s in grouped['ilaiyaraaja']!) {
            if (!matching.contains(s)) matching.add(s);
          }
        }
        if (grouped.containsKey('ar_rahman')) {
          for (final s in grouped['ar_rahman']!) {
            if (!matching.contains(s)) matching.add(s);
          }
        }
      } else if (normCat == 'my_playlists') {
        for (final s in stations) {
          final sCat = normalizeCatId(s.category);
          if ((sCat == 'my_playlists' ||
                  ((sCat.isEmpty || sCat == 'all') &&
                      (s.streamUrl.contains('/api/m3u/') ||
                          (s.streamUrl.contains('.m3u') &&
                              !s.streamUrl.contains('.m3u8'))))) &&
              !matching.contains(s)) {
            matching.add(s);
          }
        }
      }

      if (matching.isNotEmpty) {
        sections.add(CategorySectionData(
          category: cat,
          stations: matching,
        ));
      }
    }

    // Include any categories that are in stations but not in category list
    grouped.forEach((normCatId, catStations) {
      if (!processedCategories.contains(normCatId) &&
          normCatId != 'all' &&
          normCatId != 'chennai_fm' &&
          catStations.isNotEmpty) {
        if (normCatId == 'ilaiyaraaja' || normCatId == 'ar_rahman') {
          return;
        }
        processedCategories.add(normCatId);
        if (!brand.isSectionVisible(normCatId)) return;
        final fallbackCat = StationCategory(
          id: normCatId,
          nameEn: normCatId
              .replaceAll('_', ' ')
              .split(' ')
              .map((w) => w.isNotEmpty
                  ? '${w[0].toUpperCase()}${w.substring(1)}'
                  : '')
              .join(' '),
          nameTa: '',
          iconName: 'radio',
        );
        sections.add(CategorySectionData(
          category: fallbackCat,
          stations: catStations,
        ));
      }
    });

    // Final dedup safeguard by normalized category ID
    final Set<String> seenIds = {};
    final List<CategorySectionData> uniqueSections = [];
    for (final sec in sections) {
      final normId = normalizeCatId(sec.category.id);
      if (!seenIds.contains(normId)) {
        seenIds.add(normId);
        uniqueSections.add(sec);
      }
    }

    // Sort sections dynamically according to Admin Home Sections order (fallback to category displayOrder)
    uniqueSections.sort((a, b) {
      final orderA = brand.getSectionOrder(
        normalizeCatId(a.category.id),
        fallback: 100 + a.category.displayOrder,
      );
      final orderB = brand.getSectionOrder(
        normalizeCatId(b.category.id),
        fallback: 100 + b.category.displayOrder,
      );
      return orderA.compareTo(orderB);
    });

    return HomeSectionsData(
      quickPicks: quickPicks,
      categorySections: uniqueSections,
    );
  });
});
