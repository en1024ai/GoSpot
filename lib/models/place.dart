import '../utils/coordinates.dart';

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

/// 到訪篩選：全部／已到訪／未到訪
enum VisitFilter { all, visited, unvisited }

extension VisitFilterLabel on VisitFilter {
  String get label => switch (this) {
        VisitFilter.all => '全部',
        VisitFilter.visited => '已到訪',
        VisitFilter.unvisited => '未到訪',
      };

  bool matches(Place place) => switch (this) {
        VisitFilter.all => true,
        VisitFilter.visited => place.hasVisited,
        VisitFilter.unvisited => !place.hasVisited,
      };
}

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

  /// 地圖標示座標（緯度）；null 代表尚未定位
  final double? latitude;

  /// 地圖標示座標（經度）；null 代表尚未定位
  final double? longitude;

  /// 最近一次依地址自動補座標的時間；失敗也記錄，避免每次開地圖重查。
  /// 手動按「補齊座標」仍可重試；地址變更時表單會清除此紀錄。
  final DateTime? coordinateLookupAt;

  /// 補座標方法版本。舊版只查地址失敗的收藏，升版後會用
  /// 新的查詢階梯（店名＋地區等）自動再試一次，不會被舊失敗紀錄擋住。
  final int coordinateLookupVersion;

  /// 到訪次數（0 代表未到訪，不可為負數）
  final int visitCount;

  /// 最近一次到訪日期（未到訪或舊資料為 null）
  final DateTime? lastVisitedAt;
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
    this.coordinateLookupAt,
    this.coordinateLookupVersion = 0,
    this.visitCount = 0,
    this.lastVisitedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get hasCoordinates => hasValidCoordinates(latitude, longitude);

  /// 有地址、沒座標，可以依地址自動補座標
  bool get canGeocodeFromAddress =>
      !hasCoordinates && address.trim().isNotEmpty;

  /// 沒座標但有店名＋地區，可用店名搜尋定位（結果會做合理性檢查）
  bool get canGeocodeFromName =>
      !hasCoordinates && name.trim().isNotEmpty && region.trim().isNotEmpty;

  /// 座標顯示文字，例如「22.620000, 120.310000」；無座標回傳空字串
  String get coordinateLabel =>
      hasCoordinates ? CoordinatePair(latitude!, longitude!).label : '';

  bool get hasVisited => visitCount > 0;

  /// 到訪狀態文字，例如「未到訪」「已到訪 3 次」
  String get visitLabel => hasVisited ? '已到訪 $visitCount 次' : '未到訪';

  /// 最近到訪日期文字（yyyy/MM/dd），沒有紀錄回傳空字串
  String get lastVisitedLabel {
    final date = lastVisitedAt;
    if (date == null) return '';
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}/$month/$day';
  }

  /// 到訪打卡：次數 +1，最近到訪日期更新為今天（或指定時間）
  Place checkIn({DateTime? at}) => copyWith(
        visitCount: visitCount + 1,
        lastVisitedAt: at ?? DateTime.now(),
        updatedAt: at ?? DateTime.now(),
      );

  /// 修正到訪次數（delta 可正可負），結果不小於 0；
  /// 歸零時一併清除最近到訪日期。
  Place adjustVisitCount(int delta, {DateTime? at}) {
    final next = visitCount + delta;
    final clamped = next < 0 ? 0 : next;
    return copyWith(
      visitCount: clamped,
      clearLastVisitedAt: clamped == 0,
      updatedAt: at ?? DateTime.now(),
    );
  }

  /// 直接設定到訪次數（表單編輯用），不可為負數；
  /// 由 0 改成有次數且尚無日期時，記為今天。
  Place withVisitCount(int count, {DateTime? at}) {
    final clamped = count < 0 ? 0 : count;
    return copyWith(
      visitCount: clamped,
      lastVisitedAt:
          clamped > 0 && lastVisitedAt == null ? (at ?? DateTime.now()) : null,
      clearLastVisitedAt: clamped == 0,
      updatedAt: at ?? DateTime.now(),
    );
  }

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
    DateTime? coordinateLookupAt,
    bool clearCoordinateLookupAt = false,
    int? coordinateLookupVersion,
    int? visitCount,
    DateTime? lastVisitedAt,
    bool clearLastVisitedAt = false,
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
      coordinateLookupAt: clearCoordinateLookupAt
          ? null
          : (coordinateLookupAt ?? this.coordinateLookupAt),
      coordinateLookupVersion:
          coordinateLookupVersion ?? this.coordinateLookupVersion,
      visitCount: (visitCount ?? this.visitCount) < 0
          ? 0
          : (visitCount ?? this.visitCount),
      lastVisitedAt:
          clearLastVisitedAt ? null : (lastVisitedAt ?? this.lastVisitedAt),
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
        'coordinateLookupAt': coordinateLookupAt?.toIso8601String(),
        'coordinateLookupVersion': coordinateLookupVersion,
        'visitCount': visitCount,
        'lastVisitedAt': lastVisitedAt?.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory Place.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(Object? value) =>
        DateTime.tryParse(value?.toString() ?? '') ?? DateTime.now();
    double? parseDouble(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('${value ?? ''}');
    // 舊資料沒有到訪欄位：缺漏視為 0 次；負數或看不懂的值也歸 0。
    int parseVisitCount(Object? value) {
      final parsed =
          value is num ? value.toInt() : int.tryParse('${value ?? ''}');
      return (parsed == null || parsed < 0) ? 0 : parsed;
    }

    final parsedLatitude = parseDouble(json['latitude']);
    final parsedLongitude = parseDouble(json['longitude']);
    final validCoordinates =
        hasValidCoordinates(parsedLatitude, parsedLongitude);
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
      // 舊資料沒有座標欄位或座標不完整/超出範圍：視為未定位，不猜測。
      latitude: validCoordinates ? parsedLatitude : null,
      longitude: validCoordinates ? parsedLongitude : null,
      coordinateLookupAt:
          DateTime.tryParse(json['coordinateLookupAt']?.toString() ?? ''),
      coordinateLookupVersion:
          (json['coordinateLookupVersion'] as num?)?.toInt() ?? 0,
      visitCount: parseVisitCount(json['visitCount']),
      lastVisitedAt: DateTime.tryParse(json['lastVisitedAt']?.toString() ?? ''),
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
