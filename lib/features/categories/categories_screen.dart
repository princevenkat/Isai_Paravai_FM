import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../data/models/category_model.dart';
import '../../data/models/radio_station.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/station_card.dart';

class CategoriesScreen extends ConsumerStatefulWidget {
  final String? initialCategory;

  const CategoriesScreen({super.key, this.initialCategory});

  @override
  ConsumerState<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends ConsumerState<CategoriesScreen> {
  final TextEditingController _searchController = TextEditingController();
  String? _activeCategory;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialCategory != null && widget.initialCategory != 'all') {
      _activeCategory = widget.initialCategory;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  IconData _getCategoryIcon(String iconName) {
    switch (iconName.toLowerCase()) {
      case 'location_city':
      case 'city':
        return Icons.location_city_rounded;
      case 'music_note':
      case 'hits':
        return Icons.music_note_rounded;
      case 'queue_music':
      case 'melody':
        return Icons.queue_music_rounded;
      case 'album':
      case 'retro':
        return Icons.album_rounded;
      case 'library_music':
      case 'millennium':
        return Icons.library_music_rounded;
      case 'star':
      case 'ilaiyaraaja':
        return Icons.star_rounded;
      case 'workspace_premium':
      case 'ar_rahman':
      case 'rahman':
        return Icons.workspace_premium_rounded;
      case 'temple_hindu':
      case 'devotional':
        return Icons.temple_hindu_rounded;
      case 'newspaper':
      case 'news':
        return Icons.newspaper_rounded;
      case 'audiotrack':
      case 'classical':
        return Icons.audiotrack_rounded;
      case 'cell_tower':
      case 'independent':
      case 'global':
        return Icons.cell_tower_rounded;
      case 'playlist_play':
      case 'my_playlists':
        return Icons.playlist_play_rounded;
      default:
        return Icons.radio_rounded;
    }
  }

  List<Color> _getCategoryGradient(int index) {
    const gradients = [
      [Color(0xFF8B5CF6), Color(0xFF6D28D9)], // Purple
      [Color(0xFFEC4899), Color(0xFFBE185D)], // Pink
      [Color(0xFF3B82F6), Color(0xFF1D4ED8)], // Blue
      [Color(0xFF10B981), Color(0xFF047857)], // Emerald
      [Color(0xFFF59E0B), Color(0xFFB45309)], // Amber
      [Color(0xFFEF4444), Color(0xFFB91C1C)], // Red
      [Color(0xFF06B6D4), Color(0xFF0E7490)], // Cyan
      [Color(0xFF6366F1), Color(0xFF4338CA)], // Indigo
      [Color(0xFF14B8A6), Color(0xFF0F766E)], // Teal
      [Color(0xFFD946EF), Color(0xFFA21CAF)], // Fuchsia
      [Color(0xFFF97316), Color(0xFFC2410C)], // Orange
    ];
    return gradients[index % gradients.length];
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final allStationsAsync = ref.watch(allStationsProvider);

    final rawCategories = categoriesAsync.valueOrNull ?? StationCategory.defaultCategories;
    final allStations = allStationsAsync.valueOrNull ?? [];

    // Filter out 'all' category for the category grid
    final categories = rawCategories.where((c) => c.id != 'all').toList();

    // Group stations count by category
    final Map<String, int> stationCountMap = {};
    for (final s in allStations) {
      stationCountMap[s.category] = (stationCountMap[s.category] ?? 0) + 1;
    }

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Row(
                  children: [
                    if (_activeCategory != null)
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
                        onPressed: () {
                          setState(() {
                            _activeCategory = null;
                            _searchController.clear();
                            _searchQuery = '';
                          });
                        },
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _activeCategory != null
                                ? _getCategoryTitle(categories, _activeCategory!)
                                : 'Categories • பிரிவுகள்',
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _activeCategory != null
                                ? '${stationCountMap[_activeCategory!] ?? 0} stations available'
                                : 'Explore Tamil radio by genre, mood & artists',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Search inside categories
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: Colors.white),
                  onChanged: (val) {
                    setState(() {
                      _searchQuery = val.trim().toLowerCase();
                    });
                  },
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: AppColors.cardBackground,
                    hintText: _activeCategory != null
                        ? 'Search stations in this category...'
                        : 'Search categories or genres...',
                    hintStyle: TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 13,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: AppColors.neonHighlight,
                    ),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: Icon(Icons.clear, color: AppColors.textSecondary),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: AppColors.neonHighlight, width: 1.5),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // Content Area: Grid of Categories OR Station List of Selected Category
              Expanded(
                child: _activeCategory != null
                    ? _buildCategoryStationsList(allStations, _activeCategory!)
                    : _buildCategoriesGrid(categories, stationCountMap),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getCategoryTitle(List<StationCategory> categories, String categoryId) {
    final match = categories.firstWhere(
      (c) => c.id == categoryId,
      orElse: () => StationCategory(id: categoryId, nameEn: categoryId, nameTa: '', iconName: 'radio'),
    );
    if (match.nameTa.isNotEmpty) {
      return '${match.nameEn} • ${match.nameTa}';
    }
    return match.nameEn;
  }

  Widget _buildCategoriesGrid(
    List<StationCategory> categories,
    Map<String, int> countMap,
  ) {
    final filteredCategories = categories.where((cat) {
      if (_searchQuery.isEmpty) return true;
      return cat.nameEn.toLowerCase().contains(_searchQuery) ||
          cat.nameTa.toLowerCase().contains(_searchQuery) ||
          cat.id.toLowerCase().contains(_searchQuery);
    }).toList();

    if (filteredCategories.isEmpty) {
      return Center(
        child: Text(
          'No categories found matching "$_searchQuery"',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 1.25,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: filteredCategories.length,
      itemBuilder: (context, index) {
        final cat = filteredCategories[index];
        final gradientColors = _getCategoryGradient(index);
        final count = countMap[cat.id] ?? 0;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              setState(() {
                _activeCategory = cat.id;
                _searchController.clear();
                _searchQuery = '';
              });
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    gradientColors[0].withAlpha(190),
                    gradientColors[1].withAlpha(230),
                  ],
                ),
                border: Border.all(
                  color: Colors.white.withAlpha(45),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: gradientColors[1].withAlpha(80),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withAlpha(70),
                        ),
                        child: Icon(
                          _getCategoryIcon(cat.iconName),
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(60),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count stations',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        cat.nameEn,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (cat.nameTa.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          cat.nameTa,
                          style: TextStyle(
                            color: Colors.white.withAlpha(220),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCategoryStationsList(List<RadioStation> allStations, String categoryId) {
    final stations = allStations.where((s) {
      final matchesCategory = s.category == categoryId;
      if (!matchesCategory) return false;
      if (_searchQuery.isEmpty) return true;
      return s.name.toLowerCase().contains(_searchQuery) ||
          s.tamilName.toLowerCase().contains(_searchQuery) ||
          s.location.toLowerCase().contains(_searchQuery);
    }).toList();

    if (stations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.radio_rounded, size: 48, color: AppColors.textMuted),
              const SizedBox(height: 12),
              Text(
                'No stations found in this category',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 15),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 100),
      physics: const BouncingScrollPhysics(),
      itemCount: stations.length,
      itemBuilder: (context, index) {
        final station = stations[index];
        return StationCard(
          station: station,
          isHorizontal: true,
          onTap: () {
            final player = ref.read(radioPlayerServiceProvider);
            if (player.state.currentStation?.id == station.id) {
              player.togglePlayPause();
            } else {
              player.playStation(station);
            }
          },
        );
      },
    );
  }
}
