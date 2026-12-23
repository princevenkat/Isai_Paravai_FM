import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// macOS-style integrated dark title bar for desktop windows.
class MacWindowTitleBar extends StatefulWidget {
  final String title;

  const MacWindowTitleBar({
    super.key,
    required this.title,
  });

  @override
  State<MacWindowTitleBar> createState() => _MacWindowTitleBarState();
}

class _MacWindowTitleBarState extends State<MacWindowTitleBar>
    with WindowListener {
  bool _hoveringControls = false;
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _syncMaximizedState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _syncMaximizedState() async {
    try {
      final max = await windowManager.isMaximized();
      if (mounted && max != _isMaximized) {
        setState(() => _isMaximized = max);
      }
    } catch (_) {}
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _isMaximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _isMaximized = false);
  }

  Future<void> _toggleMaximize() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1B0636),
      child: Container(
        width: double.infinity,
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xFF1B0636),
          border: Border(
            bottom: BorderSide(
              color: Colors.white.withAlpha(24),
              width: 1,
            ),
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Full-width drag & double-click maximize area
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) {
                  try {
                    windowManager.startDragging();
                  } catch (_) {}
                },
                onDoubleTap: _toggleMaximize,
                child: const SizedBox.expand(),
              ),
            ),
            // Centered app title & icon (non-interactive so dragging works)
            IgnorePointer(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Image.asset(
                      'assets/images/app_logo_full.png',
                      width: 16,
                      height: 16,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.title,
                    style: TextStyle(
                      color: Colors.white.withAlpha(235),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            // Window controls on the right side (Minimize, Maximize, Close)
            Positioned(
              right: 14,
              top: 0,
              bottom: 0,
              child: Center(
                child: MouseRegion(
                  onEnter: (_) => setState(() => _hoveringControls = true),
                  onExit: (_) => setState(() => _hoveringControls = false),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TrafficLightButton(
                        color: const Color(0xFFFEBC2E),
                        borderColor: const Color(0xFFD89E24),
                        icon: Icons.remove_rounded,
                        showIcon: _hoveringControls,
                        tooltip: 'Minimize',
                        onTap: () {
                          try {
                            windowManager.minimize();
                          } catch (_) {}
                        },
                      ),
                      const SizedBox(width: 8),
                      _TrafficLightButton(
                        color: const Color(0xFF28C840),
                        borderColor: const Color(0xFF1AAB29),
                        icon: _isMaximized
                            ? Icons.close_fullscreen_rounded
                            : Icons.open_in_full_rounded,
                        showIcon: _hoveringControls,
                        tooltip: _isMaximized ? 'Restore' : 'Maximize',
                        onTap: _toggleMaximize,
                      ),
                      const SizedBox(width: 8),
                      _TrafficLightButton(
                        color: const Color(0xFFFF5F57),
                        borderColor: const Color(0xFFE0443E),
                        icon: Icons.close_rounded,
                        showIcon: _hoveringControls,
                        tooltip: 'Close',
                        onTap: () {
                          try {
                            windowManager.close();
                          } catch (_) {}
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrafficLightButton extends StatelessWidget {
  final Color color;
  final Color borderColor;
  final IconData icon;
  final bool showIcon;
  final String tooltip;
  final VoidCallback onTap;

  const _TrafficLightButton({
    required this.color,
    required this.borderColor,
    required this.icon,
    required this.showIcon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 13,
          height: 13,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: borderColor, width: 0.7),
          ),
          alignment: Alignment.center,
          child: showIcon
              ? Icon(
                  icon,
                  size: 9,
                  color: const Color(0xFF3A0E0E).withAlpha(210),
                )
              : null,
        ),
      ),
    );
  }
}
