import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/api_config.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../services/analytics/analytics_service.dart';
import '../../services/storage/brand_config_service.dart';

Future<void> showPlayStoreStyleReviewSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => const _PlayStoreStyleReviewSheet(),
  );
}

class _PlayStoreStyleReviewSheet extends StatefulWidget {
  const _PlayStoreStyleReviewSheet();

  @override
  State<_PlayStoreStyleReviewSheet> createState() =>
      _PlayStoreStyleReviewSheetState();
}

class _PlayStoreStyleReviewSheetState
    extends State<_PlayStoreStyleReviewSheet> {
  int _selectedStars = 0;
  bool _submitting = false;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _feedbackCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _feedbackCtrl.dispose();
    super.dispose();
  }

  String get _ratingCaption {
    switch (_selectedStars) {
      case 1:
        return 'Needs improvement';
      case 2:
        return 'Could be better';
      case 3:
        return 'It\'s okay';
      case 4:
        return 'Really like it!';
      case 5:
        return 'Love it! ❤️';
      default:
        return 'Tap a star to rate';
    }
  }

  Future<void> _submit() async {
    if (_selectedStars == 0 || _submitting) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final reviewText = _feedbackCtrl.text.trim();
    setState(() => _submitting = true);

    // Optionally record in MySQL without blocking Google Play submission
    try {
      await http
          .post(
            Uri.parse(ApiConfig.reviewsUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'rating': _selectedStars,
              'userName': _nameCtrl.text.trim(),
              'reviewText': reviewText,
              'deviceId': AnalyticsService.instance.deviceId,
              'deviceModel': AnalyticsService.instance.deviceModel,
              'appVersion': BrandConfigService.instance.version,
            }),
          )
          .timeout(const Duration(seconds: 5));

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('review_completed', true);
      await prefs.setInt(
        'review_last_prompt_ms',
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}

    if (_selectedStars >= 4) {
      if (reviewText.isNotEmpty) {
        try {
          await Clipboard.setData(ClipboardData(text: reviewText));
        } catch (_) {}
      }

      if (mounted) {
        Navigator.of(context).pop();
      }

      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            reviewText.isNotEmpty
                ? 'Review copied! Opening Google Play to post your $_selectedStars★ rating...'
                : 'Opening Google Play to post your $_selectedStars★ rating...',
          ),
          backgroundColor: AppColors.primaryPurple,
          behavior: SnackBarBehavior.floating,
        ),
      );

      bool opened = false;
      try {
        await InAppReview.instance.openStoreListing();
        opened = true;
      } catch (_) {}

      if (!opened) {
        try {
          await launchUrl(
            Uri.parse(AppStrings.playStoreUrl),
            mode: LaunchMode.externalApplication,
          );
        } catch (_) {}
      }
      return;
    }

    if (mounted) {
      Navigator.of(context).pop();
    }

    messenger?.showSnackBar(
      SnackBar(
        content: Text('Thank you for your $_selectedStars★ feedback!'),
        backgroundColor: AppColors.primaryPurple,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final brand = BrandConfigService.instance;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: AppColors.cardBorder, width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(140),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 22 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Drag Handle
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: AppColors.textMuted.withAlpha(140),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              // Header Row (App Icon + Name + In-App Review badge)
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.asset(
                      'assets/images/app_logo_full.png',
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 48,
                        height: 48,
                        color: AppColors.primaryPurple,
                        child: const Icon(Icons.radio, color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          brand.appFullName,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              Icons.star_rounded,
                              size: 15,
                              color: AppColors.neonHighlight,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Rate & Review',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 20),

              Text(
                'Enjoying ${brand.appName}?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _ratingCaption,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _selectedStars > 0
                      ? AppColors.neonHighlight
                      : AppColors.textSecondary,
                ),
              ),

              const SizedBox(height: 16),

              // Interactive 5-Star Row
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (idx) {
                  final starNum = idx + 1;
                  final filled = starNum <= _selectedStars;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedStars = starNum),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: AnimatedScale(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutBack,
                        scale: filled ? 1.15 : 1.0,
                        child: Icon(
                          filled
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 42,
                          color: filled
                              ? AppColors.neonHighlight
                              : AppColors.textMuted,
                        ),
                      ),
                    ),
                  );
                }),
              ),

              // Review fields shown in-app for all star ratings (1-5)
              if (_selectedStars > 0) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _nameCtrl,
                  textInputAction: TextInputAction.next,
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Your name (optional)',
                    hintStyle:
                        TextStyle(color: AppColors.textMuted, fontSize: 13),
                    filled: true,
                    fillColor: AppColors.mainBackground.withAlpha(170),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.neonHighlight),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _feedbackCtrl,
                  maxLines: 3,
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: _selectedStars >= 4
                        ? 'Share what you love about the app (optional)...'
                        : 'Tell us what we can improve (optional)...',
                    hintStyle:
                        TextStyle(color: AppColors.textMuted, fontSize: 13),
                    filled: true,
                    fillColor: AppColors.mainBackground.withAlpha(170),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.cardBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: AppColors.neonHighlight),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 22),

              // Action Buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          _submitting ? null : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: BorderSide(color: AppColors.cardBorder),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Not now',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: _selectedStars > 0
                            ? AppColors.primaryGradient
                            : null,
                        color: _selectedStars > 0
                            ? null
                            : AppColors.secondaryBackground,
                      ),
                      child: ElevatedButton(
                        onPressed:
                            (_selectedStars == 0 || _submitting) ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.transparent,
                          shadowColor: Colors.transparent,
                          disabledBackgroundColor: Colors.transparent,
                          foregroundColor: Colors.white,
                          disabledForegroundColor: AppColors.textMuted,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _submitting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor:
                                      AlwaysStoppedAnimation<Color>(Colors.white),
                                ),
                              )
                            : Text(
                                _selectedStars >= 4
                                    ? 'Post on Google Play'
                                    : 'Submit Feedback',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
