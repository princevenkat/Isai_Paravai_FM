import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../data/models/radio_station.dart';

class LiveBadge extends StatelessWidget {
  final StationStatus status;
  final bool compact;

  const LiveBadge({
    super.key,
    required this.status,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    Color badgeColor;
    String label;
    IconData icon;

    switch (status) {
      case StationStatus.verifiedLive:
        badgeColor = AppColors.liveIndicator;
        label = 'LIVE';
        icon = Icons.fiber_manual_record;
        break;
      case StationStatus.demoOnly:
        badgeColor = AppColors.warning;
        label = compact ? 'DEMO' : 'DEMO ONLY';
        icon = Icons.info_outline;
        break;
      case StationStatus.offline:
        badgeColor = AppColors.offlineIndicator;
        label = 'OFFLINE';
        icon = Icons.radio_button_off;
        break;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: badgeColor.withAlpha(40),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: badgeColor.withAlpha(120),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: compact ? 8 : 10,
            color: badgeColor,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: badgeColor,
              fontSize: compact ? 9 : 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
            ),
          ),
        ],
      ),
    );
  }
}
