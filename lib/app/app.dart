import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_theme.dart';
import '../shared/providers/radio_providers.dart';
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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      // App is being completely closed/killed
      final player = ref.read(radioPlayerServiceProvider);
      if (!player.state.isPlaying) {
        player.stop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final brand = ref.watch(brandConfigProvider);
    return MaterialApp.router(
      title: brand.appFullName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.getThemeWithBranding(brand),
      routerConfig: appRouter,
    );
  }
}
