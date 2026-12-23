import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../data/models/radio_station.dart';
import '../providers/radio_providers.dart';
import 'audio_wave_visualizer.dart';
import 'live_badge.dart';

class StationCard extends ConsumerWidget {
  final RadioStation station;
  final VoidCallback onTap;
  final bool isHorizontal;

  const StationCard({
    super.key,
    required this.station,
    required this.onTap,
    this.isHorizontal = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playerState = ref.watch(radioPlayerServiceProvider).state;
    final isCurrentStation = playerState.currentStation?.id == station.id;
    final isActivelyPlaying = isCurrentStation && playerState.isPlaying;
    final isPlayingThis = isCurrentStation && (playerState.isPlaying || playerState.isLoading);
    final favoriteIds = ref.watch(favoriteIdsProvider);
    final isFav = favoriteIds.contains(station.id);

    if (isHorizontal) {
      // Compact horizontal layout for featured / lists
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.cardBackground,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isCurrentStation
                ? AppColors.primaryPurple
                : AppColors.cardBorder,
            width: isCurrentStation ? 1.5 : 1.0,
          ),
          boxShadow: [
            if (isCurrentStation)
              BoxShadow(
                color: AppColors.primaryPurple.withAlpha(60),
                blurRadius: 12,
                spreadRadius: 2,
              ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  _buildArtwork(size: 60, isPlaying: isPlayingThis),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                station.name,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isActivelyPlaying) ...[
                              const PlayingMusicIndicator(
                                isPlaying: true,
                                compact: true,
                              ),
                              const SizedBox(width: 6),
                            ],
                            LiveBadge(status: station.status, compact: true),
                          ],
                        ),
                        if (station.tamilName.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            station.tamilName,
                            style: TextStyle(
                              color: AppColors.neonHighlight,
                              fontSize: 12,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        const SizedBox(height: 4),
                        Text(
                          '${station.location} • ${station.frequency.isNotEmpty ? station.frequency : station.language}',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(
                      isFav ? Icons.favorite : Icons.favorite_border,
                      color: isFav ? AppColors.accentPurple : AppColors.textMuted,
                      size: 22,
                    ),
                    onPressed: () {
                      ref.read(favoriteIdsProvider.notifier).toggle(station.id);
                    },
                  ),
                  _buildPlayButton(
                    isPlaying: isPlayingThis,
                    onTap: onTap,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // Vertical card layout for grids / horizontal carousels
    final isDesktopWide = MediaQuery.of(context).size.width >= 820;
    final double cardWidth = isDesktopWide ? 196 : 154;
    final double artSize = isDesktopWide ? 172 : 134;

    return Container(
      width: cardWidth,
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isCurrentStation
              ? AppColors.primaryPurple
              : AppColors.cardBorder,
          width: isCurrentStation ? 1.5 : 1.0,
        ),
        boxShadow: [
          if (isCurrentStation)
            BoxShadow(
              color: AppColors.primaryPurple.withAlpha(50),
              blurRadius: 10,
              spreadRadius: 1,
            ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(isDesktopWide ? 12 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final effectiveArtSize = constraints.hasBoundedWidth &&
                            constraints.maxWidth.isFinite
                        ? constraints.maxWidth
                        : artSize;
                    return Stack(
                      children: [
                        _buildArtwork(
                          size: effectiveArtSize,
                          isPlaying: isPlayingThis,
                        ),
                        Positioned(
                          top: 6,
                          left: 6,
                          child: LiveBadge(status: station.status, compact: true),
                        ),
                        if (isActivelyPlaying)
                          const Positioned(
                            top: 6,
                            right: 6,
                            child: PlayingMusicIndicator(
                              isPlaying: true,
                              compact: true,
                              showPill: true,
                            ),
                          ),
                        Positioned(
                          bottom: 6,
                          right: 6,
                          child: _buildPlayButton(
                            isPlaying: isPlayingThis,
                            onTap: onTap,
                            mini: true,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  station.name,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  station.tamilName.isNotEmpty ? station.tamilName : station.location,
                  style: TextStyle(
                    color: AppColors.neonHighlight,
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        station.frequency.isNotEmpty
                            ? station.frequency
                            : _formatCategoryLabel(station.category),
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 10,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        ref.read(favoriteIdsProvider.notifier).toggle(station.id);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(2.0),
                        child: Icon(
                          isFav ? Icons.favorite : Icons.favorite_border,
                          color: isFav ? AppColors.accentPurple : AppColors.textMuted,
                          size: 18,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _formatCategoryLabel(String raw) {
    final norm = raw.trim().toLowerCase();
    if (norm == 'my_playlists' || norm == 'my_playlist') return 'Playlist';
    if (norm == 'tamil_fm') return 'Tamil FM';
    if (norm == 'old_is_gold') return 'Old is Gold';
    return raw.replaceAll('_', ' ');
  }

  Widget _buildArtwork({required double size, required bool isPlaying}) {
    final cacheDim = (size * 2.2).toInt();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: size,
        height: size,
        color: AppColors.secondaryBackground,
        child: CachedNetworkImage(
          imageUrl: station.logoUrl,
          memCacheWidth: cacheDim,
          memCacheHeight: cacheDim,
          maxWidthDiskCache: 400,
          maxHeightDiskCache: 400,
          fit: BoxFit.cover,
          placeholder: (context, url) => Container(
            color: AppColors.secondaryBackground,
            child: Center(
              child: Icon(
                Icons.radio,
                color: AppColors.primaryPurple,
                size: 28,
              ),
            ),
          ),
          errorWidget: (context, url, error) => Container(
            color: AppColors.secondaryBackground,
            child: Center(
              child: Icon(
                Icons.radio,
                color: AppColors.accentPurple,
                size: 28,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayButton({
    required bool isPlaying,
    required VoidCallback onTap,
    bool mini = false,
  }) {
    final size = mini ? 36.0 : 42.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppColors.primaryGradient,
        boxShadow: [
          BoxShadow(
            color: AppColors.primaryPurple.withAlpha(120),
            blurRadius: 8,
            spreadRadius: 1,
          ),
        ],
      ),
      child: IconButton(
        padding: EdgeInsets.zero,
        icon: Icon(
          isPlaying ? Icons.pause : Icons.play_arrow,
          color: Colors.white,
          size: mini ? 20 : 24,
        ),
        onPressed: onTap,
      ),
    );
  }
}
