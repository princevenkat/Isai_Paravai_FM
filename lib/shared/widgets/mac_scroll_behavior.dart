import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// App-wide scroll behavior that provides smooth macOS-style inertia for
/// discrete mouse-wheel scrolling on Windows/Linux and bouncing physics.
class MacLikeScrollBehavior extends MaterialScrollBehavior {
  const MacLikeScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS)) {
      return const BouncingScrollPhysics(
        decelerationRate: ScrollDecelerationRate.fast,
      );
    }
    return super.getScrollPhysics(context);
  }

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final isDesktop = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);
    if (!isDesktop) {
      return super.buildScrollbar(context, child, details);
    }

    final isHorizontal = details.direction == AxisDirection.left ||
        details.direction == AxisDirection.right;
    final scrollbar = isHorizontal
        ? child
        : RawScrollbar(
            controller: details.controller,
            thumbVisibility: false,
            trackVisibility: false,
            interactive: true,
            thickness: 5.0,
            radius: const Radius.circular(999),
            crossAxisMargin: 3.0,
            mainAxisMargin: 6.0,
            thumbColor: Colors.white.withAlpha(85),
            fadeDuration: const Duration(milliseconds: 250),
            timeToFade: const Duration(milliseconds: 900),
            child: child,
          );

    final isDesktopWheelPlatform = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);
    if (!isDesktopWheelPlatform || details.controller == null) {
      return scrollbar;
    }
    return _SmoothMouseWheelWrapper(
      controller: details.controller!,
      child: scrollbar,
    );
  }
}

class _SmoothMouseWheelWrapper extends StatefulWidget {
  final ScrollController controller;
  final Widget child;

  const _SmoothMouseWheelWrapper({
    required this.controller,
    required this.child,
  });

  @override
  State<_SmoothMouseWheelWrapper> createState() =>
      _SmoothMouseWheelWrapperState();
}

class _SmoothMouseWheelWrapperState extends State<_SmoothMouseWheelWrapper>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _lastElapsed = Duration.zero;
  double _targetOffset = 0.0;
  double _lastAnimatedOffset = 0.0;
  bool _isAnimating = false;
  bool _pendingMicrotask = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _stopAnimation() {
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _isAnimating = false;
    _lastElapsed = Duration.zero;
  }

  void _onTick(Duration elapsed) {
    if (!mounted ||
        !widget.controller.hasClients ||
        widget.controller.positions.length != 1) {
      _stopAnimation();
      return;
    }

    final position = widget.controller.position;
    final current = position.pixels;

    // Yield immediately if external drag, scrollbar drag, or animateTo moved it.
    if ((current - _lastAnimatedOffset).abs() > 2.5) {
      _stopAnimation();
      return;
    }

    final dtMicros = _lastElapsed == Duration.zero
        ? 16667
        : (elapsed - _lastElapsed).inMicroseconds;
    _lastElapsed = elapsed;
    final dt = (dtMicros / 1000000.0).clamp(0.001, 0.05);

    final diff = _targetOffset - current;
    if (diff.abs() < 0.5) {
      widget.controller.jumpTo(
        _targetOffset.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      _stopAnimation();
      return;
    }

    final factor = 1.0 - math.exp(-14.0 * dt);
    final next = (current + diff * factor).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _lastAnimatedOffset = next;
    widget.controller.jumpTo(next);
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (event.kind != PointerDeviceKind.mouse) return;
    if (!widget.controller.hasClients ||
        widget.controller.positions.length != 1) {
      return;
    }

    final beforeOffset = widget.controller.offset;
    if (_pendingMicrotask) return;
    _pendingMicrotask = true;

    // Run after PointerSignalResolver resolves Scrollable's synchronous jump,
    // but before the next frame is painted, and replace it with smooth easing.
    scheduleMicrotask(() {
      _pendingMicrotask = false;
      if (!mounted ||
          !widget.controller.hasClients ||
          widget.controller.positions.length != 1) {
        return;
      }

      final position = widget.controller.position;
      final afterOffset = position.pixels;
      final actualJump = afterOffset - beforeOffset;
      if (actualJump.abs() < 0.5) return;

      widget.controller.jumpTo(beforeOffset);

      if (_isAnimating) {
        _targetOffset = (_targetOffset + actualJump).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
      } else {
        _targetOffset = (beforeOffset + actualJump).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        _lastAnimatedOffset = beforeOffset;
        _lastElapsed = Duration.zero;
        _isAnimating = true;
        if (!_ticker.isActive) {
          _ticker.start();
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: _handlePointerSignal,
      child: widget.child,
    );
  }
}
