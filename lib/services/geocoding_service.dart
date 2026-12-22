import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../utils/coordinates.dart';

class GeocodeResult {
  final LatLng point;
  final String displayName;

  /// Nominatim 回傳的物件類型（例如 building、amenity、shop、highway、boundary）。
  final String category;

  /// Nominatim 回傳的子類型（例如 house、restaurant、administrative、residential）。
  final String type;

  const GeocodeResult({
    required this.point,
    required this.displayName,
    this.category = '',
    this.type = '',
  });
}

/// 地址／地名 → 座標。抽成介面方便測試用假 geocode。
abstract interface class CoordinateGeocoder {
  Future<GeocodeResult?> geocode(String query);
}

/// 地址／地名 → 座標（OpenStreetMap Nominatim，免 API key）
///
/// 注意 Nominatim 使用政策：請勿大量或高頻查詢，
/// User-Agent 需能識別 App。正式上架若用量大，
/// 建議改用自己的後端代理或其他地理編碼服務。
/// 同一 App 執行期間相同查詢會用快取，不重複打 API；
/// 補齊成功的座標會寫回收藏本機資料，失敗也會記錄查詢時間。
class GeocodingService implements CoordinateGeocoder {
  GeocodingService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, GeocodeResult?> _cache = {};

  @override
  Future<GeocodeResult?> geocode(String query) async {
    final text = query.trim();
    if (text.isEmpty) return null;
    if (_cache.containsKey(text)) return _cache[text];
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': text,
      'format': 'jsonv2',
      'limit': '5',
      'countrycodes': 'tw',
      'accept-language': 'zh-TW',
    });
    GeocodeResult? result;
    try {
      final response = await _client.get(
        uri,
        headers: const {
          'User-Agent': 'CaiDianQu/1.2 (personal food radar app)',
        },
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is List && decoded.isNotEmpty) {
          result = _pickBestCandidate(decoded, text);
        }
        // 僅在伺服器正常回應 (HTTP 200) 時快取結果，避免網路逾時被永久快取為 null
        _cache[text] = result;
      }
    } catch (_) {
      result = null;
    }
    return result;
  }

  /// 從 Nominatim 回傳的多筆候選中，挑出最符合查詢縣市／行政區／路名／路段的結果。
  GeocodeResult? _pickBestCandidate(List<dynamic> items, String query) {
    final expectedCounty = _countyOf(query);
    final expectedDistrict = _districtOf(query);
    final expectedRoad = _roadOf(query);
    final expectedSection = _sectionOf(query);
    final expectsHouseNumber = _hasHouseNumber(query);

    GeocodeResult? best;
    var bestScore = -1000;

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final lat = double.tryParse('${raw['lat']}');
      final lng = double.tryParse('${raw['lon']}');
      if (!hasValidCoordinates(lat, lng)) continue;
      if (!isInTaiwanBounds(lat!, lng!)) continue;

      final displayName = raw['display_name']?.toString() ?? query;
      final display = _normalizeTai(displayName);
      final resultCounty = _countyOf(display);
      final resultDistrict = _districtOf(display);
      final resultSection = _sectionOf(display);

      var score = 0;
      if (expectedCounty.isNotEmpty && resultCounty.isNotEmpty) {
        score += (expectedCounty == resultCounty) ? 30 : -100;
      }
      if (expectedDistrict.isNotEmpty && resultDistrict.isNotEmpty) {
        score += (expectedDistrict == resultDistrict) ? 40 : -120;
      }
      if (expectedRoad.isNotEmpty) {
        score += display.contains(expectedRoad) ? 35 : -50;
      }
      if (expectedSection.isNotEmpty && resultSection.isNotEmpty) {
        score += (expectedSection == resultSection) ? 20 : -60;
      }
      final category = raw['category']?.toString() ?? '';
      final type = raw['type']?.toString() ?? '';
      // 偏好門牌、建物、店家節點，大幅降低純道路中心點與行政區邊界中心點權重
      if (category == 'building' ||
          category == 'amenity' ||
          category == 'shop' ||
          category == 'tourism' ||
          category == 'leisure' ||
          category == 'office' ||
          type == 'house') {
        score += 20;
      } else if (expectsHouseNumber && category == 'highway') {
        score -= 40;
      } else if (category == 'boundary' && type == 'administrative') {
        score -= 60;
      }

      if (score > bestScore) {
        bestScore = score;
        best = GeocodeResult(
          point: LatLng(lat, lng),
          displayName: displayName,
          category: category,
          type: type,
        );
      }
    }
    return best;
  }
}

