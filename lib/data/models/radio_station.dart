enum StationStatus {
  verifiedLive,
  demoOnly,
  offline,
}

extension StationStatusExtension on StationStatus {
  String get displayName {
    switch (this) {
      case StationStatus.verifiedLive:
        return 'LIVE';
      case StationStatus.demoOnly:
        return 'DEMO ONLY';
      case StationStatus.offline:
        return 'OFFLINE';
    }
  }

  bool get isPlayable => this == StationStatus.verifiedLive;
}

class RadioStation {
  final String id;
  final String name;
  final String tamilName;
  final String description;
  final String language;
  final String category;
  final String location;
  final String logoUrl;
  final String streamUrl;
  final String websiteUrl;
  final StationStatus status;
  final String frequency;
  final int bitrate;
  final bool isFeatured;
  final bool isVisible;

  const RadioStation({
    required this.id,
    required this.name,
    this.tamilName = '',
    required this.description,
    this.language = 'Tamil',
    required this.category,
    required this.location,
    required this.logoUrl,
    required this.streamUrl,
    required this.websiteUrl,
    required this.status,
    this.frequency = '',
    this.bitrate = 128,
    this.isFeatured = false,
    this.isVisible = true,
  });

  String get effectiveDisplayName =>
      tamilName.isNotEmpty ? '$name ($tamilName)' : name;

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    StationStatus parseStatus(String? val) {
      switch (val?.toLowerCase()) {
        case 'live':
        case 'verifiedlive':
          return StationStatus.verifiedLive;
        case 'demo':
        case 'demoonly':
          return StationStatus.demoOnly;
        default:
          return StationStatus.offline;
      }
    }

    final rawVis = json['isVisible'] ?? json['is_visible'];
    final isVis = rawVis is bool
        ? rawVis
        : (rawVis is num ? rawVis != 0 : true);

    return RadioStation(
      id: json['id'] as String,
      name: json['name'] as String,
      tamilName: (json['tamilName'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      language: (json['language'] as String?) ?? 'Tamil',
      category: json['category'] as String,
      location: json['location'] as String,
      logoUrl: json['logoUrl'] as String,
      streamUrl: json['streamUrl'] as String,
      websiteUrl: (json['websiteUrl'] as String?) ?? '',
      status: parseStatus(json['status'] as String?),
      frequency: (json['frequency'] as String?) ?? '',
      bitrate: (json['bitrate'] as num?)?.toInt() ?? 128,
      isFeatured: (json['isFeatured'] as bool?) ?? false,
      isVisible: isVis,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'tamilName': tamilName,
      'description': description,
      'language': language,
      'category': category,
      'location': location,
      'logoUrl': logoUrl,
      'streamUrl': streamUrl,
      'websiteUrl': websiteUrl,
      'status': status.name,
      'frequency': frequency,
      'bitrate': bitrate,
      'isFeatured': isFeatured,
      'isVisible': isVisible,
    };
  }

  RadioStation copyWith({
    String? id,
    String? name,
    String? tamilName,
    String? description,
    String? language,
    String? category,
    String? location,
    String? logoUrl,
    String? streamUrl,
    String? websiteUrl,
    StationStatus? status,
    String? frequency,
    int? bitrate,
    bool? isFeatured,
    bool? isVisible,
  }) {
    return RadioStation(
      id: id ?? this.id,
      name: name ?? this.name,
      tamilName: tamilName ?? this.tamilName,
      description: description ?? this.description,
      language: language ?? this.language,
      category: category ?? this.category,
      location: location ?? this.location,
      logoUrl: logoUrl ?? this.logoUrl,
      streamUrl: streamUrl ?? this.streamUrl,
      websiteUrl: websiteUrl ?? this.websiteUrl,
      status: status ?? this.status,
      frequency: frequency ?? this.frequency,
      bitrate: bitrate ?? this.bitrate,
      isFeatured: isFeatured ?? this.isFeatured,
      isVisible: isVisible ?? this.isVisible,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RadioStation &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;
}
