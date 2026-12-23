import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../data/models/category_model.dart';
import '../../data/models/radio_station.dart';
import '../../services/storage/brand_config_service.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/live_badge.dart';
import '../../shared/widgets/loading_widget.dart';
import '../../shared/widgets/station_card.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final PageController _heroPageController;
  int _currentHeroPage = 0;

  @override
  void initState() {
    super.initState();
    _heroPageController = PageController(viewportFraction: 0.92);
  }

  @override
  void dispose() {
    _heroPageController.dispose();
    super.dispose();
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    // if (hour >= 5 && hour < 12) {
    //   return 'காலை வணக்கம் • Good Morning ☀️';
    // } else if (hour >= 12 && hour < 17) {
    //   return 'மதிய வணக்கம் • Good Afternoon 🌤️';
    // } else if (hour >= 17 && hour < 21) {
    //   return 'மாலை வணக்கம் • Good Evening 🌙';
    // } else {
    //   return 'இரவு வணக்கம் • Good Night ✨';
    // }
    if (hour >= 5 && hour < 12) {
      return 'Good Morning ☀️';
    } else if (hour >= 12 && hour < 17) {
      return 'Good Afternoon 🌤️';
    } else if (hour >= 17 && hour < 21) {
      return 'Good Evening 🌙';
    } else {
      return 'Good Night ✨';
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final featuredStationsAsync = ref.watch(featuredStationsProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedStationsProvider);
    final favoriteStationsAsync = ref.watch(favoriteStationsProvider);
    final homeSectionsAsync = ref.watch(homeSectionsProvider);
    final categoriesAsync = ref.watch(categoriesProvider);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.brightGold,
            backgroundColor: AppColors.midnightPurple,
            onRefresh: () async {
              final repo = ref.read(radioRepositoryProvider);
              await Future.wait([
                repo.getAllStations(forceRefresh: true),
                repo.getCategories(forceRefresh: true),
                ref.read(brandConfigProvider).fetchRemoteConfig(),
              ]);
              ref.invalidate(allStationsProvider);
              ref.invalidate(categoriesProvider);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                // 1. Dynamic Greeting & Header (Always at top)
                SliverToBoxAdapter(child: _buildHeader(context)),

                // 2. All Dynamic Admin-Ordered & Visibility-Controlled Home Sections
                ..._buildDynamicHomeSlivers(
                  context,
                  brand: BrandConfigService.instance,
                  categories:
                      categoriesAsync.valueOrNull ??
                      StationCategory.defaultCategories,
                  featuredStationsAsync: featuredStationsAsync,
                  recentlyPlayedAsync: recentlyPlayedAsync,
                  favoriteStationsAsync: favoriteStationsAsync,
                  homeSectionsAsync: homeSectionsAsync,
                ),

                // Bottom padding for MiniPlayer and BottomNav
                const SliverToBoxAdapter(child: SizedBox(height: 110)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildDynamicHomeSlivers(
    BuildContext context, {
    required BrandConfigService brand,
    required List<StationCategory> categories,
    required AsyncValue<List<RadioStation>> featuredStationsAsync,
    required AsyncValue<List<RadioStation>> recentlyPlayedAsync,
    required AsyncValue<List<RadioStation>> favoriteStationsAsync,
    required AsyncValue<HomeSectionsData> homeSectionsAsync,
  }) {
    String normId(String id) =>
        id.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');

    Widget buildCategoryPillsSliver() {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _buildCategoryPills(context, categories),
        ),
      );
    }

    Widget buildFeaturedCarouselSliver() {
      return SliverToBoxAdapter(
        child: featuredStationsAsync.when(
          data: (featured) => _buildFeaturedHeroCarousel(context, featured),
          loading: () => const SizedBox(height: 190, child: LoadingWidget()),
          error: (_, __) => const SizedBox.shrink(),
        ),
      );
    }

    Widget buildQuickPicksSliver() {
      return homeSectionsAsync.when(
        data: (data) => SliverToBoxAdapter(
          child: _buildQuickPicksSection(context, data.quickPicks),
        ),
        loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
        error: (_, __) => const SliverToBoxAdapter(child: SizedBox.shrink()),
      );
    }

    Widget buildRecentlyPlayedSliver() {
      return recentlyPlayedAsync.when(
        data: (recent) {
          if (recent.isEmpty) {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }
          return SliverToBoxAdapter(
            child: _buildHorizontalSection(
              context,
              title: AppStrings.recentlyPlayedSection,
              subtitle: AppStrings.recentlyPlayedSubtitle,
              icon: Icons.history_rounded,
              stations: recent,
              onSeeAll: () => context.go('/explore'),
            ),
          );
        },
        loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
        error: (_, __) => const SliverToBoxAdapter(child: SizedBox.shrink()),
      );
    }

    Widget buildFavoritesSliver() {
      return favoriteStationsAsync.when(
        data: (favs) {
          if (favs.isEmpty) {
            return const SliverToBoxAdapter(child: SizedBox.shrink());
          }
          return SliverToBoxAdapter(
            child: _buildHorizontalSection(
              context,
              title: AppStrings.favoritesSection,
              subtitle: AppStrings.favoritesSubtitle,
              icon: Icons.favorite_rounded,
              stations: favs,
              onSeeAll: () => context.go('/favorites'),
            ),
          );
        },
        loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
        error: (_, __) => const SliverToBoxAdapter(child: SizedBox.shrink()),
      );
    }

    Widget buildCategoryShelfSliver(CategorySectionData section) {
      final cat = section.category;
      final isPlaylists = cat.id == 'my_playlists';
      return SliverToBoxAdapter(
        child: _buildHorizontalSection(
          context,
          title: cat.nameEn,
          subtitle: cat.nameTa.isNotEmpty
              ? cat.nameTa
              : '${section.stations.length} stations',
          icon: _getCategoryIcon(cat.iconName, cat.id),
          accentColor: isPlaylists ? AppColors.brightGold : null,
          stations: section.stations,
          rows: (isPlaylists && section.stations.length >= 4) ? 2 : 1,
          onSeeAll: () => context.go('/categories?cat=${cat.id}'),
        ),
      );
    }

    // Build lookup of available category shelves
    final homeData = homeSectionsAsync.valueOrNull;
    final Map<String, CategorySectionData> categoryShelvesById = {};
    if (homeData != null) {
      for (final sec in homeData.categorySections) {
        categoryShelvesById[normId(sec.category.id)] = sec;
      }
    }

    final List<Widget> slivers = [];
    final Set<String> renderedCategoryIds = {};

    if (brand.homeSections.isNotEmpty) {
      final orderedSections = List<HomeSectionConfig>.from(brand.homeSections)
        ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));

      for (final sec in orderedSections) {
        if (!sec.isVisible) continue;
        final id = normId(sec.id);

        if (id == 'category_pills') {
          slivers.add(buildCategoryPillsSliver());
        } else if (id == 'featured_carousel') {
          slivers.add(buildFeaturedCarouselSliver());
        } else if (id == 'quick_picks') {
          slivers.add(buildQuickPicksSliver());
        } else if (id == 'recently_played') {
          slivers.add(buildRecentlyPlayedSliver());
        } else if (id == 'favorites') {
          slivers.add(buildFavoritesSliver());
        } else if (categoryShelvesById.containsKey(id)) {
          renderedCategoryIds.add(id);
          slivers.add(buildCategoryShelfSliver(categoryShelvesById[id]!));
        }
      }
    } else {
      // Fallback default layout when homeSections hasn't loaded yet
      slivers.addAll([
        buildCategoryPillsSliver(),
        buildFeaturedCarouselSliver(),
        buildQuickPicksSliver(),
        buildRecentlyPlayedSliver(),
        buildFavoritesSliver(),
      ]);
    }

    // Handle loading/error states or any remaining unplaced category shelves
    homeSectionsAsync.when(
      data: (data) {
        for (final sec in data.categorySections) {
          final id = normId(sec.category.id);
          if (!renderedCategoryIds.contains(id) &&
              sec.category.isVisible &&
              brand.isSectionVisible(id)) {
            renderedCategoryIds.add(id);
            slivers.add(buildCategoryShelfSliver(sec));
          }
        }
      },
      loading: () {
        slivers.add(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 50),
              child: LoadingWidget(message: 'Loading Tamil Radio...'),
            ),
          ),
        );
      },
      error: (err, _) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: AppErrorWidget(
                message: 'Failed to load radio stations: $err',
                onRetry: () => ref.refresh(allStationsProvider),
              ),
            ),
          ),
        );
      },
    );

    return slivers;
  }

  Widget _buildHeader(BuildContext context) {
    final brand = BrandConfigService.instance;
    final logo = brand.logoUrl.isNotEmpty
        ? brand.logoUrl
        : brand.launcherIconUrl;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    if (MediaQuery.of(context).size.width < 820) ...[
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryPurple.withAlpha(120),
                              blurRadius: 12,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: logo.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: logo,
                                  width: 46,
                                  height: 46,
                                  memCacheWidth: 120,
                                  memCacheHeight: 120,
                                  maxWidthDiskCache: 240,
                                  maxHeightDiskCache: 240,
                                  fit: BoxFit.cover,
                                  placeholder: (_, __) => Image.asset(
                                    'assets/images/app_logo_full.png',
                                    width: 46,
                                    height: 46,
                                    cacheWidth: 120,
                                    cacheHeight: 120,
                                    fit: BoxFit.cover,
                                  ),
                                  errorWidget: (_, __, ___) => Image.asset(
                                    'assets/images/app_logo_full.png',
                                    width: 46,
                                    height: 46,
                                    cacheWidth: 120,
                                    cacheHeight: 120,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              : Image.asset(
                                  'assets/images/app_logo_full.png',
                                  width: 46,
                                  height: 46,
                                  cacheWidth: 120,
                                  cacheHeight: 120,
                                  fit: BoxFit.cover,
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _getGreeting(),
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.neonHighlight,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            brand.appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppColors.cardBackground,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: const Icon(
                        Icons.search_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    tooltip: 'Search',
                    onPressed: () => context.go('/explore'),
                  ),
                  IconButton(
                    icon: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppColors.cardBackground,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.cardBorder),
                      ),
                      child: Icon(
                        Icons.grid_view_rounded,
                        color: AppColors.brightGold,
                        size: 20,
                      ),
                    ),
                    tooltip: 'Categories',
                    onPressed: () => context.go('/categories'),
                  ),
                ],
              ),
            ],
          ),

          if (brand.announcement.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.accentPurple.withAlpha(45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.accentPurple.withAlpha(90)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.campaign_outlined,
                    color: AppColors.neonHighlight,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      brand.announcement,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 8),
        ],
      ),
    );
  }

  IconData _getCategoryIcon(String iconName, String categoryId) {
    switch (iconName.toLowerCase()) {
      case 'location_city':
        return Icons.location_city_rounded;
      case 'music_note':
        return Icons.music_note_rounded;
      case 'mic':
        return Icons.mic_rounded;
      case 'star':
        return Icons.star_rounded;
      case 'temple_hindu':
        return Icons.temple_hindu_rounded;
      case 'album':
        return Icons.album_rounded;
      case 'radio':
        return Icons.radio_rounded;
      case 'queue_music':
      case 'playlist_play':
        return Icons.queue_music_rounded;
      case 'local_fire_department':
        return Icons.local_fire_department_rounded;
      case 'workspace_premium':
        return Icons.workspace_premium_rounded;
      case 'cell_tower':
        return Icons.cell_tower_rounded;
      case 'newspaper':
        return Icons.newspaper_rounded;
      default:
        break;
    }
    // Fallback based on categoryId
    if (categoryId.contains('fm')) return Icons.radio_rounded;
    if (categoryId.contains('devotional')) return Icons.temple_hindu_rounded;
    if (categoryId.contains('playlist')) return Icons.queue_music_rounded;
    if (categoryId.contains('gold')) return Icons.album_rounded;
    if (categoryId.contains('director') || categoryId.contains('artist')) {
      return Icons.person_rounded;
    }
    if (categoryId.contains('hits')) return Icons.local_fire_department_rounded;
    return Icons.radio_rounded;
  }

  Widget _buildCategoryPills(
    BuildContext context,
    List<StationCategory> categories,
  ) {
    // Dynamic quick filter pills directly from database categories (deduplicated & ordered)
    final Set<String> seenPillIds = {'all'};
    final List<StationCategory> pills = [
      const StationCategory(
        id: 'all',
        nameEn: '✨ All',
        nameTa: 'அனைத்தும்',
        iconName: 'radio',
      ),
    ];
    final brand = BrandConfigService.instance;
    final sortedCategories = List<StationCategory>.from(categories)
      ..sort((a, b) {
        final normA = a.id.trim().toLowerCase().replaceAll(
          RegExp(r'[\s\-]+'),
          '_',
        );
        final normB = b.id.trim().toLowerCase().replaceAll(
          RegExp(r'[\s\-]+'),
          '_',
        );
        final orderA = brand.getSectionOrder(
          normA,
          fallback: 100 + a.displayOrder,
        );
        final orderB = brand.getSectionOrder(
          normB,
          fallback: 100 + b.displayOrder,
        );
        return orderA.compareTo(orderB);
      });

    for (final c in sortedCategories) {
      final norm = c.id.trim().toLowerCase().replaceAll(
        RegExp(r'[\s\-]+'),
        '_',
      );
      if (norm != 'all' &&
          norm != 'chennai_fm' &&
          c.isVisible &&
          brand.isSectionVisible(norm) &&
          !seenPillIds.contains(norm)) {
        seenPillIds.add(norm);
        pills.add(c);
      }
    }

    return SizedBox(
      height: 40,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: pills.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = pills[index];
          final isAll = cat.id == 'all';
          final label = cat.nameEn;

          return ActionChip(
            backgroundColor: isAll
                ? AppColors.primaryPurple.withAlpha(120)
                : AppColors.cardBackground.withAlpha(180),
            side: BorderSide(
              color: isAll ? AppColors.neonHighlight : AppColors.cardBorder,
              width: isAll ? 1.4 : 1.0,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            label: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isAll ? FontWeight.bold : FontWeight.w600,
                color: isAll ? Colors.white : AppColors.textPrimary,
              ),
            ),
            onPressed: () {
              if (isAll) {
                // Already on all
              } else {
                context.go('/categories?cat=${cat.id}');
              }
            },
          );
        },
      ),
    );
  }

  Widget _buildFeaturedHeroCarousel(
    BuildContext context,
    List<RadioStation> featured,
  ) {
    if (featured.isEmpty) return const SizedBox.shrink();

    return Column(
      children: [
        SizedBox(
          height: 195,
          child: PageView.builder(
            controller: _heroPageController,
            physics: const BouncingScrollPhysics(),
            itemCount: featured.length,
            onPageChanged: (idx) {
              setState(() {
                _currentHeroPage = idx;
              });
            },
            itemBuilder: (context, index) {
              final station = featured[index];
              return _buildHeroStationCard(context, station);
            },
          ),
        ),
        if (featured.length > 1) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
              featured.length,
              (idx) => AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: _currentHeroPage == idx ? 18 : 6,
                height: 5,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: _currentHeroPage == idx
                      ? AppColors.brightGold
                      : Colors.white.withAlpha(50),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHeroStationCard(BuildContext context, RadioStation station) {
    final playerService = ref.watch(radioPlayerServiceProvider);
    final isCurrent = playerService.state.currentStation?.id == station.id;
    final isPlaying =
        isCurrent &&
        (playerService.state.isPlaying || playerService.state.isLoading);
    final isFav = ref.watch(favoriteIdsProvider).contains(station.id);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: AppColors.cardGradient,
        border: Border.all(
          color: isCurrent
              ? AppColors.neonHighlight
              : AppColors.primaryPurple.withAlpha(90),
          width: isCurrent ? 1.6 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryPurple.withAlpha(isPlaying ? 110 : 50),
            blurRadius: 18,
            spreadRadius: 2,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            // Ambient Backdrop Image
            Positioned.fill(
              child: CachedNetworkImage(
                imageUrl: station.logoUrl,
                memCacheWidth: 400,
                memCacheHeight: 400,
                maxWidthDiskCache: 500,
                maxHeightDiskCache: 500,
                fit: BoxFit.cover,
                placeholder: (_, __) =>
                    Container(color: AppColors.secondaryBackground),
                errorWidget: (_, __, ___) =>
                    Container(color: AppColors.secondaryBackground),
              ),
            ),

            // Gradient Overlay
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: [
                      Colors.black.withAlpha(90),
                      AppColors.mainBackground.withAlpha(220),
                      AppColors.mainBackground.withAlpha(250),
                    ],
                  ),
                ),
              ),
            ),

            // Card Content
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      // Container(
                      //   padding: const EdgeInsets.symmetric(
                      //     horizontal: 10,
                      //     vertical: 4,
                      //   ),
                      //   decoration: BoxDecoration(
                      //     color: AppColors.primaryPurple.withAlpha(150),
                      //     borderRadius: BorderRadius.circular(20),
                      //     border: Border.all(
                      //       color: AppColors.neonHighlight.withAlpha(180),
                      //     ),
                      //   ),
                      //   child: Row(
                      //     mainAxisSize: MainAxisSize.min,
                      //     children: [
                      //       Icon(
                      //         Icons.star_rounded,
                      //         color: AppColors.brightGold,
                      //         size: 14,
                      //       ),
                      //       const SizedBox(width: 4),
                      //       const Text(
                      //         'FEATURED',
                      //         style: TextStyle(
                      //           color: Colors.white,
                      //           fontSize: 10.5,
                      //           fontWeight: FontWeight.bold,
                      //           letterSpacing: 0.5,
                      //         ),
                      //       ),
                      //     ],
                      //   ),
                      // ),
                      // const SizedBox(width: 8),
                      LiveBadge(status: station.status, compact: true),
                      const Spacer(),
                      IconButton(
                        icon: Icon(
                          isFav ? Icons.favorite : Icons.favorite_border,
                          color: isFav
                              ? AppColors.accentPurple
                              : Colors.white70,
                          size: 22,
                        ),
                        onPressed: () {
                          ref
                              .read(favoriteIdsProvider.notifier)
                              .toggle(station.id);
                        },
                      ),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              station.name,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            // if (station.tamilName.isNotEmpty) ...[
                            //   const SizedBox(height: 2),
                            //   Text(
                            //     station.tamilName,
                            //     style: TextStyle(
                            //       fontSize: 12.5,
                            //       color: AppColors.neonHighlight,
                            //       fontWeight: FontWeight.w600,
                            //     ),
                            //     maxLines: 1,
                            //     overflow: TextOverflow.ellipsis,
                            //   ),
                            // ],
                            const SizedBox(height: 4),
                            Text(
                              '${station.location} • ${station.frequency.isNotEmpty ? station.frequency : station.category}',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: isPlaying
                              ? AppColors.brandGradient
                              : AppColors.primaryGradient,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryPurple.withAlpha(160),
                              blurRadius: 14,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: IconButton(
                          icon: Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                          onPressed: () {
                            if (isPlaying) {
                              playerService.pause();
                            } else {
                              playerService.playStation(station);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickPicksSection(
    BuildContext context,
    List<RadioStation> stations,
  ) {
    if (stations.isEmpty) return const SizedBox.shrink();

    final playerService = ref.watch(radioPlayerServiceProvider);
    final currentId = playerService.state.currentStation?.id;
    final isPlaying = playerService.state.isPlaying;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.bolt_rounded,
                    color: AppColors.brightGold,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Quick Play',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              Text(
                'Instant Tune-in',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: math.min(6, stations.length),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 2.9,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemBuilder: (context, index) {
              final station = stations[index];
              final isThisPlaying = currentId == station.id && isPlaying;

              return Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    if (currentId == station.id) {
                      playerService.togglePlayPause();
                    } else {
                      playerService.playStation(station);
                    }
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.cardBackground.withAlpha(210),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: currentId == station.id
                            ? AppColors.neonHighlight.withAlpha(160)
                            : AppColors.cardBorder,
                      ),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CachedNetworkImage(
                            imageUrl: station.logoUrl,
                            width: 38,
                            height: 38,
                            memCacheWidth: 80,
                            memCacheHeight: 80,
                            maxWidthDiskCache: 200,
                            maxHeightDiskCache: 200,
                            fit: BoxFit.cover,
                            placeholder: (_, __) =>
                                Container(color: AppColors.secondaryBackground),
                            errorWidget: (_, __, ___) =>
                                Container(color: AppColors.secondaryBackground),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            station.name,
                            style: TextStyle(
                              color: currentId == station.id
                                  ? AppColors.neonHighlight
                                  : Colors.white,
                              fontSize: 12.5,
                              fontWeight: currentId == station.id
                                  ? FontWeight.bold
                                  : FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          isThisPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_filled_rounded,
                          color: isThisPlaying
                              ? AppColors.brightGold
                              : AppColors.neonHighlight,
                          size: 22,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontalSection(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required List<RadioStation> stations,
    required VoidCallback onSeeAll,
    Color? accentColor,
    int rows = 1,
  }) {
    if (stations.isEmpty) return const SizedBox.shrink();

    final screenWidth = MediaQuery.of(context).size.width;
    final isWideDesktop = screenWidth >= 820;
    final double cardHeight = isWideDesktop ? 276 : 236;
    final double cardWidth = isWideDesktop ? 196 : 154;
    const double rowGap = 12;
    final effectiveRows =
        (!isWideDesktop && rows == 2 && stations.length >= 4) ? 2 : 1;
    final columnCount = effectiveRows == 2
        ? (stations.length / 2).ceil()
        : stations.length;
    final availableListWidth = screenWidth - (isWideDesktop ? 80 : 0) - 40;
    final requiredListWidth =
        columnCount * cardWidth + (columnCount > 1 ? (columnCount - 1) * 14 : 0);
    final hasOverflow = requiredListWidth > availableListWidth;

    Widget buildStationCard(RadioStation station) {
      return SizedBox(
        height: cardHeight,
        child: StationCard(
          station: station,
          onTap: () {
            final player = ref.read(radioPlayerServiceProvider);
            if (player.state.currentStation?.id == station.id) {
              player.togglePlayPause();
            } else {
              player.playStation(station);
            }
          },
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        color: accentColor ?? AppColors.neonHighlight,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    title,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.primaryPurple.withAlpha(
                                      70,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${stations.length}',
                                    style: TextStyle(
                                      color: AppColors.neonHighlight,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            // Text(
                            //   subtitle,
                            //   style: TextStyle(
                            //     fontSize: 11,
                            //     color: AppColors.textSecondary,
                            //   ),
                            //   maxLines: 1,
                            //   overflow: TextOverflow.ellipsis,
                            // ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasOverflow)
                  TextButton(
                    onPressed: onSeeAll,
                    child: Text(
                      'See all',
                      style: TextStyle(
                        color: accentColor ?? AppColors.neonHighlight,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _DesktopScrollableCarousel(
            height: effectiveRows == 2 ? (cardHeight * 2 + rowGap) : cardHeight,
            enableArrows: isWideDesktop && columnCount > 5,
            itemCount: columnCount,
            itemBuilder: (context, index) {
              if (effectiveRows == 1) {
                return buildStationCard(stations[index]);
              }
              final topStation = stations[index * 2];
              final bottomIdx = index * 2 + 1;
              final bottomStation = bottomIdx < stations.length
                  ? stations[bottomIdx]
                  : null;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  buildStationCard(topStation),
                  const SizedBox(height: rowGap),
                  if (bottomStation != null)
                    buildStationCard(bottomStation)
                  else
                    SizedBox(width: 154, height: cardHeight),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DesktopScrollableCarousel extends StatefulWidget {
  final double height;
  final bool enableArrows;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  const _DesktopScrollableCarousel({
    required this.height,
    required this.enableArrows,
    required this.itemCount,
    required this.itemBuilder,
  });

  @override
  State<_DesktopScrollableCarousel> createState() =>
      _DesktopScrollableCarouselState();
}

class _DesktopScrollableCarouselState
    extends State<_DesktopScrollableCarousel> {
  final ScrollController _controller = ScrollController();
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateScrollArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollArrows());
  }

  @override
  void didUpdateWidget(covariant _DesktopScrollableCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollArrows());
  }

  void _updateScrollArrows() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final left = pos.pixels > 4;
    final right = pos.pixels < (pos.maxScrollExtent - 4);
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_updateScrollArrows);
    _controller.dispose();
    super.dispose();
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final max = _controller.position.maxScrollExtent;
    final target = (_controller.offset + delta).clamp(0.0, max);
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _updateScrollArrows();
        return false;
      },
      child: ListView.separated(
        controller: _controller,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        cacheExtent: 300,
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: true,
        itemCount: widget.itemCount,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: widget.itemBuilder,
      ),
    );

    if (!widget.enableArrows) {
      return SizedBox(height: widget.height, child: list);
    }

    return SizedBox(
      height: widget.height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          list,
          if (_canScrollLeft)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 72,
              child: _edgeArrowStripe(
                isLeft: true,
                icon: Icons.chevron_left_rounded,
                onTap: () => _scrollBy(-520),
              ),
            ),
          if (_canScrollRight)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: 72,
              child: _edgeArrowStripe(
                isLeft: false,
                icon: Icons.chevron_right_rounded,
                onTap: () => _scrollBy(520),
              ),
            ),
        ],
      ),
    );
  }

  Widget _edgeArrowStripe({
    required bool isLeft,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return IgnorePointer(
      ignoring: false,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: isLeft ? Alignment.centerLeft : Alignment.centerRight,
            end: isLeft ? Alignment.centerRight : Alignment.centerLeft,
            colors: [
              AppColors.mainBackground.withAlpha(242),
              AppColors.mainBackground.withAlpha(175),
              AppColors.mainBackground.withAlpha(0),
            ],
            stops: const [0.0, 0.55, 1.0],
          ),
        ),
        alignment: isLeft ? Alignment.centerLeft : Alignment.centerRight,
        padding: EdgeInsets.only(left: isLeft ? 8 : 0, right: isLeft ? 0 : 8),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: AppColors.primaryGradient,
                border: Border.all(
                  color: AppColors.neonHighlight.withAlpha(210),
                  width: 1.3,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(160),
                    blurRadius: 12,
                  ),
                  BoxShadow(
                    color: AppColors.primaryPurple.withAlpha(120),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Icon(icon, color: Colors.white, size: 26),
            ),
          ),
        ),
      ),
    );
  }
}