/// 一次地點定位查詢（查詢文字＋種類，種類決定合理性檢查方式）
enum GeocodeQueryKind { address, simplifiedAddress, nameAddress, nameRegion }

class GeocodeQuery {
  final String text;
  final GeocodeQueryKind kind;
  const GeocodeQuery(this.text, this.kind);
}

String _normalizeFullWidthDigits(String text) {
  const full = '０１２３４５６７８９';
  var out = text;
  for (var i = 0; i < 10; i++) {
    out = out.replaceAll(full[i], '$i');
  }
  return out;
}

bool _hasHouseNumber(String address) =>
    RegExp(r'\d+\s*號').hasMatch(_normalizeFullWidthDigits(address));

/// 簡化台灣地址：拿掉郵遞區號、樓層、之號、括號補充與里名，
/// Nominatim 對太完整的門牌地址常查不到，簡化版反而查得到路口/路段。
String simplifyTaiwanAddress(String address) {
  var text = _normalizeFullWidthDigits(address.trim());
  text = text.replaceAll(RegExp(r'^\d{3,6}\s*'), '');
  text = text.replaceAll(RegExp(r'^(?:台灣|臺灣)\s*'), '');
  text = text.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '');
  text = text.replaceAll(RegExp(r'(地下)?[B0-9]+(?:樓|F|f).*$'), '');
  text = text.replaceAll(RegExp(r'號(?:之|-|－)[0-9]+'), '號');
  text = text.replaceAll(RegExp(r'(?:之|-|－)[0-9]+號'), '號');
  text = text.replaceAllMapped(
    RegExp(r'([縣市][\u4e00-\u9fff]{1,4}[區鄉鎮市])[\u4e00-\u9fff]{1,4}里(?:\d+鄰)?'),
    (m) => m.group(1)!,
  );
  return text.replaceAll(RegExp(r'\s+'), '').trim();
}

/// 依收藏資料組定位查詢階梯（純函式，方便測試）
///
/// 順序：完整地址 → 簡化地址 → 店名＋地址 → 店名＋縣市地區。
/// 只有店名、沒有地址也沒有地區時不自動查（同名店太多會標錯），
/// 手動「用店名定位」才查店名本身，且結果須含店名才採信。
List<GeocodeQuery> buildGeocodeQueries({
  required String name,
  required String address,
  required String region,
  bool allowNameOnly = false,
}) {
  final queries = <GeocodeQuery>[];
  final seen = <String>{};
  void add(String text, GeocodeQueryKind kind) {
    final t = text.trim();
    if (t.isEmpty || !seen.add(t)) return;
    queries.add(GeocodeQuery(t, kind));
  }

  final addr = address.trim();
  final storeName = name.trim();
  final area = region.trim();
  if (addr.isNotEmpty) {
    add(addr, GeocodeQueryKind.address);
    add(simplifyTaiwanAddress(addr), GeocodeQueryKind.simplifiedAddress);
  }
  if (storeName.isNotEmpty && addr.isNotEmpty) {
    add('$storeName $addr', GeocodeQueryKind.nameAddress);
  }
  if (storeName.isNotEmpty && area.isNotEmpty) {
    add('$storeName $area', GeocodeQueryKind.nameRegion);
  }
  if (allowNameOnly && storeName.isNotEmpty) {
    add(storeName, GeocodeQueryKind.nameRegion);
  }
  return queries;
}

/// 座標是否落在台灣（含離島）合理範圍，避免標到國外同名地點。
bool isInTaiwanBounds(double latitude, double longitude) =>
    latitude >= 21.0 &&
    latitude <= 26.6 &&
    longitude >= 117.5 &&
    longitude <= 122.6;

const Set<String> _kTaiwanCounties = {
  '台北市',
  '新北市',
  '桃園市',
  '台中市',
  '台南市',
  '高雄市',
  '基隆市',
  '新竹市',
  '嘉義市',
  '新竹縣',
  '苗栗縣',
  '彰化縣',
  '南投縣',
  '雲林縣',
  '嘉義縣',
  '屏東縣',
  '宜蘭縣',
  '花蓮縣',
  '台東縣',
  '澎湖縣',
  '金門縣',
  '連江縣',
};

String _normalizeTai(String text) => text.replaceAll('臺', '台');

String _countyOf(String text) {
  final t = _normalizeTai(text);
  for (final c in _kTaiwanCounties) {
    if (t.contains(c)) return c;
  }
  return RegExp(r'([\u4e00-\u9fff]{2,3}[縣市])').firstMatch(t)?.group(1) ?? '';
}

