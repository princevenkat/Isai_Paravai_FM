import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/loading_widget.dart';
import '../../shared/widgets/station_card.dart';

class FavoritesScreen extends ConsumerWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(brandConfigProvider);
    final favoriteStationsAsync = ref.watch(favoriteStationsProvider);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.favoritesSection,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Your bookmarked Tamil radio stations',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),

              Expanded(
                child: RefreshIndicator(
                  color: AppColors.brightGold,
                  backgroundColor: AppColors.midnightPurple,
                  onRefresh: () async {
                    await Future.wait([
                      ref.refresh(allStationsProvider.future),
                      ref.read(brandConfigProvider).fetchRemoteConfig(),
                    ]);
                  },
                  child: favoriteStationsAsync.when(
                    data: (favorites) {
                      if (favorites.isEmpty) {
                        return LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            child: Container(
                              constraints: BoxConstraints(minHeight: constraints.maxHeight),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.all(24.0),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 80,
                                    height: 80,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: AppColors.cardBackground,
                                      border: Border.all(
                                        color: AppColors.cardBorder,
                                      ),
                                    ),
                                    child: Icon(
                                      Icons.favorite_border_rounded,
                                      size: 40,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Text(
                                    'No Favorites Yet',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Tap the heart icon on any station to add it to your favorites list.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  ElevatedButton.icon(
                                    onPressed: () => context.go('/explore'),
                                    icon: const Icon(
                                      Icons.explore_outlined,
                                      color: Colors.white,
                                    ),
                                    label: const Text(
                                      'Explore Stations',
                                      style: TextStyle(color: Colors.white),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.primaryPurple,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 20,
                                        vertical: 12,
                                      ),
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
                                ((availableWidth + 14) / (196 + 14))
                                    .floor()
                                    .clamp(2, 12);
                            final cellWidth =
                                (availableWidth - (crossAxisCount - 1) * 14) /
                                    crossAxisCount;
                            final mainAxisExtent =
                                (cellWidth + 80).clamp(276.0, 340.0);
                            return GridView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
                              physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics(),
                              ),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: crossAxisCount,
                                mainAxisExtent: mainAxisExtent,
                                crossAxisSpacing: 14,
                                mainAxisSpacing: 14,
                              ),
                              itemCount: favorites.length,
                              itemBuilder: (context, index) {
                                final station = favorites[index];
                                return StationCard(
                                  station: station,
                                  onTap: () {
                                    final player =
                                        ref.read(radioPlayerServiceProvider);
                                    if (player.state.currentStation?.id ==
                                        station.id) {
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
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 100),
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: BouncingScrollPhysics(),
                            ),
                            itemCount: favorites.length,
                            itemBuilder: (context, index) {
                              final station = favorites[index];
                              return StationCard(
                                station: station,
                                isHorizontal: true,
                                onTap: () {
                                  final player =
                                      ref.read(radioPlayerServiceProvider);
                                  if (player.state.currentStation?.id ==
                                      station.id) {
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
                    },
                    loading: () => const LoadingWidget(
                      message: 'Loading favorites...',
                    ),
                    error: (err, _) => AppErrorWidget(
                      message: 'Error loading favorites: $err',
                      onRetry: () => ref.refresh(allStationsProvider),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
