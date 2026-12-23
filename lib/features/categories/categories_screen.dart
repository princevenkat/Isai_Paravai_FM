import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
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

    final rawCategories =
        categoriesAsync.valueOrNull ?? StationCategory.defaultCategories;
    final allStations = allStationsAsync.valueOrNull ?? [];

    // Filter out 'all' and hidden categories for the category grid
    final categories = rawCategories
        .where((c) => c.id != 'all' && c.isVisible)
        .toList();

    String normCat(String c) =>
        c.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');

    // Group stations count by category (including aliases like chennai_fm -> tamil_fm)
    final Map<String, int> stationCountMap = {};
    for (final cat in categories) {
      final cId = normCat(cat.id);
      final count = allStations.where((s) {
        final sCat = normCat(s.category);
        if (sCat == cId) return true;
        if (cId == 'tamil_fm' && sCat == 'chennai_fm') return true;
        if (cId == 'music_directors' &&
            (sCat == 'ilaiyaraaja' || sCat == 'ar_rahman')) {
          return true;
        }
        if (cId == 'my_playlists' &&
            (sCat == 'my_playlists' ||
                ((sCat.isEmpty || sCat == 'all') &&
                    (s.streamUrl.contains('/api/m3u/') ||
                        (s.streamUrl.contains('.m3u') &&
                            !s.streamUrl.contains('.m3u8')))))) {
          return true;
        }
        return false;
      }).length;
      stationCountMap[cat.id] = count;
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_activeCategory != null) {
          setState(() {
            _activeCategory = null;
            _searchController.clear();
            _searchQuery = '';
          });
        } else {
          context.go('/home');
        }
      },
      child: Scaffold(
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
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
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
                                  ? _getCategoryTitle(
                                      categories,
                                      _activeCategory!,
                                    )
                                  : 'Categories',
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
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
                              icon: Icon(
                                Icons.clear,
                                color: AppColors.textSecondary,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchQuery = '';
                                });
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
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
                        borderSide: BorderSide(
                          color: AppColors.neonHighlight,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                // Content Area: Grid of Categories OR Station List of Selected Category
                Expanded(
                  child: RefreshIndicator(
                    color: AppColors.brightGold,
                    backgroundColor: AppColors.midnightPurple,
                    onRefresh: () async {
                      await Future.wait([
                        ref.refresh(categoriesProvider.future),
                        ref.refresh(allStationsProvider.future),
                        ref.read(brandConfigProvider).fetchRemoteConfig(),
                      ]);
                    },
                    child: _activeCategory != null
                        ? _buildCategoryStationsList(
                            allStations,
                            _activeCategory!,
                          )
                        : _buildCategoriesGrid(categories, stationCountMap),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _getCategoryTitle(
    List<StationCategory> categories,
    String categoryId,
  ) {
    final match = categories.firstWhere(
      (c) => c.id == categoryId,
      orElse: () => StationCategory(
        id: categoryId,
        nameEn: categoryId,
        nameTa: '',
        iconName: 'radio',
      ),
    );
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
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: Container(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            alignment: Alignment.center,
            child: Text(
              'No categories found matching "$_searchQuery"',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktopWide = constraints.maxWidth >= 740;
        final gridDelegate = isDesktopWide
            ? const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 320,
                childAspectRatio: 2.55,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
              )
            : const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 2.8,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              );

        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          gridDelegate: gridDelegate,
          itemCount: filteredCategories.length,
          itemBuilder: (context, index) {
        final cat = filteredCategories[index];
        final gradientColors = _getCategoryGradient(index);
        final hasBgImage = cat.imageUrl.isNotEmpty;

        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              setState(() {
                _activeCategory = cat.id;
                _searchController.clear();
                _searchQuery = '';
              });
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                gradient: !hasBgImage
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          gradientColors[0].withAlpha(200),
                          gradientColors[1].withAlpha(235),
                        ],
                      )
                    : null,
                border: Border.all(
                  color: Colors.white.withAlpha(50),
                  width: 1.2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: gradientColors[1].withAlpha(hasBgImage ? 60 : 90),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Background Image added from admin categories tab
                    if (hasBgImage) ...[
                      CachedNetworkImage(
                        imageUrl: cat.imageUrl,
                        memCacheWidth: 420,
                        memCacheHeight: 260,
                        maxWidthDiskCache: 600,
                        maxHeightDiskCache: 400,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                gradientColors[0].withAlpha(190),
                                gradientColors[1].withAlpha(220),
                              ],
                            ),
                          ),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                gradientColors[0].withAlpha(190),
                                gradientColors[1].withAlpha(220),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Smooth dark gradient overlay for optimal text readability
                      // Container(
                      //   decoration: BoxDecoration(
                      //     gradient: LinearGradient(
                      //       begin: Alignment.topCenter,
                      //       end: Alignment.bottomCenter,
                      //       colors: [
                      //         Colors.black.withAlpha(25),
                      //         Colors.black.withAlpha(110),
                      //         Colors.black.withAlpha(210),
                      //       ],
                      //     ),
                      //   ),
                      // ),
                    ],

                    // Card Content
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          // Top Row: Just station count number (marked icon removed!)
                          // Row(
                          //   mainAxisAlignment: MainAxisAlignment.end,
                          //   children: [
                          //     Container(
                          //       padding: const EdgeInsets.symmetric(
                          //         horizontal: 6,
                          //         vertical: 3,
                          //       ),
                          //       decoration: BoxDecoration(
                          //         color: Colors.black.withAlpha(100),
                          //         borderRadius: BorderRadius.circular(2),
                          //         border: Border.all(
                          //           color: Colors.white.withAlpha(40),
                          //           width: 0.8,
                          //         ),
                          //       ),
                          //       child: Text(
                          //         '$count',
                          //         style: const TextStyle(
                          //           color: Colors.white,
                          //           fontSize: 11,
                          //           fontWeight: FontWeight.bold,
                          //         ),
                          //       ),
                          //     ),
                          //   ],
                          // ),

                          // Bottom Title: Category name (marked Tamil subtitle removed!)
                          // Text(
                          //   cat.nameEn.toUpperCase(),
                          //   style: const TextStyle(
                          //     color: Colors.white,
                          //     fontSize: 11,
                          //     fontWeight: FontWeight.bold,
                          //     letterSpacing: 0,
                          //     shadows: [
                          //       Shadow(
                          //         color: Colors.black87,
                          //         offset: Offset(0, 1.5),
                          //         blurRadius: 4,
                          //       ),
                          //     ],
                          //   ),
                          //   maxLines: 2,
                          //   overflow: TextOverflow.ellipsis,
                          // ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
          },
        );
      },
    );
  }

  Widget _buildCategoryStationsList(
    List<RadioStation> allStations,
    String categoryId,
  ) {
    String norm(String c) =>
        c.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    final cId = norm(categoryId);

    final stations = allStations.where((s) {
      final sCat = norm(s.category);
      final matchesCategory =
          sCat == cId ||
          (cId == 'tamil_fm' && sCat == 'chennai_fm') ||
          (cId == 'music_directors' &&
              (sCat == 'ilaiyaraaja' || sCat == 'ar_rahman')) ||
          (cId == 'my_playlists' &&
              (sCat == 'my_playlists' ||
                  ((sCat.isEmpty || sCat == 'all') &&
                      (s.streamUrl.contains('/api/m3u/') ||
                          (s.streamUrl.contains('.m3u') &&
                              !s.streamUrl.contains('.m3u8'))))));
      if (!matchesCategory) return false;
      if (_searchQuery.isEmpty) return true;
      return s.name.toLowerCase().contains(_searchQuery) ||
          s.tamilName.toLowerCase().contains(_searchQuery) ||
          s.location.toLowerCase().contains(_searchQuery);
    }).toList();

    if (stations.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: Container(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.radio_rounded, size: 48, color: AppColors.textMuted),
                const SizedBox(height: 12),
                Text(
                  'No stations found in this category',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 740) {
          final availableWidth = constraints.maxWidth - 40;
          final crossAxisCount =
              ((availableWidth + 14) / (196 + 14)).floor().clamp(2, 12);
          final cellWidth =
              (availableWidth - (crossAxisCount - 1) * 14) / crossAxisCount;
          final mainAxisExtent = (cellWidth + 80).clamp(276.0, 340.0);
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisExtent: mainAxisExtent,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
            ),
            itemCount: stations.length,
            itemBuilder: (context, index) {
              final station = stations[index];
              return StationCard(
                station: station,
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

        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 100),
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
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
      },
    );
  }
}
