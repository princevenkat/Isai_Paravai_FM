import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app.dart';
import 'services/analytics/analytics_service.dart';
import 'services/audio/radio_audio_handler.dart';
import 'services/storage/brand_config_service.dart';
import 'services/storage/favorites_service.dart';
import 'services/storage/settings_service.dart';
import 'shared/providers/radio_providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Bound in-memory decoded bitmap cache to avoid RAM spikes from high-res station art
  PaintingBinding.instance.imageCache.maximumSize = 100;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 << 20;

  // Enable modern Android 15+ Edge-to-Edge display
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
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