/// 同時支援台灣地址順序（「高雄市鳳山區...」）與 Nominatim 逗號反序（「中山路, 鳳山區, 高雄市, 830, 臺灣」）。
String _districtOf(String text) {
  final t = _normalizeTai(text);
  final afterCounty =
      RegExp(r'[縣市]\s*([\u4e00-\u9fff]{1,4}[區鄉鎮市])').firstMatch(t)?.group(1);
  if (afterCounty != null && !_kTaiwanCounties.contains(afterCounty)) {
    return afterCounty;
  }
  for (final part in t.split(RegExp(r'[,，\s]+'))) {
    final p = part.trim();
    if (RegExp(r'^[\u4e00-\u9fff]{1,4}[區鄉鎮市]$').hasMatch(p) &&
        !_kTaiwanCounties.contains(p)) {
      return p;
    }
  }
  return '';
}

/// 先剝除郵遞區號／台灣／縣市／鄉鎮市區／村里前綴，再擷取純路名（避免把「830高雄市鳳山區中山路」當成路名）。
String _roadOf(String address) {
  var t = _normalizeTai(address).trim();
  t = t.replaceFirst(RegExp(r'^\d{3,6}\s*'), '');
  t = t.replaceFirst(RegExp(r'^(?:台灣|臺灣)\s*'), '');
  t = t.replaceFirst(RegExp(r'^[\u4e00-\u9fff]{2,3}[縣市]\s*'), '');
  t = t.replaceFirst(RegExp(r'^[\u4e00-\u9fff]{1,4}[區鄉鎮市]\s*'), '');
  t = t.replaceFirst(RegExp(r'^[\u4e00-\u9fff]{1,4}[里村](?:\d+鄰)?\s*'), '');
  return RegExp(r'([\u4e00-\u9fffA-Za-z0-9]{1,10}?(?:路|街|大道))')
          .firstMatch(t)
          ?.group(1) ??
      '';
}

String _sectionOf(String text) =>
    RegExp(r'(?:路|街|大道)([一二三四五六七八九十0-9]+段)')
        .firstMatch(_normalizeTai(text))
        ?.group(1) ??
    '';

/// 定位結果合理性檢查：不採信明顯標錯的座標（寧可留白也不亂標）。
///
/// - 必須在台灣範圍；
/// - 已知縣市時，結果縣市不同就拒絕（臺／台視為相同）；
/// - 已知行政區（鄉鎮市區）時，結果行政區不同就拒絕（避免高雄市鳳山區中山路標到岡山區中山路）；
/// - 已知路段（一段／二段）時，結果路段不同就拒絕；
/// - 已知門牌號時，拒絕純道路中心點（category == 'highway'）與純行政區中心點；
/// - 用店名查的結果，顯示名稱須含店名核心字（避免查到地區中心點）；
/// - 用地址查的結果：若地址含路／街／大道，結果必須吻合路名，絕不採信僅為縣市或行政區中心點的座標。
bool isPlausibleGeocodeResult(
  GeocodeResult result, {
  required String name,
  required String address,
  required String region,
  required GeocodeQueryKind kind,
}) {
  final point = result.point;
  if (!isInTaiwanBounds(point.latitude, point.longitude)) return false;

  final display = _normalizeTai(result.displayName);
  final expectedCounty = _countyOf(region.isNotEmpty ? region : address);
  final resultCounty = _countyOf(display);
  if (expectedCounty.isNotEmpty &&
      resultCounty.isNotEmpty &&
      expectedCounty != resultCounty) {
    return false;
  }

  final expectedDistrict = _districtOf(address.isNotEmpty ? address : region);
  final resultDistrict = _districtOf(display);
  if (expectedDistrict.isNotEmpty &&
      resultDistrict.isNotEmpty &&
      expectedDistrict != resultDistrict) {
    return false;
  }

  final expectedSection = _sectionOf(address);
  final resultSection = _sectionOf(display);
  if (expectedSection.isNotEmpty &&
      resultSection.isNotEmpty &&
      expectedSection != resultSection) {
    return false;
  }

  final road = _roadOf(address);
  final expectsHouseNumber = _hasHouseNumber(address);
  final isRoadCentroid = result.category == 'highway';
  final isAdminCentroid =
      result.category == 'boundary' && result.type == 'administrative';

  // 地址明確有路名或門牌時，絕不採信行政區邊界中心點
  if ((road.isNotEmpty || expectsHouseNumber) && isAdminCentroid) {
    return false;
  }

  if (kind == GeocodeQueryKind.nameRegion ||
      kind == GeocodeQueryKind.nameAddress) {
    final storeName = _normalizeTai(name.trim());
    if (storeName.isEmpty) return false;
    if (display.contains(storeName)) return true;
    // 店名核心：取前段文字（去掉分店/括號尾綴），至少 2 字須出現在結果中
    final core = storeName.split(RegExp(r'[（(【\s・\-—]')).first.trim();
    if (core.length >= 2 && display.contains(core)) return true;
    // 店名查不到但地址路名吻合（且非純道路中心點）才採信
    if (kind == GeocodeQueryKind.nameAddress &&
        road.isNotEmpty &&
        display.contains(road)) {
      return !(expectsHouseNumber && isRoadCentroid);
    }
    return false;
  }

  // 地址查詢：如果地址明確有門牌號，拒絕只定位到整條路中間點的結果（highway）
  if (expectsHouseNumber && isRoadCentroid) {
    return false;
  }

  // 地址查詢：如果地址明確有路/街/大道，結果必須包含純路名，避免採信區公所/行政區中心點
  if (road.isNotEmpty) {
    return display.contains(road);
  }

  // 沒有路名（例如鄉村地名/村里門牌），比對村里或行政區（但不採信只有縣市名的縣市中心點）
  final village = RegExp(r'([\u4e00-\u9fff]{1,4}[村里])')
          .firstMatch(_normalizeTai(address))
          ?.group(1) ??
      '';
  if (village.isNotEmpty) {
    return display.contains(village);
  }

  final district = _districtOf(address);
  if (district.isNotEmpty) {
    final displayParts = display
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final isPureAdminCentroid =
        displayParts.length <= 3 && displayParts.first == district;
    final strippedAddress = _normalizeTai(address)
        .replaceAll(RegExp(r'^\d{3,6}\s*'), '')
        .replaceAll(expectedCounty, '')
        .replaceAll(district, '')
        .trim();
    if (isPureAdminCentroid && strippedAddress.isNotEmpty) {
      return false;
    }
    return display.contains(district);
  }

  // 地址本身沒有可比對的縣市/地區/路名時，只能確認在台灣範圍內
  return expectedCounty.isEmpty;
}

