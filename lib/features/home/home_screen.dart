import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../data/models/radio_station.dart';
import '../../services/storage/brand_config_service.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/live_badge.dart';
import '../../shared/widgets/loading_widget.dart';
import '../../shared/widgets/station_card.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(brandConfigProvider);
    final allStationsAsync = ref.watch(allStationsProvider);
    final featuredStationsAsync = ref.watch(featuredStationsProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedStationsProvider);
    final favoriteStationsAsync = ref.watch(favoriteStationsProvider);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.brightGold,
            backgroundColor: AppColors.midnightPurple,
            onRefresh: () async {
              await Future.wait([
                ref.refresh(allStationsProvider.future),
                ref.refresh(featuredStationsProvider.future),
                ref.refresh(categoriesProvider.future),
                ref.read(brandConfigProvider).fetchRemoteConfig(),
              ]);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                // Header
                SliverToBoxAdapter(child: _buildHeader(context)),

              // Featured Section
              SliverToBoxAdapter(
                child: featuredStationsAsync.when(
                  data: (featured) =>
                      _buildFeaturedSection(context, ref, featured),
                  loading: () =>
                      const SizedBox(height: 200, child: LoadingWidget()),
                  error: (err, stack) => const SizedBox.shrink(),
                ),
              ),

              // Dynamic Sections
              allStationsAsync.when(
                data: (stations) => SliverList(
                  delegate: SliverChildListDelegate([
                    // Recently Played (if any)
                    recentlyPlayedAsync.when(
                      data: (recent) {
                        if (recent.isEmpty) return const SizedBox.shrink();
                        return _buildHorizontalSection(
                          context,
                          ref,
                          title: AppStrings.recentlyPlayedSection,
                          subtitle: AppStrings.recentlyPlayedSubtitle,
                          stations: recent,
                        );
                      },
                      loading: () => const SizedBox.shrink(),
                      error: (_, __) => const SizedBox.shrink(),
                    ),

                    // Favorites Section (if any)
                    favoriteStationsAsync.when(
                      data: (favs) {
                        if (favs.isEmpty) return const SizedBox.shrink();
                        return _buildHorizontalSection(
                          context,
                          ref,
                          title: AppStrings.favoritesSection,
                          subtitle: AppStrings.favoritesSubtitle,
                          stations: favs,
                        );
                      },
                      loading: () => const SizedBox.shrink(),
                      error: (_, __) => const SizedBox.shrink(),
                    ),

                    // Popular Tamil FM
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.popularSection,
                      subtitle: AppStrings.popularSubtitle,
                      stations: stations
                          .where(
                            (s) => s.isFeatured || s.category == 'tamil_hits',
                          )
                          .toList(),
                    ),

                    // Chennai FM Stations
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.chennaiSection,
                      subtitle: AppStrings.chennaiSubtitle,
                      stations: stations
                          .where((s) => s.category == 'chennai_fm')
                          .toList(),
                    ),

                    // Tamil Hits
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.hitsSection,
                      subtitle: AppStrings.hitsSubtitle,
                      stations: stations
                          .where(
                            (s) =>
                                s.category == 'tamil_hits' ||
                                s.category == 'melody',
                          )
                          .toList(),
                    ),

                    // Composer Specials (Ilaiyaraaja, Rahman, Harris)
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: 'Composer Specials',
                      subtitle: 'Ilaiyaraaja, A.R. Rahman & Harris Jayaraj hits',
                      stations: stations
                          .where(
                            (s) =>
                                s.category == 'ilaiyaraaja' ||
                                s.category == 'ar_rahman' ||
                                s.id == 'harris_jayaraj_radio',
                          )
                          .toList(),
                    ),

                    // Worldwide Tamil Radio (Sri Lanka, UK, UAE, Canada)
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: 'Worldwide Tamil Radio',
                      subtitle: 'Sri Lanka, UK, UAE & Canadian broadcasters',
                      stations: stations
                          .where(
                            (s) =>
                                s.category == 'independent' ||
                                s.location.contains('Sri Lanka') ||
                                s.location.contains('United Kingdom') ||
                                s.location.contains('UAE') ||
                                s.location.contains('Canada'),
                          )
                          .toList(),
                    ),

                    // Old Is Gold Classics
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.oldIsGoldSection,
                      subtitle: AppStrings.oldIsGoldSubtitle,
                      stations: stations
                          .where(
                            (s) =>
                                s.category == 'old_is_gold' ||
                                s.category == '90s_tamil',
                          )
                          .toList(),
                    ),

                    // Devotional Radio
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.devotionalSection,
                      subtitle: AppStrings.devotionalSubtitle,
                      stations: stations
                          .where((s) => s.category == 'devotional')
                          .toList(),
                    ),

                    // Tamil News Radio
                    _buildHorizontalSection(
                      context,
                      ref,
                      title: AppStrings.newsSection,
                      subtitle: AppStrings.newsSubtitle,
                      stations: stations
                          .where((s) => s.category == 'news')
                          .toList(),
                    ),

                    const SizedBox(
                      height: 100,
                    ), // Spacing for MiniPlayer & BottomNav
                  ]),
                ),
                loading: () => const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 60),
                    child: LoadingWidget(
                      message: 'Loading radio stations...',
                    ),
                  ),
                ),
                error: (err, stack) => SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 40),
                    child: AppErrorWidget(
                      message: 'Failed to load radio stations: $err',
                      onRetry: () => ref.refresh(allStationsProvider),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  }

  Widget _buildHeader(BuildContext context) {
    final brand = BrandConfigService.instance;
    final logo = brand.logoUrl.isNotEmpty ? brand.logoUrl : brand.launcherIconUrl;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primaryPurple.withAlpha(100),
                            blurRadius: 10,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: logo.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: logo,
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                placeholder: (_, __) => Image.asset(
                                  'assets/images/app_logo_full.png',
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.cover,
                                ),
                                errorWidget: (_, __, ___) => Image.asset(
                                  'assets/images/app_logo_full.png',
                                  width: 44,
                                  height: 44,
                                  fit: BoxFit.cover,
                                ),
                              )
                            : Image.asset(
                                'assets/images/app_logo_full.png',
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                              ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            brand.appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            brand.appTagline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.neonHighlight,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.search_rounded,
                      color: AppColors.textPrimary,
                      size: 26,
                    ),
                    onPressed: () => context.go('/explore'),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.settings_outlined,
                      color: AppColors.textPrimary,
                      size: 26,
                    ),
                    onPressed: () => context.go('/settings'),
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
                color: AppColors.accentPurple.withAlpha(40),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.accentPurple.withAlpha(90)),
              ),
              child: Row(
                children: [
                  Icon(Icons.campaign_outlined, color: AppColors.neonHighlight, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      brand.announcement,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFeaturedSection(
    BuildContext context,
    WidgetRef ref,
    List<RadioStation> featured,
  ) {
    if (featured.isEmpty) return const SizedBox.shrink();
    final primary = featured.first;
    final playerService = ref.watch(radioPlayerServiceProvider);
    final isCurrent = playerService.state.currentStation?.id == primary.id;
    final isPlayingThis = isCurrent &&
        (playerService.state.isPlaying || playerService.state.isLoading);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 10, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                AppStrings.featuredTitle,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                'Today\'s Pick',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 205,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: AppColors.cardGradient,
              border: Border.all(
                color: AppColors.primaryPurple.withAlpha(90),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryPurple.withAlpha(60),
                  blurRadius: 18,
                  spreadRadius: 2,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                children: [
                  // Background Image with dark overlay
                  Positioned.fill(
                    child: CachedNetworkImage(
                      imageUrl: primary.logoUrl,
                      fit: BoxFit.cover,
                      placeholder: (_, __) =>
                          Container(color: AppColors.secondaryBackground),
                      errorWidget: (_, __, ___) =>
                          Container(color: AppColors.secondaryBackground),
                    ),
                  ),
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topRight,
                          end: Alignment.bottomLeft,
                          colors: [
                            Colors.black.withAlpha(80),
                            AppColors.mainBackground.withAlpha(220),
                            AppColors.mainBackground.withAlpha(245),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Content
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            LiveBadge(status: primary.status),
                            const Spacer(),
                            IconButton(
                              icon: Icon(
                                ref
                                        .watch(favoriteIdsProvider)
                                        .contains(primary.id)
                                    ? Icons.favorite
                                    : Icons.favorite_border,
                                color:
                                    ref
                                        .watch(favoriteIdsProvider)
                                        .contains(primary.id)
                                    ? AppColors.accentPurple
                                    : Colors.white,
                              ),
                              onPressed: () {
                                ref
                                    .read(favoriteIdsProvider.notifier)
                                    .toggle(primary.id);
                              },
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              primary.name,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (primary.tamilName.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                primary.tamilName,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: AppColors.neonHighlight,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${primary.location} • ${primary.frequency}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: AppColors.primaryGradient,
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primaryPurple
                                            .withAlpha(160),
                                        blurRadius: 14,
                                        spreadRadius: 2,
                                      ),
                                    ],
                                  ),
                                  child: IconButton(
                                    icon: Icon(
                                      isPlayingThis
                                          ? Icons.pause
                                          : Icons.play_arrow,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                    onPressed: () {
                                      if (isPlayingThis) {
                                        playerService.pause();
                                      } else {
                                        playerService.playStation(primary);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontalSection(
    BuildContext context,
    WidgetRef ref, {
    required String title,
    required String subtitle,
    required List<RadioStation> stations,
  }) {
    if (stations.isEmpty) return const SizedBox.shrink();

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
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                TextButton(
                  onPressed: () => context.go('/explore'),
                  child: Text(
                    'See all',
                    style: TextStyle(
                      color: AppColors.neonHighlight,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 232,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: stations.length,
              separatorBuilder: (context, index) => const SizedBox(width: 14),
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
            ),
          ),
        ],
      ),
    );
  }
}
