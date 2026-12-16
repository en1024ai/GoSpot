import '../utils/coordinates.dart';

/// 網路匯入請求
class WebImportRequest {
  /// 縣市，空字串代表不限縣市
  final String county;

  /// 鄉鎮市區，空字串代表不限
  final String district;

  /// 分類，空字串代表全部
  final String category;

  /// 來源類型（網頁/部落格、Facebook、Instagram、YouTube）
  final List<String> sourceTypes;

  /// 指定網紅／網站／YouTuber 名稱，空字串代表不指定
  final String creatorName;

  /// 主題關鍵字
  final String keyword;

  /// 希望收集的數量
  final int count;

  const WebImportRequest({
    this.county = '',
    this.district = '',
    this.category = '',
    this.sourceTypes = const ['網頁/部落格'],
    this.creatorName = '',
    this.keyword = '',
    this.count = 5,
  });

  Map<String, dynamic> toJson() => {
        'county': county,
        'district': district,
        'category': category,
        'sourceTypes': sourceTypes,
        'creatorName': creatorName,
        'keyword': keyword,
        'count': count,
      };
}

/// 網路收集到的候選店家（勾選後才加入收藏）
class WebImportCandidate {
  final String name;
  final String category;
  final String county;
  final String district;
  final String address;
  final String phone;
  final String hours;
  final String notes;

  /// 收集來源：類型與名稱（部落格／粉專／帳號／頻道）
  final String sourceType;
  final String sourceName;

  /// 原始介紹連結
  final String sourceUrl;
  final double? latitude;
  final double? longitude;

  /// 加入收藏前已依地址嘗試補座標的時間（失敗也記錄，避免立刻重查）
  final DateTime? coordinateLookupAt;

  const WebImportCandidate({
    required this.name,
    this.category = '美食',
    this.county = '',
    this.district = '',
    this.address = '',
    this.phone = '',
    this.hours = '',
    this.notes = '',
    this.sourceType = '',
    this.sourceName = '',
    this.sourceUrl = '',
    this.latitude,
    this.longitude,
    this.coordinateLookupAt,
  });

  bool get hasCoordinates => hasValidCoordinates(latitude, longitude);

  WebImportCandidate copyWith({
    double? latitude,
    double? longitude,
    DateTime? coordinateLookupAt,
  }) {
    return WebImportCandidate(
      name: name,
      category: category,
      county: county,
      district: district,
      address: address,
      phone: phone,
      hours: hours,
      notes: notes,
      sourceType: sourceType,
      sourceName: sourceName,
      sourceUrl: sourceUrl,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      coordinateLookupAt: coordinateLookupAt ?? this.coordinateLookupAt,
    );
  }

  String get region => '$county$district';

  String get sourceLabel {
    final parts = <String>[
      if (sourceType.trim().isNotEmpty) sourceType.trim(),
      if (sourceName.trim().isNotEmpty) sourceName.trim(),
    ];
    return parts.join('・');
  }

  factory WebImportCandidate.fromJson(Map<String, dynamic> json) {
    double? parseDouble(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('${value ?? ''}');
    final parsedLatitude = parseDouble(json['latitude']);
    final parsedLongitude = parseDouble(json['longitude']);
    final validCoordinates =
        hasValidCoordinates(parsedLatitude, parsedLongitude);
    return WebImportCandidate(
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? '美食',
      county: json['county']?.toString() ?? '',
      district: json['district']?.toString() ?? '',
      address: json['address']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      hours: json['hours']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      sourceType: json['sourceType']?.toString() ?? '',
      sourceName: json['sourceName']?.toString() ?? '',
      sourceUrl: json['sourceUrl']?.toString() ?? '',
      latitude: validCoordinates ? parsedLatitude : null,
      longitude: validCoordinates ? parsedLongitude : null,
      coordinateLookupAt:
          DateTime.tryParse(json['coordinateLookupAt']?.toString() ?? ''),
    );
  }
}
