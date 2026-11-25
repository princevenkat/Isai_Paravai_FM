import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';

class AudioWaveVisualizer extends StatefulWidget {
  final bool isPlaying;
  final double height;
  final int barCount;
  final Color? color;

  const AudioWaveVisualizer({
    super.key,
    required this.isPlaying,
    this.height = 36,
    this.barCount = 12,
    this.color,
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
    )..repeat();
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
              margin: const EdgeInsets.symmetric(horizontal: 2),
              width: 3.5,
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
