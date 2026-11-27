import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../services/audio/radio_player_service.dart';
import '../../services/storage/brand_config_service.dart';
import '../../shared/providers/radio_providers.dart';
import '../../shared/widgets/audio_wave_visualizer.dart';
import '../../shared/widgets/live_badge.dart';
import 'widgets/equalizer_sheet.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  bool _isDismissing = false;

  void _dismissPlayer() {
    if (_isDismissing) return;
    _isDismissing = true;
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final playerService = ref.watch(radioPlayerServiceProvider);
    final state = playerService.state;
    final station = state.currentStation;

    if (station == null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            onPressed: _dismissPlayer,
          ),
        ),
        body: Center(
          child: Text(
            'வானொலி எதுவும் தேர்ந்தெடுக்கப்படவில்லை',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    final isFav = ref.watch(favoriteIdsProvider).contains(station.id);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: AppColors.backgroundGradient),
        child: SafeArea(
          child: Column(
            children: [
              // Draggable Grab Handle & Top Bar (swipe down to minimize)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (details) {
                  if ((details.primaryDelta ?? 0) > 8) {
                    _dismissPlayer();
                  }
                },
                onVerticalDragEnd: (details) {
                  if ((details.primaryVelocity ?? 0) > 150) {
                    _dismissPlayer();
                  }
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Visual Drag Handle Pill
                    Center(
                      child: Container(
                        margin: const EdgeInsets.only(top: 8, bottom: 4),
                        width: 42,
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: Colors.white.withAlpha(90),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),

                    // Top Bar
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 32,
                              color: Colors.white,
                            ),
                            onPressed: _dismissPlayer,
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                Text(
                                  'NOW PLAYING',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                                Text(
                                  station.effectiveDisplayName,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(
                                  Icons.timer_outlined,
                                  color: AppColors.neonHighlight,
                                ),
                                onPressed: () =>
                                    _showSleepTimerDialog(context, ref),
                              ),
                              IconButton(
                                icon: const Icon(
                                  Icons.share_outlined,
                                  color: Colors.white,
                                ),
                                onPressed: () {
                                  final box = context.findRenderObject() as RenderBox?;
                                  final origin = box != null
                                      ? box.localToGlobal(Offset.zero) & box.size
                                      : null;
                                  final link = station.websiteUrl.isNotEmpty
                                      ? station.websiteUrl
                                      : (BrandConfigService.instance.websiteUrl.isNotEmpty
                                          ? BrandConfigService.instance.websiteUrl
                                          : 'https://play.google.com/store/apps/details?id=com.tamilradio.isai.fmradio');
                                  Share.share(
                                    '📻 Listening to ${station.name} on ${BrandConfigService.instance.appFullName}!\n\n👉 Tune in: $link',
                                    subject: station.name,
                                    sharePositionOrigin: origin,
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Player Content with Swipe-down Overscroll Detection
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final availableHeight = constraints.maxHeight;
                    final artworkSize = math
                        .min(availableHeight * 0.32, 230.0)
                        .clamp(150.0, 230.0);
                    final glowSize = artworkSize + 20;

                    return NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification is ScrollUpdateNotification) {
                          if (notification.metrics.pixels < -35) {
                            _dismissPlayer();
                            return true;
                          }
                        } else if (notification is OverscrollNotification) {
                          if (notification.overscroll < -10) {
                            _dismissPlayer();
                            return true;
                          }
                        } else if (notification is ScrollEndNotification) {
                          if (notification.metrics.pixels < -15 ||
                              (notification.dragDetails?.primaryVelocity ?? 0) >
                                  200) {
                            _dismissPlayer();
                            return true;
                          }
                        }
                        return false;
                      },
                      child: SingleChildScrollView(
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 20),
                          child: Column(
                            children: [
                              const SizedBox(height: 8),

                      // Circular Station Artwork with Glowing Glow
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          // Ambient Purple Glow
                          Container(
                            width: glowSize,
                            height: glowSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: state.isPlaying
                                      ? AppColors.primaryPurple.withAlpha(120)
                                      : AppColors.primaryPurple.withAlpha(50),
                                  blurRadius: state.isPlaying ? 40 : 20,
                                  spreadRadius: state.isPlaying ? 12 : 4,
                                ),
                                if (state.isPlaying)
                                  BoxShadow(
                                    color: AppColors.neonHighlight.withAlpha(
                                      80,
                                    ),
                                    blurRadius: 50,
                                    spreadRadius: 16,
                                  ),
                              ],
                            ),
                          ),

                          // Circle Artwork
                          Container(
                            width: artworkSize,
                            height: artworkSize,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: state.isPlaying
                                    ? AppColors.neonHighlight
                                    : AppColors.cardBorder,
                                width: 3,
                              ),
                            ),
                            child: ClipOval(
                              child: CachedNetworkImage(
                                imageUrl: station.logoUrl,
                                fit: BoxFit.cover,
                                placeholder: (_, __) => Container(
                                  color: AppColors.secondaryBackground,
                                  child: Icon(
                                    Icons.radio,
                                    size: artworkSize * 0.4,
                                    color: AppColors.primaryPurple,
                                  ),
                                ),
                                errorWidget: (_, __, ___) => Container(
                                  color: AppColors.secondaryBackground,
                                  child: Icon(
                                    Icons.radio,
                                    size: artworkSize * 0.4,
                                    color: AppColors.accentPurple,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      // Station Name & Details
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          children: [
                            Text(
                              station.name,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (station.tamilName.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                station.tamilName,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: AppColors.neonHighlight,
                                  fontWeight: FontWeight.w600,
                                ),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                            const SizedBox(height: 4),
                            Text(
                              '${station.location} • ${station.frequency}',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 10),

                            // Badges and Waveform
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                LiveBadge(status: station.status),
                                const SizedBox(width: 14),
                                AudioWaveVisualizer(
                                  isPlaying: state.isPlaying,
                                  height: 18,
                                  barCount: 8,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Status message / Connection / Error banner
                      _buildStatusBanner(context, ref, state),

                      const SizedBox(height: 16),

                      // Sleep timer remaining display (if active)
                      if (state.sleepTimerRemaining != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.cardBackground,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.neonHighlight,
                              ),
                            ),
                            child: Text(
                              '${AppStrings.sleepTimer}: ${_formatDuration(state.sleepTimerRemaining!)}',
                              style: TextStyle(
                                color: AppColors.neonHighlight,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),

                      // Volume Slider
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Row(
                          children: [
                            IconButton(
                              icon: Icon(
                                state.isMuted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_down_rounded,
                                color: AppColors.textSecondary,
                                size: 20,
                              ),
                              onPressed: () => playerService.toggleMute(),
                            ),
                            Expanded(
                              child: Slider(
                                value: state.isMuted ? 0.0 : state.volume,
                                min: 0.0,
                                max: 1.0,
                                onChanged: (val) {
                                  playerService.setVolume(val);
                                },
                              ),
                            ),
                            Icon(
                              Icons.volume_up_rounded,
                              color: AppColors.textSecondary,
                              size: 20,
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 8),

                      // Main Controls (Previous, Large Play/Pause Glowing, Next, Favorite)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            // Favorite Toggle
                            IconButton(
                              icon: Icon(
                                isFav ? Icons.favorite : Icons.favorite_border,
                                color: isFav
                                    ? AppColors.accentPurple
                                    : Colors.white,
                                size: 26,
                              ),
                              onPressed: () {
                                ref
                                    .read(favoriteIdsProvider.notifier)
                                    .toggle(station.id);
                              },
                            ),

                            // Previous Station
                            IconButton(
                              icon: const Icon(
                                Icons.skip_previous_rounded,
                                color: Colors.white,
                                size: 38,
                              ),
                              onPressed: () => playerService.previousStation(),
                            ),

                            // Play/Pause Glowing Button
                            Container(
                              width: 68,
                              height: 68,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: AppColors.primaryGradient,
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.primaryPurple.withAlpha(
                                      160,
                                    ),
                                    blurRadius: 18,
                                    spreadRadius: 3,
                                  ),
                                  if (state.isPlaying)
                                    BoxShadow(
                                      color: AppColors.neonHighlight.withAlpha(
                                        100,
                                      ),
                                      blurRadius: 26,
                                      spreadRadius: 5,
                                    ),
                                ],
                              ),
                              child: state.isLoading
                                  ? const Padding(
                                      padding: EdgeInsets.all(16.0),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 3,
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                              Colors.white,
                                            ),
                                      ),
                                    )
                                  : IconButton(
                                      icon: Icon(
                                        state.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: Colors.white,
                                        size: 40,
                                      ),
                                      onPressed: () =>
                                          playerService.togglePlayPause(),
                                    ),
                            ),

                            // Next Station
                            IconButton(
                              icon: const Icon(
                                Icons.skip_next_rounded,
                                color: Colors.white,
                                size: 38,
                              ),
                              onPressed: () => playerService.nextStation(),
                            ),

                            // Custom Audio Equalizer
                            IconButton(
                              icon: Icon(
                                Icons.equalizer_rounded,
                                color: ref.watch(equalizerProvider).isEnabled
                                    ? AppColors.neonHighlight
                                    : Colors.white,
                                size: 28,
                              ),
                              tooltip: 'Equalizer',
                              onPressed: () => _showEqualizerDialog(context),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  ),
),
      ),
    );
  }

  Widget _buildStatusBanner(
    BuildContext context,
    WidgetRef ref,
    RadioPlayerState state,
  ) {
    if (state.status == PlayerStatus.error) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.error.withAlpha(30),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.error.withAlpha(100)),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: AppColors.error, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.errorMessage ?? 'Stream currently unavailable.',
                style: const TextStyle(color: Colors.white, fontSize: 11),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: () {
                ref.read(radioPlayerServiceProvider).retry();
              },
              child: Text(
                'Retry',
                style: TextStyle(
                  color: AppColors.neonHighlight,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (state.status == PlayerStatus.loading ||
        state.status == PlayerStatus.buffering ||
        state.status == PlayerStatus.reconnecting) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.primaryPurple.withAlpha(20),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.primaryPurple.withAlpha(80)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.neonHighlight,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              state.status == PlayerStatus.buffering
                  ? 'Buffering...'
                  : 'Connecting...',
              style: TextStyle(
                color: AppColors.neonHighlight,
                fontSize: 11,
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }

  void _showEqualizerDialog(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const EqualizerSheet(),
    );
  }

  void _showSleepTimerDialog(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.cardBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Sleep Timer',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildTimerOption(
                ctx,
                ref,
                '15 Minutes',
                const Duration(minutes: 15),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '30 Minutes',
                const Duration(minutes: 30),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '45 Minutes',
                const Duration(minutes: 45),
              ),
              _buildTimerOption(
                ctx,
                ref,
                '60 Minutes',
                const Duration(minutes: 60),
              ),
              Divider(color: AppColors.cardBorder),
              ListTile(
                leading: const Icon(
                  Icons.timer_off_outlined,
                  color: AppColors.error,
                ),
                title: const Text(
                  'Turn Off Timer',
                  style: TextStyle(color: AppColors.error),
                ),
                onTap: () {
                  ref.read(radioPlayerServiceProvider).cancelSleepTimer();
                  Navigator.of(ctx).pop();
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTimerOption(
    BuildContext context,
    WidgetRef ref,
    String title,
    Duration duration,
  ) {
    return ListTile(
      leading: Icon(Icons.alarm, color: AppColors.neonHighlight),
      title: Text(
        title,
        style: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      onTap: () {
        ref.read(radioPlayerServiceProvider).startSleepTimer(duration);
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sleep timer set for ${duration.inMinutes} minutes'),
            duration: const Duration(seconds: 2),
          ),
        );
      },
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}
