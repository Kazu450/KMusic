class EqPreset {
  const EqPreset({
    required this.name,
    required this.gainsDb,
  });

  final String name;
  final List<double> gainsDb;

  static const List<int> bandFrequenciesHz = [60, 230, 910, 3600, 14000];
  static const List<String> bandLabels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];

  static const List<EqPreset> presets = [
    EqPreset(name: 'Flat', gainsDb: [0.0, 0.0, 0.0, 0.0, 0.0]),
    EqPreset(name: 'Bass Boost', gainsDb: [5.5, 3.5, 0.0, 0.5, 1.0]),
    EqPreset(name: 'Vocal', gainsDb: [-2.0, 0.5, 4.0, 3.5, 0.5]),
    EqPreset(name: 'Acoustic', gainsDb: [3.0, 1.5, 1.0, 2.5, 3.0]),
    EqPreset(name: 'Electronic', gainsDb: [4.5, 2.5, -1.0, 2.0, 4.5]),
  ];
}
