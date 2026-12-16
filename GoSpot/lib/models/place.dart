/// 收藏分類
const List<String> kCategories = ['美食', '咖啡', '景點', '其他'];

/// 收集來源類型（空字串代表未註明）
const List<String> kSourceTypes = [
  '網頁/部落格',
  'Facebook',
  'Instagram',
  'YouTube',
  'Google 地圖',
  '其他',
];

/// 屬於「網路收集」的來源類型
const List<String> kWebSourceTypes = [
  '網頁/部落格',
  'Facebook',
  'Instagram',
  'YouTube',
];

class Place {
  final String id;
  final String name;
  final String category;
  final String region;
  final String address;
  final String phone;
  final String hours;
  final String notes;
  final String sourceUrl;
  final String sourceName;
  final String sourceType;
  final double? latitude;
  final double? longitude;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Place({
    required this.id,
    required this.name,
    this.category = '美食',
    this.region = '',
    this.address = '',
    this.phone = '',
    this.hours = '',
    this.notes = '',
    this.sourceUrl = '',
    this.sourceName = '',
    this.sourceType = '',
    this.latitude,
    this.longitude,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get hasCoordinates => latitude != null && longitude != null;

  bool get isWebCollected =>
      kWebSourceTypes.contains(sourceType) || sourceName.trim().isNotEmpty;

  /// 來源註明文字，例如「YouTube・某某頻道」
  String get sourceLabel {
    final parts = <String>[
      if (sourceType.trim().isNotEmpty) sourceType.trim(),
      if (sourceName.trim().isNotEmpty) sourceName.trim(),
    ];
    return parts.join('・');
  }

  Place copyWith({
    String? name,
    String? category,
    String? region,
    String? address,
    String? phone,
    String? hours,
    String? notes,
    String? sourceUrl,
    String? sourceName,
    String? sourceType,
    double? latitude,
    double? longitude,
    bool clearCoordinates = false,
    DateTime? updatedAt,
  }) {
    return Place(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      region: region ?? this.region,
      address: address ?? this.address,
      phone: phone ?? this.phone,
      hours: hours ?? this.hours,
      notes: notes ?? this.notes,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      sourceName: sourceName ?? this.sourceName,
      sourceType: sourceType ?? this.sourceType,
      latitude: clearCoordinates ? null : (latitude ?? this.latitude),
      longitude: clearCoordinates ? null : (longitude ?? this.longitude),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'region': region,
        'address': address,
        'phone': phone,
        'hours': hours,
        'notes': notes,
        'sourceUrl': sourceUrl,
        'sourceName': sourceName,
        'sourceType': sourceType,
        'latitude': latitude,
        'longitude': longitude,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Place.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(Object? value) =>
        DateTime.tryParse(value?.toString() ?? '') ?? DateTime.now();
    double? parseDouble(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('${value ?? ''}');
    return Place(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? '美食',
      region: json['region']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      hours: json['hours']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      sourceUrl: json['sourceUrl']?.toString() ?? '',
      sourceName: json['sourceName']?.toString() ?? '',
      sourceType: json['sourceType']?.toString() ?? '',
      latitude: parseDouble(json['latitude']),
      longitude: parseDouble(json['longitude']),
      createdAt: parseDate(json['createdAt']),
      updatedAt: parseDate(json['updatedAt']),
    );
  }
}

/// 雷達中心（最近用過的地點）
class RadarCenter {
  final String label;
  final double latitude;
  final double longitude;

  const RadarCenter({
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'latitude': latitude,
        'longitude': longitude,
      };

  factory RadarCenter.fromJson(Map<String, dynamic> json) => RadarCenter(
        label: json['label']?.toString() ?? '',
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      );
}
