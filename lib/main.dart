import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:window_manager/window_manager.dart';
import 'app/app.dart';
import 'services/analytics/analytics_service.dart';
import 'services/audio/radio_audio_handler.dart';
import 'services/storage/brand_config_service.dart';
import 'services/storage/favorites_service.dart';
import 'services/storage/settings_service.dart';
import 'shared/providers/radio_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize desktop audio engine (Windows / Linux) and Mac-style window
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    JustAudioMediaKit.ensureInitialized(
      windows: true,
      linux: true,
    );
  }
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await windowManager.ensureInitialized();
    const windowOptions = WindowOptions(
      minimumSize: Size(420, 680),
      center: true,
      backgroundColor: Color(0xFF140426),
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  // Bound in-memory decoded bitmap cache to avoid RAM spikes from high-res station art
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 << 20;

  // Enable Edge-to-Edge without calling deprecated Window status/nav bar color APIs
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  // Initialize AudioService with RadioAudioHandler
  final audioHandler = await AudioService.init(
    builder: () => RadioAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.tamilradio.isai.audio',
      androidNotificationChannelName: 'Isai Paravai FM Playback',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: true,
      androidNotificationIcon: 'mipmap/ic_launcher',
      artDownscaleWidth: 256,
      artDownscaleHeight: 256,
    ),
  );

  // Initialize Persistent Local Storage
  final favoritesService = await FavoritesService.init();
  final settingsService = await SettingsService.init();
  await AnalyticsService.instance.init();
  await BrandConfigService.instance.init();

  runApp(
    ProviderScope(
      overrides: [
        audioHandlerProvider.overrideWithValue(audioHandler),
        favoritesServiceProvider.overrideWithValue(favoritesService),
        settingsServiceProvider.overrideWithValue(settingsService),
      ],
      child: const TamilRadioApp(),
    ),
  );
}
