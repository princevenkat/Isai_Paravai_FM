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

  // Configure UI system overlays for dark-purple theme
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF18002F),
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
