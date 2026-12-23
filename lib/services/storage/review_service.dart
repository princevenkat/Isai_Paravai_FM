import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app/router.dart';
import '../../core/constants/app_strings.dart';
import '../../shared/widgets/rate_app_sheet.dart';

class ReviewService {
  ReviewService._();

  static const String _opensKey = 'review_app_opens_count';
  static const String _lastPromptMsKey = 'review_last_prompt_ms';
  static const String _completedKey = 'review_completed';
  static const int _minOpensBeforePrompt = 3;
  static const int _cooldownDays = 30;

  /// Records an app launch and shows the Play Store–style 5-star review popup
  /// once the user has opened the app at least 3 times (and hasn't rated or
  /// been prompted in the last 30 days).
  static Future<void> recordAppOpenAndMaybePrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final opens = (prefs.getInt(_opensKey) ?? 0) + 1;
      await prefs.setInt(_opensKey, opens);

      if (prefs.getBool(_completedKey) == true) return;
      if (opens < _minOpensBeforePrompt) return;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = prefs.getInt(_lastPromptMsKey) ?? 0;
      const cooldownMs = _cooldownDays * 24 * 60 * 60 * 1000;
      if (lastMs > 0 && (nowMs - lastMs) < cooldownMs) return;

      await prefs.setInt(_lastPromptMsKey, nowMs);

      // Prefer Google Play's native zero-redirect In-App Review sheet when
      // running a Play Store-installed build; fall back to our 5-star sheet.
      final inAppReview = InAppReview.instance;
      if (await inAppReview.isAvailable()) {
        await inAppReview.requestReview();
        return;
      }

      final ctx = appRouter.routerDelegate.navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await showPlayStoreStyleReviewSheet(ctx);
      }
    } catch (_) {}
  }

  /// Shows the Play Store–style 5-star rating popup immediately (e.g. from Settings).
  static Future<void> showRatePopup(BuildContext context) async {
    await showPlayStoreStyleReviewSheet(context);
  }

  /// Directly opens the app's store listing (Microsoft Store on Windows,
  /// Google Play on Android).
  static Future<void> openStoreForReview() async {
    try {
      await InAppReview.instance.openStoreListing();
      return;
    } catch (_) {}

    try {
      final isWindows =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
      final uri = Uri.parse(
        isWindows ? 'ms-windows-store://home' : AppStrings.playStoreUrl,
      );
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
}
