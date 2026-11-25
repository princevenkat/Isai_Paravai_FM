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
    ),
    StationCategory(
      id: 'chennai_fm',
      nameEn: 'Chennai FM',
      nameTa: 'சென்னை FM',
      iconName: 'location_city',
    ),
    StationCategory(
      id: 'tamil_hits',
      nameEn: 'Tamil Hits',
      nameTa: 'தமிழ் ஹிட்ஸ்',
      iconName: 'music_note',
    ),
    StationCategory(
      id: 'melody',
      nameEn: 'Melody Songs',
      nameTa: 'மெலடி பாடல்கள்',
      iconName: 'queue_music',
    ),
    StationCategory(
      id: '90s_tamil',
      nameEn: '90s Tamil Songs',
      nameTa: '90களின் பாடல்கள்',
      iconName: 'album',
    ),
    StationCategory(
      id: '2000s_hits',
      nameEn: '2000s Hits',
      nameTa: '2000களின் ஹிட்ஸ்',
      iconName: 'library_music',
    ),
    StationCategory(
      id: 'ilaiyaraaja',
      nameEn: 'Ilaiyaraaja Classics',
      nameTa: 'இளையராஜா பாடல்கள்',
      iconName: 'star',
    ),
    StationCategory(
      id: 'ar_rahman',
      nameEn: 'A.R. Rahman Hits',
      nameTa: 'ஏ.ஆர். ரஹ்மான் ஹிட்ஸ்',
      iconName: 'workspace_premium',
    ),
    StationCategory(
      id: 'devotional',
      nameEn: 'Devotional',
      nameTa: 'பக்திப் பாடல்கள்',
      iconName: 'temple_hindu',
    ),
    StationCategory(
      id: 'news',
      nameEn: 'Tamil News',
      nameTa: 'தமிழ் செய்திகள்',
      iconName: 'newspaper',
    ),
    StationCategory(
      id: 'classical',
      nameEn: 'Classical Tamil',
      nameTa: 'செவ்வியல் தமிழ்',
      iconName: 'audiotrack',
    ),
    StationCategory(
      id: 'independent',
      nameEn: 'Non-stop & Indie',
      nameTa: 'இணைய வானொலி',
      iconName: 'cell_tower',
    ),
  ];
}
