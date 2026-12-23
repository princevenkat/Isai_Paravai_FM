import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../services/storage/brand_config_service.dart';
import '../../services/storage/review_service.dart';
import '../../services/storage/settings_service.dart';
import '../../shared/providers/radio_providers.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    _checkNotificationPermissionSync();
  }

  Future<void> _checkNotificationPermissionSync() async {
    final status = await Permission.notification.status;
    if (mounted && status.isDenied) {
      final settingsService = ref.read(settingsServiceProvider);
      if (settingsService.getNotificationsEnabled()) {
        await settingsService.setNotificationsEnabled(false);
        setState(() {});
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    ref.watch(brandConfigProvider);
    final settingsService = ref.watch(settingsServiceProvider);
    final playerService = ref.watch(radioPlayerServiceProvider);
    final sleepRemaining = playerService.state.sleepTimerRemaining;
    final isWindows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: AppColors.backgroundGradient,
        ),
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.brightGold,
            backgroundColor: AppColors.midnightPurple,
            onRefresh: () async {
              await Future.wait([
                ref.read(brandConfigProvider).fetchRemoteConfig(),
                ref.refresh(allStationsProvider.future),
              ]);
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isDesktopWide = constraints.maxWidth >= 740;
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: isDesktopWide
                          ? (constraints.maxHeight - 116).clamp(0.0, double.infinity)
                          : 0.0,
                    ),
                    child: Center(
                      heightFactor: isDesktopWide ? null : 1.0,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
              Text(
                'Settings',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Application preferences & information',
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 20),

              // Audio & Playback Section
              _buildSectionHeader('Audio & Playback'),
              _buildSettingsCard([
                ListTile(
                  leading: Icon(Icons.timer_outlined,
                      color: AppColors.neonHighlight),
                  title: const Text('Sleep Timer'),
                  subtitle: Text(
                    sleepRemaining != null
                        ? 'Active: ${sleepRemaining.inMinutes} mins left'
                        : 'Off',
                    style: TextStyle(
                      color: sleepRemaining != null
                          ? AppColors.liveIndicator
                          : AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white),
                  onTap: () => _showSleepTimerPicker(context, playerService),
                ),
                Divider(color: AppColors.cardBorder, height: 1),
                ListTile(
                  leading: Icon(Icons.high_quality_rounded,
                      color: AppColors.accentPurple),
                  title: const Text('Streaming Quality'),
                  subtitle: Text(
                    settingsService.getStreamQuality(),
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  trailing: const Icon(Icons.chevron_right, color: Colors.white),
                  onTap: () => _showQualityDialog(context, settingsService),
                ),
              ]),

              const SizedBox(height: 20),

              // Appearance & Preferences
              _buildSectionHeader('Appearance & Preferences'),
              _buildSettingsCard([
                ListTile(
                  leading: Icon(Icons.palette_outlined,
                      color: AppColors.primaryPurple),
                  title: const Text('App Theme'),
                  subtitle: Text(
                    'Premium Dark Purple',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  trailing: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: AppColors.primaryGradient,
                    ),
                  ),
                ),
                Divider(color: AppColors.cardBorder, height: 1),
                SwitchListTile(
                  secondary: Icon(Icons.notifications_active_outlined,
                      color: AppColors.accentPurple),
                  title: const Text('Notifications'),
                  subtitle: Text(
                    'Media playback notification & updates',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  value: settingsService.getNotificationsEnabled(),
                  activeColor: AppColors.neonHighlight,
                  onChanged: (val) async {
                    if (val) {
                      final status = await Permission.notification.status;
                      if (!status.isGranted) {
                        final requested = await Permission.notification.request();
                        if (!requested.isGranted) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: const Text('Notification permission is required to display playback controls.'),
                                action: SnackBarAction(
                                  label: 'Open Settings',
                                  onPressed: () => openAppSettings(),
                                ),
                              ),
                            );
                          }
                          await settingsService.setNotificationsEnabled(false);
                          setState(() {});
                          return;
                        }
                      }
                    }
                    await settingsService.setNotificationsEnabled(val);
                    if (context.mounted) {
                      setState(() {});
                    }
                  },
                ),
              ]),

              if (!isWindows) ...[
                const SizedBox(height: 20),

                // About Section
                _buildSectionHeader('About'),
                _buildSettingsCard([
                  ListTile(
                    leading: Icon(Icons.star_rate_rounded,
                        color: AppColors.neonHighlight),
                    title: const Text('Rate & Review App'),
                    subtitle: Text(
                      'Enjoying ${BrandConfigService.instance.appName}? Leave a 5-star review on Google Play',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                    trailing: const Icon(Icons.chevron_right, color: Colors.white),
                    onTap: () => ReviewService.showRatePopup(context),
                  ),
                  Divider(color: AppColors.cardBorder, height: 1),
                  ListTile(
                    leading: Icon(Icons.share_outlined,
                        color: AppColors.neonHighlight),
                    title: const Text('Share App'),
                    subtitle: Text(
                      'Share ${BrandConfigService.instance.appName} with friends and family',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                    trailing: const Icon(Icons.chevron_right, color: Colors.white),
                    onTap: () async {
                      final brand = BrandConfigService.instance;
                      final box = context.findRenderObject() as RenderBox?;
                      final origin = box != null
                          ? box.localToGlobal(Offset.zero) & box.size
                          : null;
                      const appUrl = AppStrings.playStoreUrl;
                      final shareText = '🎵 ${brand.appFullName}\n'
                          '${brand.appTagline} • ${brand.appTaglineEn}\n\n'
                          'Tune in to 24x7 non-stop Tamil FM radio stations live:\n'
                          '$appUrl';
                      await Share.share(
                        shareText,
                        subject: brand.appFullName,
                        sharePositionOrigin: origin,
                      );
                    },
                  ),
                  Divider(color: AppColors.cardBorder, height: 1),
                  ListTile(
                    leading: Icon(Icons.info_outline_rounded,
                        color: AppColors.primaryPurple),
                    title: Text(BrandConfigService.instance.appFullName),
                    subtitle: Text(
                      'Version ${BrandConfigService.instance.version} • ${BrandConfigService.instance.author}\n${BrandConfigService.instance.appTagline}',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                ]),
              ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ),
      ),
    ),
  );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: AppColors.neonHighlight,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildSettingsCard(List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(children: children),
      ),
    );
  }

  void _showSleepTimerPicker(
      BuildContext context, dynamic playerService) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.cardBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Set Sleep Timer',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 16),
              ...[15, 30, 45, 60].map((min) {
                return ListTile(
                  title: Text('$min Minutes',
                      style: const TextStyle(color: Colors.white)),
                  onTap: () {
                    playerService.startSleepTimer(Duration(minutes: min));
                    Navigator.of(ctx).pop();
                    setState(() {});
                  },
                );
              }),
              Divider(color: AppColors.cardBorder),
              ListTile(
                title: const Text('Turn Off Timer',
                    style: TextStyle(color: AppColors.error)),
                onTap: () {
                  playerService.cancelSleepTimer();
                  Navigator.of(ctx).pop();
                  setState(() {});
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showQualityDialog(
      BuildContext context, SettingsService settingsService) {
    final options = [
      'High (128 kbps)',
      'Medium (64 kbps)',
      'Data Saver (32 kbps)'
    ];
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardBackground,
        title: const Text('Streaming Quality',
            style: TextStyle(color: Colors.white)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: options.map((opt) {
            return RadioListTile<String>(
              title: Text(opt, style: const TextStyle(color: Colors.white)),
              value: opt,
              groupValue: settingsService.getStreamQuality(),
              activeColor: AppColors.neonHighlight,
              onChanged: (val) async {
                if (val != null) {
                  final nav = Navigator.of(ctx);
                  await settingsService.setStreamQuality(val);
                  if (mounted) setState(() {});
                  nav.pop();
                }
              },
            );
          }).toList(),
        ),
      ),
    );
  }
}
