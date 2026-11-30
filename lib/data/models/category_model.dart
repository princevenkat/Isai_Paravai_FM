class StationCategory {
  final String id;
  final String nameEn;
  final String nameTa;
  final String iconName;
  final String imageUrl;
  final int displayOrder;

  const StationCategory({
    required this.id,
    required this.nameEn,
    required this.nameTa,
    required this.iconName,
    this.imageUrl = '',
    this.displayOrder = 0,
  });

  factory StationCategory.fromJson(Map<String, dynamic> json) {
    return StationCategory(
      id: json['id'] as String? ?? '',
      nameEn: json['nameEn'] as String? ?? json['name_en'] as String? ?? '',
      nameTa: json['nameTa'] as String? ?? json['name_ta'] as String? ?? '',
      iconName: json['iconName'] as String? ?? json['icon_name'] as String? ?? 'radio',
      imageUrl: json['imageUrl'] as String? ?? json['image_url'] as String? ?? '',
      displayOrder: json['displayOrder'] as int? ?? json['display_order'] as int? ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'nameEn': nameEn,
      'nameTa': nameTa,
      'iconName': iconName,
      'imageUrl': imageUrl,
      'displayOrder': displayOrder,
    };
  }

  static const List<StationCategory> defaultCategories = [
    StationCategory(
      id: 'all',
      nameEn: 'All Stations',
      nameTa: 'அனைத்தும்',
      iconName: 'radio',
      displayOrder: 0,
    ),
    StationCategory(
      id: 'my_playlists',
      nameEn: 'My Playlists',
      nameTa: 'My Playlists',
      iconName: 'album',
      displayOrder: 1,
    ),
    StationCategory(
      id: 'artists',
      nameEn: 'Artists',
      nameTa: 'கலைஞர்கள்',
      iconName: 'mic',
      displayOrder: 2,
    ),
    StationCategory(
      id: 'tamil_hits',
      nameEn: 'Tamil Hits',
      nameTa: 'தமிழ் ஹிட்ஸ்',
      iconName: 'music_note',
      displayOrder: 3,
    ),
    StationCategory(
      id: 'music_directors',
      nameEn: 'Music Directors',
      nameTa: 'இசையமைப்பாளர்கள்',
      iconName: 'music_note',
      displayOrder: 4,
    ),
    StationCategory(
      id: 'independent',
      nameEn: 'Independent',
      nameTa: 'சுயாதீன வானொலி',
      iconName: 'cell_tower',
      displayOrder: 5,
    ),
    StationCategory(
      id: 'comedy',
      nameEn: 'Comedy',
      nameTa: 'நகைச்சுவை',
      iconName: 'radio',
      displayOrder: 6,
    ),
    StationCategory(
      id: 'news',
      nameEn: 'News',
      nameTa: 'செய்திகள்',
      iconName: 'newspaper',
      displayOrder: 7,
    ),
    StationCategory(
      id: 'srilanka',
      nameEn: 'Ceylon',
      nameTa: 'இலங்கை',
      iconName: 'radio',
      displayOrder: 8,
    ),
    StationCategory(
      id: 'instrumental',
      nameEn: 'Instrumental',
      nameTa: 'இசைக்கருவி',
      iconName: 'music_note',
      displayOrder: 9,
    ),
    StationCategory(
      id: 'devotional',
      nameEn: 'Devotional',
      nameTa: 'பக்திப் பாடல்கள்',
      iconName: 'temple_hindu',
      displayOrder: 10,
    ),
    StationCategory(
      id: 'christian',
      nameEn: 'Christian',
      nameTa: 'கிறிஸ்தவர்',
      iconName: 'star',
      displayOrder: 11,
    ),
    StationCategory(
      id: 'muslim',
      nameEn: 'Muslim',
      nameTa: 'இசுலாமியர்',
      iconName: 'star',
      displayOrder: 12,
    ),
    StationCategory(
      id: 'old_is_gold',
      nameEn: 'Old is Gold',
      nameTa: 'பழையவை என்றும் பொக்கிஷம்',
      iconName: 'music_note',
      displayOrder: 13,
    ),
    StationCategory(
      id: 'tamil_fm',
      nameEn: 'Tamil FM',
      nameTa: 'தமிழ் FM',
      iconName: 'location_city',
      displayOrder: 99,
    ),
  ];
}
