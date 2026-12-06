import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';

class AudioWaveVisualizer extends StatefulWidget {
  final bool isPlaying;
  final double height;
  final int barCount;
  final Color? color;
  final double barWidth;
  final double barSpacing;

  const AudioWaveVisualizer({
    super.key,
    required this.isPlaying,
    this.height = 36,
    this.barCount = 12,
    this.color,
    this.barWidth = 3.5,
    this.barSpacing = 2.0,
  });

  @override
  State<AudioWaveVisualizer> createState() => _AudioWaveVisualizerState();
}

class _AudioWaveVisualizerState extends State<AudioWaveVisualizer>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AudioWaveVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final waveColor = widget.color ?? AppColors.neonHighlight;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: List.generate(widget.barCount, (index) {
            double value = 0.2;
            if (widget.isPlaying) {
              final phase = (index / widget.barCount) * 2 * math.pi;
              final t = _controller.value * 2 * math.pi;
              value = ((math.sin(t + phase) + 1) / 2) * 0.8 + 0.2;
            }

            return Container(
              margin: EdgeInsets.symmetric(horizontal: widget.barSpacing),
              width: widget.barWidth,
              height: widget.height * value,
              decoration: BoxDecoration(
                color: waveColor,
                borderRadius: BorderRadius.circular(4),
                boxShadow: widget.isPlaying
                    ? [
                        BoxShadow(
                          color: waveColor.withAlpha(100),
                          blurRadius: 4,
                          spreadRadius: 1,
                        )
                      ]
                    : null,
              ),
            );
          }),
        );
      },
    );
  }
}

/// Unique animated "Now Playing" badge combining a gently bobbing musical note
/// symbol with synchronized mini equalizer wave bars.
class PlayingMusicIndicator extends StatefulWidget {
  final bool isPlaying;
  final Color? color;
  final bool compact;
  final bool showPill;

  const PlayingMusicIndicator({
    super.key,
    required this.isPlaying,
    this.color,
    this.compact = false,
    this.showPill = false,
  });

  @override
  State<PlayingMusicIndicator> createState() => _PlayingMusicIndicatorState();
}

class _PlayingMusicIndicatorState extends State<PlayingMusicIndicator>
    with SingleTickerProviderStateMixin {
  late AnimationController _noteController;

  @override
  void initState() {
    super.initState();
    _noteController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.isPlaying) {
      _noteController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant PlayingMusicIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_noteController.isAnimating) {
      _noteController.repeat();
    } else if (!widget.isPlaying && _noteController.isAnimating) {
      _noteController.stop();
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.color ?? AppColors.neonHighlight;
    final noteSize = widget.compact ? 13.0 : 16.0;
    final waveHeight = widget.compact ? 11.0 : 14.0;
    final barCount = widget.compact ? 3 : 4;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: _noteController,
          builder: (context, child) {
            final t = _noteController.value * 2 * math.pi;
            final dy = widget.isPlaying ? -1.8 * math.sin(t) : 0.0;
            final tilt = widget.isPlaying ? 0.14 * math.sin(t) : 0.0;
            return Transform.translate(
              offset: Offset(0, dy),
              child: Transform.rotate(
                angle: tilt,
                child: child,
              ),
            );
          },
          child: Icon(
            Icons.music_note_rounded,
            size: noteSize,
            color: accent,
          ),
        ),
        SizedBox(width: widget.compact ? 2 : 3),
        AudioWaveVisualizer(
          isPlaying: widget.isPlaying,
          height: waveHeight,
          barCount: barCount,
          color: accent,
          barWidth: widget.compact ? 2.2 : 2.6,
          barSpacing: widget.compact ? 1.0 : 1.3,
        ),
      ],
    );

    if (!widget.showPill) {
      return content;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.compact ? 6 : 8,
        vertical: widget.compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(185),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: accent.withAlpha(160),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withAlpha(70),
            blurRadius: 8,
          ),
        ],
      ),
      child: content,
    );
  }
}