/// 一間收藏的定位結果（成功座標或失敗原因）
class PlaceGeocodeOutcome {
  final GeocodeResult? result;
  final String failureReason;
  final int attemptedQueries;
  const PlaceGeocodeOutcome({
    this.result,
    this.failureReason = '',
    this.attemptedQueries = 0,
  });
  bool get succeeded => result != null;
}

/// 用查詢階梯幫一間收藏定位：逐一嘗試、逐一做合理性檢查。
class PlaceGeocoder {
  PlaceGeocoder(
    this._geocoder, {
    this.delayBetweenQueries = const Duration(milliseconds: 1100),
  });

  final CoordinateGeocoder _geocoder;
  final Duration delayBetweenQueries;

  Future<PlaceGeocodeOutcome> geocodePlace({
    required String name,
    required String address,
    required String region,
    bool allowNameOnly = false,
  }) async {
    final queries = buildGeocodeQueries(
      name: name,
      address: address,
      region: region,
      allowNameOnly: allowNameOnly,
    );
    if (queries.isEmpty) {
      return const PlaceGeocodeOutcome(
        failureReason: '沒有地址也沒有地區，無法自動定位，請編輯補地址、地區或手動填座標',
      );
    }
    var sawImplausible = false;
    var sawRoadCentroid = false;
    for (var i = 0; i < queries.length; i++) {
      final query = queries[i];
      final result = await _geocoder.geocode(query.text);
      if (result != null) {
        if (isPlausibleGeocodeResult(
          result,
          name: name,
          address: address,
          region: region,
          kind: query.kind,
        )) {
          return PlaceGeocodeOutcome(
            result: result,
            attemptedQueries: i + 1,
          );
        }
        if (_hasHouseNumber(address) && result.category == 'highway') {
          sawRoadCentroid = true;
        } else {
          sawImplausible = true;
        }
      }
      if (i < queries.length - 1 && delayBetweenQueries > Duration.zero) {
        await Future<void>.delayed(delayBetweenQueries);
      }
    }
    return PlaceGeocodeOutcome(
      attemptedQueries: queries.length,
      failureReason: sawRoadCentroid
          ? '只找到路段中心點（沒有精確門牌），為避免圖釘歪掉先留白；建議貼上 Google Maps 分享連結或手動填座標'
          : sawImplausible
              ? '查到的位置與地址/地區對不上，為避免標錯先留白，請編輯確認地址或貼上 Google Maps 連結'
              : '地址與店名都查不到座標（小店/新店常不在 OpenStreetMap 資料裡），建議貼上 Google Maps 連結或手動填座標',
    );
  }
}