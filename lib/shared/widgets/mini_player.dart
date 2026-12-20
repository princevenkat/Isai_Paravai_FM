import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../services/audio/radio_player_service.dart';
import '../providers/radio_providers.dart';
import 'audio_wave_visualizer.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(brandConfigProvider);
    final playerService = ref.watch(radioPlayerServiceProvider);
    final state = playerService.state;
    final station = state.currentStation;

    if (station == null) {
      return const SizedBox.shrink();
    }

    final currentItem =
        (playerService.hasPlaylist || playerService.hasPendingResume)
            ? playerService.currentMediaItem
            : null;
    final displayTitle = (currentItem != null && currentItem.title.isNotEmpty)
        ? currentItem.title
        : station.name;
    final artworkUrl = currentItem?.artUri?.toString().isNotEmpty == true
        ? currentItem!.artUri.toString()
        : station.logoUrl;

    return Dismissible(
      key: ValueKey('mini_player_${station.id}'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => playerService.closePlayer(),
      child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        gradient: AppColors.miniPlayerGradient,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.primaryPurple.withAlpha(80),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(100),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
          if (state.isPlaying)
            BoxShadow(
              color: AppColors.primaryPurple.withAlpha(50),
              blurRadius: 12,
              spreadRadius: 1,
            ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            context.push('/player');
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                // Station Thumbnail
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(
                          color: AppColors.secondaryBackground,
                          child: CachedNetworkImage(
                            imageUrl: artworkUrl,
                            memCacheWidth: 140,
                            memCacheHeight: 140,
                            maxWidthDiskCache: 300,
                            maxHeightDiskCache: 300,
                            fit: BoxFit.cover,
                            placeholder: (context, url) => Icon(
                              Icons.radio,
                              color: AppColors.primaryPurple,
                              size: 24,
                            ),
                            errorWidget: (context, url, error) => Icon(
                              Icons.radio,
                              color: AppColors.primaryPurple,
                              size: 24,
                            ),
                          ),
                        ),
                        if (state.isPlaying)
                          Container(
                            color: Colors.black.withAlpha(115),
                            alignment: Alignment.center,
                            child: const PlayingMusicIndicator(
                              isPlaying: true,
                              compact: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // Station Info & Status
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayTitle,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (state.isPlaying) ...[
                            const PlayingMusicIndicator(
                              isPlaying: true,
                              compact: true,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              _buildStatusText(
                                state,
                                hasPlaylist: playerService.hasPlaylist,
                                stationName: station.name,
                              ),
                              style: TextStyle(
                                color: state.status == PlayerStatus.error
                                    ? AppColors.error
                                    : AppColors.neonHighlight,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Controls
                Builder(
                  builder: (context) {
                    final isNarrow = MediaQuery.of(context).size.width < 360;
                    final playSize = isNarrow ? 34.0 : 38.0;
                    final gap = isNarrow ? 2.0 : 4.0;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.symmetric(horizontal: gap),
                          constraints: const BoxConstraints(),
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            color: AppColors.textSecondary,
                            size: isNarrow ? 20 : 22,
                          ),
                          onPressed: () => playerService.hasPlaylist
                              ? playerService.skipPrevious()
                              : playerService.previousStation(),
                        ),
                        SizedBox(width: gap),
                        Container(
                          width: playSize,
                          height: playSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: AppColors.primaryGradient,
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.primaryPurple.withAlpha(100),
                                blurRadius: 6,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: state.isLoading
                              ? const Padding(
                                  padding: EdgeInsets.all(8.0),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white,
                                    ),
                                  ),
                                )
                              : IconButton(
                                  padding: EdgeInsets.zero,
                                  tooltip: state.status == PlayerStatus.error
                                      ? 'Retry'
                                      : (state.isPlaying ? 'Pause' : 'Play'),
                                  icon: Icon(
                                    state.status == PlayerStatus.error
                                        ? Icons.refresh_rounded
                                        : (state.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded),
                                    color: Colors.white,
                                    size: isNarrow ? 22 : 24,
                                  ),
                                  onPressed: () =>
                                      playerService.togglePlayPause(),
                                ),
                        ),
                        SizedBox(width: gap),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.symmetric(horizontal: gap),
                          constraints: const BoxConstraints(),
                          icon: Icon(
                            Icons.skip_next_rounded,
                            color: AppColors.textSecondary,
                            size: isNarrow ? 20 : 22,
                          ),
                          onPressed: () => playerService.hasPlaylist
                              ? playerService.skipNext()
                              : playerService.nextStation(),
                        ),
                        SizedBox(width: isNarrow ? 0 : 2),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.symmetric(horizontal: gap),
                          constraints: const BoxConstraints(),
                          tooltip: 'Close player',
                          icon: Icon(
                            Icons.close_rounded,
                            color: AppColors.textMuted,
                            size: isNarrow ? 18 : 20,
                          ),
                          onPressed: () => playerService.closePlayer(),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  String _buildStatusText(
    RadioPlayerState state, {
    required bool hasPlaylist,
    required String stationName,
  }) {
    switch (state.status) {
      case PlayerStatus.loading:
        return 'Connecting...';
      case PlayerStatus.buffering:
        return 'Buffering...';
      case PlayerStatus.playing:
        return hasPlaylist ? 'Playing • $stationName' : 'Playing • Live FM';
      case PlayerStatus.paused:
        return 'Paused';
      case PlayerStatus.reconnecting:
        return 'Reconnecting...';
      case PlayerStatus.error:
        return state.errorMessage ?? 'Playback error';
      case PlayerStatus.idle:
        return 'Ready';
    }
  }
}
