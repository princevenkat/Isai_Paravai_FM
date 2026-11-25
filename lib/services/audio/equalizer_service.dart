import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/equalizer_state.dart';
import 'radio_audio_handler.dart';

class EqualizerNotifier extends StateNotifier<EqualizerState> {
  SharedPreferences? _prefs;
  final RadioAudioHandler? _audioHandler;
  static const String _storageKey = 'user_audio_equalizer_settings';

  EqualizerNotifier({
    SharedPreferences? prefs,
    RadioAudioHandler? audioHandler,
  })  : _prefs = prefs,
        _audioHandler = audioHandler,
        super(const EqualizerState()) {
    _init();
  }

  Future<void> _init() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      _loadFromStorage();
      _applyToAudio();
    } catch (_) {
      // ignore
    }
  }

  void _loadFromStorage() {
    if (_prefs == null) return;
    try {
      final raw = _prefs!.getString(_storageKey);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        state = EqualizerState(
          isEnabled: data['isEnabled'] as bool? ?? true,
          preset: data['preset'] as String? ?? 'Flat',
          bandGains: (data['bandGains'] as List<dynamic>?)
                  ?.map((e) => (e as num).toDouble())
                  .toList() ??
              const [0.0, 0.0, 0.0, 0.0, 0.0],
          bassBoost: (data['bassBoost'] as num?)?.toDouble() ?? 0.2,
          virtualizer: (data['virtualizer'] as num?)?.toDouble() ?? 0.1,
        );
      }
    } catch (_) {
      // fallback to initial state
    }
  }

  Future<void> _saveToStorage() async {
    if (_prefs == null) return;
    try {
      final data = {
        'isEnabled': state.isEnabled,
        'preset': state.preset,
        'bandGains': state.bandGains,
        'bassBoost': state.bassBoost,
        'virtualizer': state.virtualizer,
      };
      await _prefs!.setString(_storageKey, jsonEncode(data));
    } catch (_) {
      // ignore
    }
  }

  void _applyToAudio() {
    _audioHandler?.applyEqualizer(
      enabled: state.isEnabled,
      gains: state.bandGains,
      bassBoost: state.bassBoost,
    );
  }

  void toggleEnabled(bool enabled) {
    state = state.copyWith(isEnabled: enabled);
    _saveToStorage();
    _applyToAudio();
  }

  void setPreset(String presetName) {
    if (EqualizerState.presets.containsKey(presetName)) {
      final gains = List<double>.from(EqualizerState.presets[presetName]!);
      state = state.copyWith(
        preset: presetName,
        bandGains: gains,
        isEnabled: true,
      );
      _saveToStorage();
      _applyToAudio();
    }
  }

  void setBandGain(int index, double gain) {
    if (index >= 0 && index < state.bandGains.length) {
      final updated = List<double>.from(state.bandGains);
      updated[index] = gain.clamp(-10.0, 10.0);
      state = state.copyWith(
        bandGains: updated,
        preset: 'Custom',
        isEnabled: true,
      );
      _saveToStorage();
      _applyToAudio();
    }
  }

  void setBassBoost(double value) {
    state = state.copyWith(bassBoost: value.clamp(0.0, 1.0));
    _saveToStorage();
    _applyToAudio();
  }

  void setVirtualizer(double value) {
    state = state.copyWith(virtualizer: value.clamp(0.0, 1.0));
    _saveToStorage();
    _applyToAudio();
  }

  void reset() {
    state = const EqualizerState(
      isEnabled: true,
      preset: 'Flat',
      bandGains: [0.0, 0.0, 0.0, 0.0, 0.0],
      bassBoost: 0.0,
      virtualizer: 0.0,
    );
    _saveToStorage();
    _applyToAudio();
  }
}
