import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_theme.dart';
import '../shared/providers/radio_providers.dart';
import 'router.dart';

class TamilRadioApp extends ConsumerWidget {
  const TamilRadioApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brand = ref.watch(brandConfigProvider);
    return MaterialApp.router(
      title: brand.appFullName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.getThemeWithBranding(brand),
      routerConfig: appRouter,
    );
  }
}
