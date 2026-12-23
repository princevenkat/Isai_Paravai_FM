import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/theme/app_theme.dart';
import '../services/storage/review_service.dart';
import '../shared/providers/radio_providers.dart';
import '../shared/widgets/mac_scroll_behavior.dart';
import '../shared/widgets/mac_window_title_bar.dart';
import 'router.dart';

class TamilRadioApp extends ConsumerStatefulWidget {
  const TamilRadioApp({super.key});

  @override
  ConsumerState<TamilRadioApp> createState() => _TamilRadioAppState();
}

class _TamilRadioAppState extends ConsumerState<TamilRadioApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Ensure RadioPlayerService is instantiated so last session restores on startup
      ref.read(radioPlayerServiceProvider);
      _requestNotificationPermission();
      Future.delayed(const Duration(seconds: 10), () {
        if (mounted) {
          ReviewService.recordAppOpenAndMaybePrompt();
        }
      });
    });
  }

  Future<void> _requestNotificationPermission() async {
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      try {
        ref.read(radioPlayerServiceProvider).savePlaybackSession();
      } catch (_) {}
    } else if (state == AppLifecycleState.detached) {
      // App is being completely closed/killed
      try {
        final player = ref.read(radioPlayerServiceProvider);
        player.savePlaybackSession();
        player.stop();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final brand = ref.watch(brandConfigProvider);
    return MaterialApp.router(
      title: brand.appFullName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.getThemeWithBranding(brand),
      scrollBehavior: const MacLikeScrollBehavior(),
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        final isDesktop = !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux ||
                defaultTargetPlatform == TargetPlatform.macOS);
        if (!isDesktop) return child;
        return Column(
          children: [
            MacWindowTitleBar(title: brand.appFullName),
            Expanded(child: child),
          ],
        );
      },
      routerConfig: appRouter,
    );
  }
}
