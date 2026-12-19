import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_strings.dart';

class ReviewService {
  ReviewService._();

  static const String _opensKey = 'review_app_opens_count';
  static const String _lastPromptMsKey = 'review_last_prompt_ms';
  static const int _minOpensBeforePrompt = 3;
  static const int _cooldownDays = 30;

  /// Records an app launch and triggers Google Play's native In-App Review
  /// sheet when the user has used the app at least 3 times and hasn't been
  /// prompted in the last 30 days.
  static Future<void> recordAppOpenAndMaybePrompt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final opens = (prefs.getInt(_opensKey) ?? 0) + 1;
      await prefs.setInt(_opensKey, opens);

      if (opens < _minOpensBeforePrompt) return;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = prefs.getInt(_lastPromptMsKey) ?? 0;
      const cooldownMs = _cooldownDays * 24 * 60 * 60 * 1000;
      if (lastMs > 0 && (nowMs - lastMs) < cooldownMs) return;

      final inAppReview = InAppReview.instance;
      if (await inAppReview.isAvailable()) {
        await prefs.setInt(_lastPromptMsKey, nowMs);
        await inAppReview.requestReview();
      }
    } catch (_) {}
  }

  /// Opens the app's Google Play Store listing for manual rating/review
  /// (recommended over requestReview() for user-tapped "Rate Us" buttons).
  static Future<void> openStoreForReview() async {
    try {
      await InAppReview.instance.openStoreListing();
      return;
    } catch (_) {}

    try {
      final uri = Uri.parse(AppStrings.playStoreUrl);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
}
