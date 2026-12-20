import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_colors.dart';
import '../../../data/models/radio_station.dart';
import '../../../services/audio/radio_player_service.dart';
import '../../../shared/providers/radio_providers.dart';

/// Resolves a station's FM frequency in MHz and whether it is a real broadcast
/// FM frequency (`isRealFm == true`) vs a virtual dial slot for an internet stream.
({double frequencyMhz, bool isRealFm}) resolveStationFrequencyInfo(
  RadioStation station,
) {
  final match = RegExp(r'(\d{2,3}(?:\.\d)?)').firstMatch(station.frequency);
  if (match != null) {
    final parsed = double.tryParse(match.group(1) ?? '');
    if (parsed != null && parsed >= 87.5 && parsed <= 108.5) {
      return (
        frequencyMhz: double.parse(parsed.toStringAsFixed(1)),
        isRealFm: true,
      );
    }
  }
  int hash = 0;
  for (final code in station.id.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  final step = hash % 99;
  return (
    frequencyMhz: double.parse((88.1 + step * 0.2).toStringAsFixed(1)),
    isRealFm: false,
  );
}

/// Interactive analog FM Tuner Radio view for single live FM stations.
/// Uses a local [ValueNotifier] + [RepaintBoundary] so horizontal dial dragging
/// never rebuilds the surrounding player screen, and adapts cleanly to small
/// screens and landscape orientation.
class FmTunerRadioView extends ConsumerStatefulWidget {
  final RadioStation station;
  final RadioPlayerService playerService;
  final RadioPlayerState state;
  final bool isFav;
  final VoidCallback onOpenEqualizer;
  final VoidCallback onOpenSleepTimer;

  const FmTunerRadioView({
    super.key,
    required this.station,
    required this.playerService,
    required this.state,
    required this.isFav,
    required this.onOpenEqualizer,
    required this.onOpenSleepTimer,
  });

  @override
  ConsumerState<FmTunerRadioView> createState() => _FmTunerRadioViewState();
}

class _FmTunerRadioViewState extends ConsumerState<FmTunerRadioView> {
  final ValueNotifier<double?> _dragFrequencyMhz = ValueNotifier<double?>(null);
  int _lastHapticTenth = -1;

  @override
  void dispose() {
    _dragFrequencyMhz.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final allStations = ref.watch(allStationsProvider).valueOrNull ?? const [];
    final favoriteStations =
        ref.watch(favoriteStationsProvider).valueOrNull ?? const [];
    final liveFmStations = allStations
        .where((s) => s.status.isPlayable && s.category != 'my_playlists')
        .toList();

    final freqInfo = resolveStationFrequencyInfo(widget.station);
    final stationFreq = freqInfo.frequencyMhz;
    final isRealFm = freqInfo.isRealFm;

    final statusColor = widget.state.status == PlayerStatus.error
        ? AppColors.error
        : (widget.state.isPlaying
            ? const Color(0xFF10B981)
            : (widget.state.isLoading ||
                    widget.state.status == PlayerStatus.reconnecting
                ? AppColors.neonHighlight
                : AppColors.textSecondary));

    final statusLabel = widget.state.status == PlayerStatus.error
        ? 'Offline / Error'
        : widget.state.status == PlayerStatus.reconnecting
            ? 'Reconnecting...'
            : widget.state.isLoading
                ? 'Buffering...'
                : (widget.state.isPlaying ? 'ON AIR' : 'Paused');

    Widget buildFrequencyBlock({required bool compact}) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<double?>(
            valueListenable: _dragFrequencyMhz,
            builder: (_, dragFreq, __) {
              final isDragging = dragFreq != null;
              final shown = (dragFreq ?? stationFreq).clamp(87.5, 108.5);
              final virtualHeroLabel = widget.state.status == PlayerStatus.error
                  ? 'OFFLINE'
                  : widget.state.status == PlayerStatus.reconnecting
                      ? 'TUNING'
                      : widget.state.isLoading
                          ? 'LOADING'
                          : (widget.state.isPlaying ? 'ON AIR' : 'PAUSED');
              final label = (isDragging || isRealFm)
                  ? shown.toStringAsFixed(1)
                  : virtualHeroLabel;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: compact ? 42 : 60,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: (isDragging || isRealFm) ? -1.5 : 1.5,
                        height: 1.0,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 4 : 6),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        (isDragging || isRealFm) ? 'MHz' : 'INTERNET RADIO',
                        style: TextStyle(
                          fontSize: compact ? 13 : 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                          letterSpacing: 1.2,
                        ),
                      ),
                      if (!isRealFm)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryPurple.withAlpha(65),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppColors.cardBorder,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            isDragging
                                ? 'Tuning...'
                                : 'Dial #${stationFreq.toStringAsFixed(1)}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.neonHighlight,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      );
    }

    Widget buildStationCard() {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.cardBackground.withAlpha(220),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: AppColors.cardBorder.withAlpha(180),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(70),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 50,
                height: 50,
                color: AppColors.secondaryBackground,
                child: CachedNetworkImage(
                  imageUrl: widget.station.logoUrl,
                  memCacheWidth: 140,
                  memCacheHeight: 140,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => Icon(
                    Icons.radio,
                    color: AppColors.primaryPurple,
                    size: 24,
                  ),
                  errorWidget: (_, __, ___) => Icon(
                    Icons.radio,
                    color: AppColors.accentPurple,
                    size: 24,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.station.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: statusColor,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.station.tamilName.isNotEmpty
                              ? '${widget.station.tamilName} • $statusLabel'
                              : statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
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
            IconButton(
              icon: Icon(
                Icons.equalizer_rounded,
                color: AppColors.neonHighlight,
                size: 22,
              ),
              tooltip: 'Equalizer',
              onPressed: widget.onOpenEqualizer,
            ),
          ],
        ),
      );
    }

    Widget buildErrorRetryBanner() {
      if (widget.state.status != PlayerStatus.error) {
        return const SizedBox.shrink();
      }
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.error.withAlpha(32),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.error.withAlpha(110)),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: AppColors.error, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.state.errorMessage ??
                    'Stream unavailable. Tap Retry to reconnect.',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: () => widget.playerService.retry(),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: AppColors.primaryPurple,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
      );
    }

    Widget buildDial() {
      return RepaintBoundary(
        child: ValueListenableBuilder<double?>(
          valueListenable: _dragFrequencyMhz,
          builder: (_, dragFreq, __) {
            return _FmTunerDial(
              frequencyMhz: (dragFreq ?? stationFreq).clamp(87.5, 108.5),
              isDragging: dragFreq != null,
              onDragUpdate: (deltaPx) {
                final current = _dragFrequencyMhz.value ?? stationFreq;
                final next = (current - deltaPx / 54.0).clamp(87.5, 108.5);
                final tenth = (next * 5).round(); // 0.2 MHz steps
                if (tenth != _lastHapticTenth) {
                  _lastHapticTenth = tenth;
                  HapticFeedback.selectionClick();
                }
                _dragFrequencyMhz.value = next;
              },
              onDragEnd: () {
                final targetFreq = _dragFrequencyMhz.value;
                _dragFrequencyMhz.value = null;
                _lastHapticTenth = -1;
                if (targetFreq == null || liveFmStations.isEmpty) return;
                RadioStation closest = liveFmStations.first;
                double bestDiff = double.infinity;
                for (final candidate in liveFmStations) {
                  final diff = (resolveStationFrequencyInfo(candidate)
                              .frequencyMhz -
                          targetFreq)
                      .abs();
                  if (diff < bestDiff) {
                    bestDiff = diff;
                    closest = candidate;
                  }
                }
                if (closest.id != widget.station.id) {
                  HapticFeedback.mediumImpact();
                  widget.playerService.playStation(closest);
                }
              },
            );
          },
        ),
      );
    }

    Widget buildControls({required bool compact}) {
      final playSize = compact ? 56.0 : 66.0;
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            icon: Icon(
              widget.state.sleepTimerRemaining != null
                  ? Icons.bedtime_rounded
                  : Icons.bedtime_outlined,
              color: widget.state.sleepTimerRemaining != null
                  ? AppColors.neonHighlight
                  : AppColors.textSecondary,
              size: 23,
            ),
            tooltip: 'Sleep Timer',
            onPressed: widget.onOpenSleepTimer,
          ),
          IconButton(
            icon: const Icon(
              Icons.fast_rewind_rounded,
              color: Colors.white,
              size: 30,
            ),
            tooltip: 'Previous Station',
            onPressed: () => widget.playerService.previousStation(),
          ),
          Container(
            width: playSize,
            height: playSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppColors.primaryGradient,
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryPurple.withAlpha(135),
                  blurRadius: 20,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: widget.state.isLoading ||
                    widget.state.status == PlayerStatus.reconnecting
                ? const Padding(
                    padding: EdgeInsets.all(17),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.8,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : IconButton(
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      widget.state.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: compact ? 30 : 34,
                    ),
                    onPressed: () => widget.playerService.togglePlayPause(),
                  ),
          ),
          IconButton(
            icon: const Icon(
              Icons.fast_forward_rounded,
              color: Colors.white,
              size: 30,
            ),
            tooltip: 'Next Station',
            onPressed: () => widget.playerService.nextStation(),
          ),
          IconButton(
            icon: Icon(
              widget.isFav ? Icons.favorite : Icons.favorite_border,
              color: widget.isFav ? AppColors.accentPurple : Colors.white,
              size: 23,
            ),
            tooltip: 'Favorite',
            onPressed: () =>
                ref.read(favoriteIdsProvider.notifier).toggle(widget.station.id),
          ),
        ],
      );
    }

    Widget buildFavoritesStrip() {
      if (favoriteStations.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Favorite stations',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 74,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: favoriteStations.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, idx) {
                final favSt = favoriteStations[idx];
                final isCurrent = favSt.id == widget.station.id;
                final favInfo = resolveStationFrequencyInfo(favSt);
                return GestureDetector(
                  onTap: () {
                    if (!isCurrent) {
                      widget.playerService.playStation(favSt);
                    }
                  },
                  child: SizedBox(
                    width: 56,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isCurrent
                                  ? AppColors.neonHighlight
                                  : AppColors.cardBorder,
                              width: isCurrent ? 2 : 1,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: CachedNetworkImage(
                              imageUrl: favSt.logoUrl,
                              memCacheWidth: 110,
                              memCacheHeight: 110,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => Container(
                                color: AppColors.secondaryBackground,
                                child: Icon(
                                  Icons.radio,
                                  color: AppColors.primaryPurple,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Flexible(
                          child: Text(
                            favInfo.isRealFm
                                ? favInfo.frequencyMhz.toStringAsFixed(1)
                                : 'WEB',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight:
                                  isCurrent ? FontWeight.w700 : FontWeight.w500,
                              color: isCurrent
                                  ? AppColors.neonHighlight
                                  : AppColors.textMuted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape =
            constraints.maxWidth > constraints.maxHeight &&
            constraints.maxHeight < 520;
        final isSmallHeight = constraints.maxHeight < 560;

        if (isLandscape) {
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      buildFrequencyBlock(compact: true),
                      const SizedBox(height: 12),
                      buildStationCard(),
                      buildErrorRetryBanner(),
                      const SizedBox(height: 12),
                      buildControls(compact: true),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      buildDial(),
                      if (favoriteStations.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        buildFavoritesStrip(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 18).clamp(0.0, 2000.0),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                SizedBox(height: isSmallHeight ? 4 : 12),
                buildFrequencyBlock(compact: isSmallHeight),
                SizedBox(height: isSmallHeight ? 12 : 20),
                buildStationCard(),
                buildErrorRetryBanner(),
                SizedBox(height: isSmallHeight ? 12 : 20),
                buildDial(),
                SizedBox(height: isSmallHeight ? 12 : 20),
                buildControls(compact: isSmallHeight),
                if (favoriteStations.isNotEmpty) ...[
                  SizedBox(height: isSmallHeight ? 12 : 18),
                  buildFavoritesStrip(),
                ] else
                  const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FmTunerDial extends StatefulWidget {
  final double frequencyMhz;
  final bool isDragging;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  const _FmTunerDial({
    required this.frequencyMhz,
    required this.isDragging,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  State<_FmTunerDial> createState() => _FmTunerDialState();
}

class _FmTunerDialState extends State<_FmTunerDial>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late double _animatedFreq;
  double _startFreq = 98.3;
  double _targetFreq = 98.3;

  @override
  void initState() {
    super.initState();
    _animatedFreq = widget.frequencyMhz;
    _startFreq = widget.frequencyMhz;
    _targetFreq = widget.frequencyMhz;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_ctrl.value);
        setState(() {
          _animatedFreq = _startFreq + (_targetFreq - _startFreq) * t;
        });
      });
  }

  @override
  void didUpdateWidget(covariant _FmTunerDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.frequencyMhz - widget.frequencyMhz).abs() > 0.001) {
      if (widget.isDragging) {
        _ctrl.stop();
        _animatedFreq = widget.frequencyMhz;
        _targetFreq = widget.frequencyMhz;
      } else {
        _startFreq = _animatedFreq;
        _targetFreq = widget.frequencyMhz;
        _ctrl.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => widget.onDragUpdate(d.delta.dx),
      onHorizontalDragEnd: (_) => widget.onDragEnd(),
      child: SizedBox(
        height: 82,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.14, 0.86, 1.0],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: CustomPaint(
                  painter: _FmDialPainter(
                    centerFreqMhz: _animatedFreq,
                    majorTickColor: Colors.white.withAlpha(210),
                    minorTickColor: Colors.white.withAlpha(85),
                    labelColor: Colors.white.withAlpha(220),
                  ),
                ),
              ),
            ),
            // Center Red Tuner Needle
            Container(
              width: 3.5,
              height: 66,
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444),
                borderRadius: BorderRadius.circular(2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFEF4444).withAlpha(150),
                    blurRadius: 8,
                    spreadRadius: 0.5,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FmDialPainter extends CustomPainter {
  final double centerFreqMhz;
  final Color majorTickColor;
  final Color minorTickColor;
  final Color labelColor;

  static final Map<int, TextPainter> _labelCache = {};
  static int? _cachedLabelColorValue;

  _FmDialPainter({
    required this.centerFreqMhz,
    required this.majorTickColor,
    required this.minorTickColor,
    required this.labelColor,
  });

  TextPainter _getLabelPainter(int mhzInt) {
    final colorVal = labelColor.toARGB32();
    if (_cachedLabelColorValue != colorVal) {
      _labelCache.clear();
      _cachedLabelColorValue = colorVal;
    }
    return _labelCache.putIfAbsent(mhzInt, () {
      return TextPainter(
        text: TextSpan(
          text: '$mhzInt',
          style: TextStyle(
            color: labelColor,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    const pxPerMhz = 54.0;
    const stepMhz = 0.2;
    final centerX = size.width / 2;

    final visibleHalfMhz = (size.width / 2) / pxPerMhz + 1.0;
    final minTick =
        (((centerFreqMhz - visibleHalfMhz) / stepMhz).floor() * stepMhz);
    final maxTick =
        (((centerFreqMhz + visibleHalfMhz) / stepMhz).ceil() * stepMhz);

    final majorPaint = Paint()
      ..color = majorTickColor
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    final minorPaint = Paint()
      ..color = minorTickColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    for (double f = minTick; f <= maxTick + 0.001; f += stepMhz) {
      final rounded = (f * 10).round();
      if (rounded < 870 || rounded > 1090) continue;

      final x = centerX + (f - centerFreqMhz) * pxPerMhz;
      if (x < -20 || x > size.width + 20) continue;

      if (rounded % 10 == 0) {
        canvas.drawLine(Offset(x, 34), Offset(x, 70), majorPaint);
        final tp = _getLabelPainter(rounded ~/ 10);
        tp.paint(canvas, Offset(x - tp.width / 2, 8));
      } else {
        canvas.drawLine(Offset(x, 44), Offset(x, 62), minorPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FmDialPainter oldDelegate) {
    return (oldDelegate.centerFreqMhz - centerFreqMhz).abs() > 0.001 ||
        oldDelegate.labelColor != labelColor;
  }
}
