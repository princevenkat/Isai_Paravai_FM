class EqualizerState {
  final bool isEnabled;
  final String preset;
  final List<double> bandGains; // 5 bands in dB (-10.0 to +10.0)
  final double bassBoost; // 0.0 to 1.0
  final double virtualizer; // 0.0 to 1.0

  static const List<String> bandFrequencies = [
    '60 Hz',
    '230 Hz',
    '910 Hz',
    '3.6 kHz',
    '14 kHz',
  ];

  static const Map<String, List<double>> presets = {
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Bass Boost': [9.0, 6.0, 1.0, -2.0, -4.0],
    'Vocal': [-4.0, 1.0, 7.0, 6.0, 2.0],
    'Pop': [4.0, 6.0, 1.0, 5.0, 6.0],
    'Rock': [8.0, 4.0, -2.0, 4.0, 7.0],
    'Classical': [5.0, 3.0, -1.0, 5.0, 6.0],
    'Party': [9.0, 7.0, 2.0, 6.0, 8.0],
  };

  static const Map<String, double> presetBassBoosts = {
    'Flat': 0.0,
    'Bass Boost': 0.85,
    'Vocal': 0.1,
    'Pop': 0.4,
    'Rock': 0.6,
    'Classical': 0.2,
    'Party': 0.9,
  };

  const EqualizerState({
    this.isEnabled = true,
    this.preset = 'Flat',
    this.bandGains = const [0.0, 0.0, 0.0, 0.0, 0.0],
    this.bassBoost = 0.2,
    this.virtualizer = 0.1,
  });

  EqualizerState copyWith({
    bool? isEnabled,
    String? preset,
    List<double>? bandGains,
    double? bassBoost,
    double? virtualizer,
  }) {
    return EqualizerState(
      isEnabled: isEnabled ?? this.isEnabled,
      preset: preset ?? this.preset,
      bandGains: bandGains ?? this.bandGains,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
    );
  }
}
