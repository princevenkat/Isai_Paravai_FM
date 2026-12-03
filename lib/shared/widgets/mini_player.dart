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

    return Container(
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
                  child: Container(
                    width: 46,
                    height: 46,
                    color: AppColors.secondaryBackground,
                    child: CachedNetworkImage(
                      imageUrl: station.logoUrl,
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
                ),
                const SizedBox(width: 12),

                // Station Info & Status
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.name,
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
                            const AudioWaveVisualizer(
                              isPlaying: true,
                              height: 12,
                              barCount: 4,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              _buildStatusText(state),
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
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.skip_previous_rounded,
                    color: AppColors.textSecondary,
                    size: 22,
                  ),
                  onPressed: () => playerService.previousStation(),
                ),
                const SizedBox(width: 4),
                Container(
                  width: 38,
                  height: 38,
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
                          icon: Icon(
                            state.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 24,
                          ),
                          onPressed: () => playerService.togglePlayPause(),
                        ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: AppColors.textSecondary,
                    size: 22,
                  ),
                  onPressed: () => playerService.nextStation(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _buildStatusText(RadioPlayerState state) {
    switch (state.status) {
      case PlayerStatus.loading:
        return 'Connecting...';
      case PlayerStatus.buffering:
        return 'Buffering...';
      case PlayerStatus.playing:
        return 'Playing • Live FM';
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
