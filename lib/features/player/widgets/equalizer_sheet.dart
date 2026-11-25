import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/constants/app_colors.dart';
import '../../../data/models/equalizer_state.dart';
import '../../../shared/providers/radio_providers.dart';

class EqualizerSheet extends ConsumerWidget {
  const EqualizerSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eqState = ref.watch(equalizerProvider);
    final eqNotifier = ref.read(equalizerProvider.notifier);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top drag handle
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(40),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Header: Title & Enable Switch
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.primaryPurple.withAlpha(50),
                        ),
                        child: Icon(
                          Icons.tune_rounded,
                          color: AppColors.neonHighlight,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Audio Equalizer',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            'Fine-tune frequencies & bass boost',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Switch(
                    value: eqState.isEnabled,
                    activeColor: AppColors.neonHighlight,
                    activeTrackColor: AppColors.primaryPurple,
                    inactiveThumbColor: AppColors.textMuted,
                    inactiveTrackColor: AppColors.secondaryBackground,
                    onChanged: (val) => eqNotifier.toggleEnabled(val),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Presets Selection
              Text(
                'PRESETS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  children: [
                    ...EqualizerState.presets.keys.map((preset) {
                      final isSelected = eqState.preset == preset;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          selected: isSelected,
                          label: Text(preset),
                          labelStyle: TextStyle(
                            fontSize: 12,
                            fontWeight: isSelected
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: isSelected
                                ? Colors.white
                                : AppColors.textSecondary,
                          ),
                          selectedColor: AppColors.primaryPurple,
                          backgroundColor: AppColors.secondaryBackground,
                          side: BorderSide(
                            color: isSelected
                                ? AppColors.neonHighlight
                                : AppColors.cardBorder,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          onSelected: (selected) {
                            if (selected) {
                              eqNotifier.setPreset(preset);
                            }
                          },
                        ),
                      );
                    }),
                    if (eqState.preset == 'Custom')
                      ChoiceChip(
                        selected: true,
                        label: const Text('Custom'),
                        labelStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        selectedColor: AppColors.accentPurple,
                        backgroundColor: AppColors.secondaryBackground,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        onSelected: (_) {},
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 5-Band Vertical Equalizer Sliders
              Container(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
                decoration: BoxDecoration(
                  color: AppColors.secondaryBackground,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Opacity(
                  opacity: eqState.isEnabled ? 1.0 : 0.4,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: List.generate(5, (index) {
                      final gain = eqState.bandGains[index];
                      final freq = EqualizerState.bandFrequencies[index];

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // dB Gain Indicator
                          Text(
                            gain > 0 ? '+${gain.round()}dB' : '${gain.round()}dB',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: gain != 0
                                  ? AppColors.neonHighlight
                                  : AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),

                          // Vertical Slider
                          SizedBox(
                            height: 140,
                            width: 44,
                            child: RotatedBox(
                              quarterTurns: 3,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 4,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 14,
                                  ),
                                  activeTrackColor: AppColors.neonHighlight,
                                  inactiveTrackColor: AppColors.cardBorder,
                                  thumbColor: Colors.white,
                                  overlayColor:
                                      AppColors.neonHighlight.withAlpha(50),
                                ),
                                child: Slider(
                                  value: gain,
                                  min: -10.0,
                                  max: 10.0,
                                  divisions: 20,
                                  onChanged: eqState.isEnabled
                                      ? (val) => eqNotifier.setBandGain(index, val)
                                      : null,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),

                          // Frequency Label
                          Text(
                            freq,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Effects Controls (Bass Boost & 3D Virtualizer)
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.secondaryBackground,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Opacity(
                  opacity: eqState.isEnabled ? 1.0 : 0.4,
                  child: Column(
                    children: [
                      // Bass Boost
                      Row(
                        children: [
                          Icon(
                            Icons.speaker_rounded,
                            color: AppColors.neonHighlight,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Bass Boost',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Text(
                            '${(eqState.bassBoost * 100).round()}%',
                            style: TextStyle(
                              color: AppColors.neonHighlight,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          activeTrackColor: AppColors.primaryPurple,
                          inactiveTrackColor: AppColors.cardBorder,
                          thumbColor: AppColors.neonHighlight,
                        ),
                        child: Slider(
                          value: eqState.bassBoost,
                          min: 0.0,
                          max: 1.0,
                          onChanged: eqState.isEnabled
                              ? (val) => eqNotifier.setBassBoost(val)
                              : null,
                        ),
                      ),
                      Divider(color: AppColors.cardBorder, height: 16),

                      // 3D Virtualizer
                      Row(
                        children: [
                          Icon(
                            Icons.surround_sound_rounded,
                            color: AppColors.accentPurple,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              '3D Surround Virtualizer',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Text(
                            '${(eqState.virtualizer * 100).round()}%',
                            style: TextStyle(
                              color: AppColors.accentPurple,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          activeTrackColor: AppColors.accentPurple,
                          inactiveTrackColor: AppColors.cardBorder,
                          thumbColor: Colors.white,
                        ),
                        child: Slider(
                          value: eqState.virtualizer,
                          min: 0.0,
                          max: 1.0,
                          onChanged: eqState.isEnabled
                              ? (val) => eqNotifier.setVirtualizer(val)
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Bottom Actions (Reset & Done)
              Row(
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                      side: BorderSide(color: AppColors.cardBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Reset'),
                    onPressed: () => eqNotifier.reset(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryPurple,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Done',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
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
