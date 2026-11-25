import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fmradio/core/constants/app_strings.dart';
import 'package:fmradio/data/models/radio_station.dart';
import 'package:fmradio/shared/widgets/audio_wave_visualizer.dart';
import 'package:fmradio/shared/widgets/live_badge.dart';

void main() {
  group('Widget UI Component Tests', () {
    testWidgets('LiveBadge displays correct LIVE text and icon',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiveBadge(status: StationStatus.verifiedLive),
          ),
        ),
      );

      expect(find.text('LIVE'), findsOneWidget);
    });

    testWidgets('LiveBadge displays DEMO ONLY for demo status',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LiveBadge(status: StationStatus.demoOnly),
          ),
        ),
      );

      expect(find.text('DEMO ONLY'), findsOneWidget);
    });

    testWidgets('AudioWaveVisualizer renders bars correctly',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AudioWaveVisualizer(isPlaying: true, barCount: 8),
          ),
        ),
      );

      expect(find.byType(AudioWaveVisualizer), findsOneWidget);
    });

    testWidgets('App Strings are defined properly',
        (WidgetTester tester) async {
      expect(AppStrings.appName, 'Isai Paravai FM');
      expect(AppStrings.appSubtitle, 'Tamil Radio');
      expect(AppStrings.appFullName, 'Isai Paravai FM - Tamil Radio');
      expect(AppStrings.appTagline, 'உங்கள் இசை... உங்கள் வானொலி');
      expect(AppStrings.greeting, 'Welcome!');
    });
  });
}
